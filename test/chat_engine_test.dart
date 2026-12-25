import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/application/chat_engine.dart';
import 'package:qingxu/features/chat/data/openai_chat_client.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';
import 'package:qingxu/features/chat/domain/reply_content.dart';

void main() {
  test(
    'assembles streamed tool calls and sends their results to the model',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <Map<String, dynamic>>[];
      server.listen((request) async {
        requests.add(
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>,
        );
        final response = request.response;
        response.headers.contentType = ContentType('text', 'event-stream');
        if (requests.length == 1) {
          _event(response, {
            'tool_calls': [
              {
                'index': 0,
                'id': 'clock_1',
                'type': 'function',
                'function': {'name': 'get_local_time', 'arguments': '{'},
              },
            ],
          });
          _event(response, {
            'tool_calls': [
              {
                'index': 0,
                'function': {'arguments': '}'},
              },
            ],
          });
          _event(response, {}, finishReason: 'tool_calls');
        } else {
          _event(response, {'content': '现在'});
          _event(response, {'content': '可以聊天。'});
          _event(response, {}, finishReason: 'stop');
        }
        response.write('data: [DONE]\n\n');
        await response.close();
      });

      final reply = StringBuffer();
      final activity = <bool>[];
      await ChatEngine(const OpenAiChatClient(), const [
        CurrentTimeTool(),
      ]).generate(
        settings: ApiSettings(
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
          model: 'mock',
          toolsEnabled: true,
        ),
        history: const [ChatMessage(MessageRole.user, '现在几点？')],
        cancellation: ChatCancellation(),
        onText: reply.write,
        onToolActivity: activity.add,
      );
      expect(reply.toString(), '现在可以聊天。');
      expect(activity, [true, false]);
      expect(requests, hasLength(2));
      expect(
        requests.first['tools'].single['function']['name'],
        'get_local_time',
      );
      for (final request in requests) {
        final messages = request['messages'] as List;
        expect(messages.first['role'], 'system');
        expect(messages.where((m) => m['role'] == 'system'), hasLength(1));
        expect(messages.first['content'], contains('最多 3 列、6 行数据'));
        expect(messages.first['content'], contains('每格不超过 12 个字'));
        expect(messages.first['content'], contains('可跳过'));
        expect(messages[1], {'role': 'user', 'content': '现在几点？'});
      }
      final messages = requests.last['messages'] as List;
      expect(messages[2]['tool_calls'].single['function']['arguments'], '{}');
      expect(messages[3]['role'], 'tool');
      expect(messages[3]['tool_call_id'], 'clock_1');
      expect(
        jsonDecode(messages[3]['content']),
        contains('utc_offset_minutes'),
      );
    },
  );

  test(
    'stopping a request aborts an open stream and preserves received text',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final received = Completer<void>();
      final payload = Completer<Map<String, dynamic>>();
      server.listen((request) async {
        payload.complete(jsonDecode(await utf8.decoder.bind(request).join()));
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.bufferOutput = false;
        _event(request.response, {'content': '第一段'});
        await request.response.flush();
      });

      final cancellation = ChatCancellation();
      final reply = StringBuffer();
      final run = ChatEngine(const OpenAiChatClient(), const []).generate(
        settings: ApiSettings(
          baseUrl: 'http://127.0.0.1:${server.port}/v1/chat/completions',
          model: 'mock',
        ),
        history: const [
          ChatMessage(MessageRole.system, '历史内容'),
          ChatMessage(MessageRole.assistant, '中断的内容', interrupted: true),
          ChatMessage(MessageRole.user, '继续'),
        ],
        cancellation: cancellation,
        onText: (text) {
          reply.write(text);
          if (!received.isCompleted) received.complete();
        },
        onToolActivity: (_) {},
      );
      final check = expectLater(run, throwsA(isA<RequestStopped>()));
      await received.future.timeout(const Duration(seconds: 5));
      cancellation.stop();
      await check.timeout(const Duration(seconds: 5));
      expect(reply.toString(), '第一段');
      final request = await payload.future;
      expect(request.containsKey('tools'), isFalse);
      final messages = request['messages'] as List;
      expect(messages.map((m) => m['role']), ['system', 'user']);
      final prompt = messages.first['content'] as String;
      expect(prompt, contains('```qingxu'));
      final examples = const LineSplitter()
          .convert(prompt)
          .where((line) => line.startsWith('{'));
      final blocks = examples.map(
        (line) => parseReply('```qingxu\n$line\n```').single,
      );
      expect(blocks, [
        isA<NoticeBlock>(),
        isA<ComparisonBlock>(),
        isA<QuestionBlock>(),
      ]);
    },
  );
}

void _event(
  HttpResponse response,
  Map<String, Object?> delta, {
  String? finishReason,
}) {
  final payload = jsonEncode({
    'choices': [
      {'index': 0, 'delta': delta, 'finish_reason': finishReason},
    ],
  });
  response.add(utf8.encode('data: $payload\r\n\r\n'));
}
