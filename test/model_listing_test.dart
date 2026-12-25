import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/data/openai_chat_client.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';

void main() {
  Future<String> serve(void Function(HttpRequest request) handler) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen(handler);
    return 'http://127.0.0.1:${server.port}/gateway/v1';
  }

  test('示例服务提供多选项，预取消不会发起请求', () async {
    const settings = ApiSettings(baseUrl: ApiSettings.demoUrl);
    final models = await fetchProviderModels(settings, ChatCancellation());
    expect(models.keys, ['mock', 'mock-vision', 'mock-reasoning']);
    expect(models['mock']!.tools, isTrue);
    expect(models['mock-vision']!.vision, isTrue);
    expect(models['mock-reasoning']!.reasoning, isTrue);
    await expectLater(
      fetchProviderModels(settings, ChatCancellation()..stop()),
      throwsA(isA<RequestStopped>()),
    );
  });

  for (final (format, suffix) in [
    (ApiFormat.chatCompletions, '/chat/completions'),
    (ApiFormat.responses, '/responses'),
    (ApiFormat.anthropic, '/messages'),
    (ApiFormat.gemini, '/models/old:streamGenerateContent'),
  ]) {
    test('$format 请求模型目录，保留服务前缀、正确鉴权、分页去重并读取明确能力', () async {
      final requests = <HttpRequest>[];
      final gemini = format == ApiFormat.gemini;
      final anthropic = format == ApiFormat.anthropic;
      const cursor = 'next+/=&page=10';
      final base = await serve((request) {
        requests.add(request);
        final first = requests.length.isOdd;
        final body = {
          if (gemini && first) 'nextPageToken': cursor,
          if (!gemini) 'has_more': first,
          if (!gemini && first) 'last_id': cursor,
          (gemini ? 'models' : 'data'): [
            if (gemini)
              {
                'name': 'models/embedding',
                'supportedGenerationMethods': ['embedContent'],
              },
            if (first)
              {
                if (gemini)
                  'name': 'models/vision-thinking-tools'
                else
                  'id': 'vision-thinking-tools',
              },
            if (gemini)
              {
                'name': 'models/a',
                'supportedGenerationMethods': ['generateContent'],
                'thinking': true,
                'inputTokenLimit': 8192,
                'outputTokenLimit': 1024,
                'inputModalities': ['image'],
              }
            else if (anthropic)
              {
                'id': 'a',
                'max_input_tokens': 8192,
                'max_tokens': 1024,
                'capabilities': {
                  'image_input': {'supported': true},
                  'thinking': {'supported': true},
                  'tools': {'supported': false},
                },
              }
            else
              {
                'id': 'a',
                'context_length': 16384,
                'top_provider': {'max_completion_tokens': 1024},
                'architecture': {
                  'input_modalities': ['image'],
                },
                'supported_parameters': ['tools', 'reasoning'],
              },
            if (!first) {if (gemini) 'name': 'models/b' else 'id': 'b'},
          ],
        };
        request.response.headers.contentType = ContentType.json;
        request.response.add(utf8.encode(jsonEncode(body)));
        request.response.close();
      });
      for (final path in ['', suffix, '/models']) {
        final models = await fetchProviderModels(
          ApiSettings(
            format: format,
            baseUrl: '$base$path/',
            apiKey: 'fixture',
          ),
          ChatCancellation(),
        );
        expect(models.keys, ['vision-thinking-tools', 'a', 'b']);
        final unknown = models.values.first;
        expect(unknown.vision || unknown.tools || unknown.reasoning, isFalse);
        expect(models['a']!.vision, isTrue);
        expect(models['a']!.reasoning, isTrue);
        expect(models['a']!.thinkingEnabled, isFalse);
        expect(models['a']!.tools, !gemini && !anthropic);
        expect(models['a']!.maxOutputTokens, 1024);
        expect(models['a']!.maxInputTokens, gemini || anthropic ? 8192 : null);
        expect(models['a']!.contextLength, gemini || anthropic ? null : 16384);
      }
      expect(requests, hasLength(6));
      for (final (i, request) in requests.indexed) {
        expect(request.method, 'GET');
        expect(request.uri.path, '/gateway/v1/models');
        expect(request.uri.query, isNot(contains('fixture')));
        expect(
          request.uri.queryParameters[gemini ? 'pageToken' : 'after'],
          i.isOdd ? cursor : null,
        );
        final headers = request.headers;
        expect(
          headers.value('authorization'),
          gemini || anthropic ? null : 'Bearer fixture',
        );
        expect(headers.value('x-api-key'), anthropic ? 'fixture' : null);
        expect(
          headers.value('anthropic-version'),
          anthropic ? '2023-06-01' : null,
        );
        expect(headers.value('x-goog-api-key'), gemini ? 'fixture' : null);
      }
    });
  }

  test('拒绝重定向和重复翻页，失败时不展示响应或密钥', () async {
    final requests = <String>[];
    final base = await serve((request) {
      final path = request.uri.pathSegments[2];
      requests.add(path);
      final response = request.response;
      switch (path) {
        case 'redirect':
          response.statusCode = 302;
          response.headers.set('location', '/gateway/v1/other/models');
        case 'denied':
          response.statusCode = 403;
          response.write('fixture');
        case 'loop':
          response.write('{"data":[],"has_more":true,"last_id":"fixture"}');
        default:
          response.write('fixture');
      }
      response.close();
    });
    for (final path in ['redirect', 'denied', 'loop', 'malformed']) {
      await expectLater(
        fetchProviderModels(
          ApiSettings(baseUrl: '$base/$path', apiKey: 'fixture'),
          ChatCancellation(),
        ),
        throwsA(
          isA<ChatException>().having(
            (error) => error.message,
            '脱敏提示',
            isNot(contains('fixture')),
          ),
        ),
      );
    }
    expect(requests, ['redirect', 'denied', 'loop', 'loop', 'malformed']);
  });

  test('供应商未响应时可取消模型列表请求', () async {
    final waiting = Completer<void>();
    final base = await serve((request) => waiting.complete());
    final cancellation = ChatCancellation();
    final response = fetchProviderModels(
      ApiSettings(baseUrl: base),
      cancellation,
    );
    await waiting.future.timeout(const Duration(seconds: 5));
    cancellation.stop();
    await expectLater(
      response.timeout(const Duration(seconds: 2)),
      throwsA(isA<RequestStopped>()),
    );
  });
}
