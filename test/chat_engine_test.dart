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
  for (final protocol in [
    ApiFormat.responses,
    ApiFormat.anthropic,
    ApiFormat.gemini,
  ]) {
    test('$protocol 按协议发送历史和鉴权，流式与完整回复一致', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <HttpRequest>[];
      final bodies = <Map<String, dynamic>>[];
      final (endpoint, events, full) = _fixture(protocol);
      server.listen((request) async {
        requests.add(request);
        bodies.add(jsonDecode(await utf8.decoder.bind(request).join()));
        final response = request.response;
        if (requests.length == 1) {
          response.headers.contentType = ContentType('text', 'event-stream');
          for (final event in events) {
            response.add(utf8.encode('data: ${jsonEncode(event)}\n\n'));
          }
        } else {
          response.headers.contentType = ContentType.json;
          response.add(utf8.encode(jsonEncode(full)));
        }
        await response.close();
      });
      for (final path in ['', endpoint]) {
        final received = <String>[];
        final result = await const OpenAiChatClient().complete(
          settings: ApiSettings(
            baseUrl: 'http://127.0.0.1:${server.port}/v1$path',
            model: 'mock',
            apiKey: 'fixture',
            format: protocol,
            preferences: const ChatPreferences(temperature: 1.5),
          ),
          messages: const [
            ModelMessage(MessageRole.system, '指令'),
            ModelMessage(MessageRole.user, '甲'),
            ModelMessage(MessageRole.assistant, '乙'),
            ModelMessage(MessageRole.user, '丙'),
          ],
          tools: const [],
          cancellation: ChatCancellation(),
          onText: received.add,
        );
        expect(result.text, '你好');
        expect(received.join(), result.text);
        if (path.isEmpty) expect(received, ['你', '好']);
        final request = requests.last;
        final body = bodies.last;
        expect(request.uri.path, '/v1$endpoint');
        expect(
          request.uri.query,
          protocol == ApiFormat.gemini ? 'alt=sse' : '',
        );
        expect(
          request.headers.value('authorization'),
          protocol == ApiFormat.responses ? 'Bearer fixture' : null,
        );
        expect(
          request.headers.value('x-api-key'),
          protocol == ApiFormat.anthropic ? 'fixture' : null,
        );
        expect(
          request.headers.value('x-goog-api-key'),
          protocol == ApiFormat.gemini ? 'fixture' : null,
        );
        expect(body, isNot(contains('tools')));
        switch (protocol) {
          case ApiFormat.responses:
            expect(body['store'], false);
            expect(body['instructions'], '指令');
            expect(body['input'][1], {'role': 'assistant', 'content': '乙'});
            expect(body['temperature'], 1.5);
          case ApiFormat.anthropic:
            expect(request.headers.value('anthropic-version'), '2023-06-01');
            expect(body['system'], '指令');
            expect(body['messages'][1], {'role': 'assistant', 'content': '乙'});
            expect(body['max_tokens'], greaterThan(0));
            expect(body['temperature'], 1);
          case ApiFormat.gemini:
            expect(body['systemInstruction']['parts'].first['text'], '指令');
            expect(body['contents'][1], {
              'role': 'model',
              'parts': [
                {'text': '乙'},
              ],
            });
            expect(body['generationConfig']['temperature'], 1.5);
          case ApiFormat.chatCompletions:
            fail('测试仅覆盖新增协议');
        }
      }
    });

    test('$protocol 不把中断流当成成功回复', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final (_, events, _) = _fixture(protocol);
      server.listen((request) async {
        await request.drain<void>();
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        for (final event in events.take(events.length - 1)) {
          request.response.add(utf8.encode('data: ${jsonEncode(event)}\n\n'));
        }
        await request.response.close();
      });
      final received = StringBuffer();
      final result = ChatEngine(const OpenAiChatClient(), const []).generate(
        settings: ApiSettings(
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
          model: 'mock',
          format: protocol,
        ),
        history: const [ChatMessage(MessageRole.user, '测试')],
        cancellation: ChatCancellation(),
        onText: received.write,
        onToolActivity: (_) {},
      );
      await expectLater(result, throwsA(isA<ChatException>()));
      expect(received.toString(), '你好');
    });
  }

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
          preferences: const ChatPreferences(
            contextTurns: 1,
            customPrompt: '  请用中文回复。  ',
            temperature: 0,
          ),
        ),
        history: const [
          ChatMessage(MessageRole.user, '上一轮'),
          ChatMessage(MessageRole.assistant, '上一轮的回复'),
          ChatMessage(MessageRole.user, '现在几点？'),
        ],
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
        expect(request['temperature'], 0);
        final messages = request['messages'] as List;
        expect(messages.first['role'], 'system');
        expect(messages.where((m) => m['role'] == 'system'), hasLength(1));
        expect(messages.first['content'], contains('最多 3 列、6 行数据'));
        expect(messages.first['content'], contains('每格不超过 12 个字'));
        expect(messages.first['content'], contains('可跳过'));
        expect(messages.first['content'], endsWith('请用中文回复。'));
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

  test('上下文按用户发言计轮，默认保留全部，排除中断的回复', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <List<String>>[];
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join());
      final messages = body['messages'] as List;
      requests.add([for (final m in messages.skip(1)) m['content'] as String]);
      request.response.headers.contentType = ContentType(
        'text',
        'event-stream',
      );
      _event(request.response, {'content': '完成'}, finishReason: 'stop');
      await request.response.close();
    });
    for (final preferences in const [
      ChatPreferences(),
      ChatPreferences(contextTurns: 3),
      ChatPreferences(contextTurns: 2),
    ]) {
      await ChatEngine(const OpenAiChatClient(), const []).generate(
        settings: ApiSettings(
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
          model: 'mock',
          preferences: preferences,
        ),
        history: const [
          ChatMessage(MessageRole.user, '甲'),
          ChatMessage(MessageRole.assistant, '甲的回答'),
          ChatMessage(MessageRole.user, '乙'),
          ChatMessage(MessageRole.assistant, '乙的回答'),
          ChatMessage(MessageRole.user, '丙'),
          ChatMessage(MessageRole.assistant, '未完成', interrupted: true),
          ChatMessage(MessageRole.user, '丁'),
        ],
        cancellation: ChatCancellation(),
        onText: (_) {},
        onToolActivity: (_) {},
      );
    }
    expect(requests, [
      ['甲', '甲的回答', '乙', '乙的回答', '丙', '丁'],
      ['乙', '乙的回答', '丙', '丁'],
      ['丙', '丁'],
    ]);
  });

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
      expect(request.containsKey('temperature'), isFalse);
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

(String, List<Object>, Object) _fixture(ApiFormat protocol) {
  const response = {
    'status': 'completed',
    'output': [
      {
        'type': 'message',
        'content': [
          {'type': 'output_text', 'text': '你好'},
        ],
      },
    ],
  };
  Map<String, Object> gemini(List<Object> parts, {bool stop = false}) => {
    'candidates': [
      {
        'content': {'parts': parts},
        if (stop) 'finishReason': 'STOP',
      },
    ],
  };
  return switch (protocol) {
    ApiFormat.responses => (
      '/responses',
      [
        {'type': 'response.reasoning_summary_text.delta', 'delta': '略'},
        for (final text in ['你', '好'])
          {'type': 'response.output_text.delta', 'delta': text},
        {'type': 'response.completed', 'response': response},
      ],
      response,
    ),
    ApiFormat.anthropic => (
      '/messages',
      [
        {
          'type': 'content_block_delta',
          'delta': {'type': 'thinking_delta', 'thinking': '略'},
        },
        for (final text in ['你', '好'])
          {
            'type': 'content_block_delta',
            'delta': {'type': 'text_delta', 'text': text},
          },
        {
          'type': 'message_delta',
          'delta': {'stop_reason': 'end_turn'},
        },
        {'type': 'message_stop'},
      ],
      {
        'content': [
          {'type': 'thinking', 'thinking': '略'},
          {'type': 'text', 'text': '你好'},
        ],
        'stop_reason': 'end_turn',
      },
    ),
    ApiFormat.gemini => (
      '/models/mock:streamGenerateContent',
      [
        gemini([
          {'text': '略', 'thought': true},
          {'text': '你'},
        ]),
        gemini([
          {'text': '好'},
        ]),
        gemini([], stop: true),
      ],
      gemini([
        {'text': '你好'},
      ], stop: true),
    ),
    _ => throw ArgumentError(),
  };
}
