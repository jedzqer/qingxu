import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/application/chat_engine.dart';
import 'package:qingxu/features/chat/data/openai_chat_client.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';

import 'support/ping_tool.dart';
import 'support/replay.dart';

final _claudeBlocks = [
  {'type': 'thinking', 'thinking': '甲乙', 'signature': 'signature'},
  {'type': 'redacted_thinking', 'data': 'opaque'},
  {'type': 'thinking', 'thinking': '', 'signature': 'empty'},
  for (final id in ['one', 'two'])
    {'type': 'tool_use', 'id': id, 'name': 'ping', 'input': {}},
];

const _geminiParts = [
  {'thought': true, 'text': '思考'},
  {
    'functionCall': {'id': 'one', 'name': 'ping', 'args': {}},
    'thoughtSignature': 'sig',
  },
  {
    'functionCall': {'name': 'ping'},
  },
  {'text': '', 'thoughtSignature': 'trailing'},
];

const _geminiUsage = {
  'usageMetadata': {
    'promptTokenCount': 3000,
    'cachedContentTokenCount': 2048,
    'candidatesTokenCount': 15,
    'thoughtsTokenCount': 25,
  },
};

Map<String, Object> _candidate(Iterable<Object> parts, {bool stop = true}) => {
  'candidates': [
    {
      'content': {'role': 'model', 'parts': parts.toList()},
      if (stop) 'finishReason': 'STOP',
    },
  ],
};

Iterable<Object> _claudeEvents() sync* {
  for (final (i, block) in _claudeBlocks.indexed) {
    yield {
      'type': 'content_block_start',
      'index': i,
      'content_block': i == 0 ? {'type': 'thinking', 'thinking': ''} : block,
    };
    for (final delta in [
      if (i == 0) ...[
        for (final text in ['甲', '乙'])
          {'type': 'thinking_delta', 'thinking': text},
        {'type': 'signature_delta', 'signature': 'signature'},
      ],
      if (block['type'] == 'tool_use')
        for (final json in ['{', '}'])
          {'type': 'input_json_delta', 'partial_json': json},
    ]) {
      yield {'type': 'content_block_delta', 'index': i, 'delta': delta};
    }
    yield {'type': 'content_block_stop', 'index': i};
  }
  yield {
    'type': 'message_delta',
    'delta': {'stop_reason': 'tool_use'},
  };
  yield {'type': 'message_stop'};
}

void main() {
  for (final format in [ApiFormat.chatCompletions, ApiFormat.responses]) {
    test('$format 官方接口同一会话保持缓存键，不跨会话或传输原始会话标识', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final keys = <String>[];
      final responses = format == ApiFormat.responses;
      final path = responses ? 'responses' : 'chat/completions';
      server.listen((request) async {
        final body = jsonDecode(await utf8.decoder.bind(request).join());
        keys.add(body['prompt_cache_key'] as String);
        if (responses) expect(body['store'], isFalse);
        final response = request.response;
        response.headers.contentType = ContentType.json;
        response.write(
          jsonEncode(
            responses
                ? {
                    'output': [
                      {
                        'type': 'message',
                        'content': [
                          {'type': 'output_text', 'text': 'done'},
                        ],
                      },
                    ],
                  }
                : {
                    'choices': [
                      {
                        'message': {'content': 'done'},
                      },
                    ],
                  },
          ),
        );
        await response.close();
      });
      for (final conversation in [
        'test-chat-a',
        'test-chat-a',
        'test-chat-b',
      ]) {
        final transport = _LoopbackTransport(
          server.port,
          'https://api.openai.com/v1/$path',
        );
        await HttpOverrides.runZoned(
          () => ChatEngine(const OpenAiChatClient(), const []).generate(
            settings: ApiSettings(format: format, model: 'mock'),
            history: const [ChatMessage(MessageRole.user, '测试')],
            conversationId: conversation,
            cancellation: ChatCancellation(),
            onText: (_) {},
            onToolActivity: (_) {},
            onCompleted: (usage, _) => expect(usage, isNull),
          ),
          createHttpClient: (_) => transport,
        );
      }
      expect(keys.first, isNot(contains('test-chat')));
      expect(keys.first, keys[1]);
      expect(keys.first, isNot(keys.last));
    });
  }

  test('Claude 官方接口自动设置短缓存，读取分开的写入、命中和输出用量', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final transport = _LoopbackTransport(
      server.port,
      'https://api.anthropic.com/v1/messages',
    );
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join());
      expect(body['cache_control'], {'type': 'ephemeral'});
      final response = request.response;
      response.headers.contentType = ContentType('text', 'event-stream');
      for (final event in [
        {
          'type': 'message_start',
          'message': {
            'usage': {
              'input_tokens': 51,
              'cache_creation_input_tokens': 4096,
              'cache_read_input_tokens': 8192,
              'output_tokens': 1,
            },
          },
        },
        {
          'type': 'content_block_start',
          'content_block': {'type': 'text', 'text': '甲'},
        },
        {
          'type': 'content_block_delta',
          'delta': {'type': 'text_delta', 'text': '乙'},
        },
        {'type': 'content_block_stop'},
        {
          'type': 'message_delta',
          'delta': {'stop_reason': 'end_turn'},
          'usage': {'output_tokens': 2},
        },
        {'type': 'message_stop'},
      ]) {
        response.add(utf8.encode('data: ${jsonEncode(event)}\n\n'));
      }
      await response.close();
    });
    final reply = await HttpOverrides.runZoned(
      () => const OpenAiChatClient().complete(
        settings: const ApiSettings(
          baseUrl: 'https://api.anthropic.com/v1',
          model: 'mock',
          format: ApiFormat.anthropic,
        ),
        messages: const [ModelMessage(MessageRole.user, '测试')],
        tools: const [],
        cancellation: ChatCancellation(),
        onText: (_) {},
      ),
      createHttpClient: (_) => transport,
    );
    expect(reply.text, '甲乙');
    expect(reply.native.single, {'type': 'text', 'text': '甲乙'});
    expect(reply.usage?.inputTokens, 51 + 4096 + 8192);
    expect(reply.usage?.outputTokens, 2);
    expect(reply.usage?.cachedTokens, 8192);
  });

  for (final format in [ApiFormat.anthropic, ApiFormat.gemini]) {
    for (final stream in [true, false]) {
      test('$format ${stream ? "SSE" : "JSON"} 原样保留思考和签名，合并并行工具结果', () async {
        final claude = format == ApiFormat.anthropic;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final requests = <Map<String, dynamic>>[];
        server.listen((request) async {
          requests.add(jsonDecode(await utf8.decoder.bind(request).join()));
          final response = request.response;
          if (requests.length == 1 && stream) {
            response.headers.contentType = ContentType('text', 'event-stream');
            final events = claude
                ? _claudeEvents()
                : [
                    _candidate(_geminiParts.take(2), stop: false),
                    _candidate(_geminiParts.skip(2)),
                    _geminiUsage, // Usage can follow STOP in its own event.
                  ];
            for (final event in events) {
              response.add(utf8.encode('data: ${jsonEncode(event)}\n\n'));
            }
          } else {
            response.headers.contentType = ContentType.json;
            final initial = requests.length == 1;
            final result = claude
                ? {
                    'content': initial
                        ? _claudeBlocks
                        : [
                            {'type': 'text', 'text': '完成'},
                          ],
                    'stop_reason': initial ? 'tool_use' : 'end_turn',
                  }
                : {
                    ..._candidate(
                      initial
                          ? _geminiParts
                          : [
                              {'text': '完成'},
                            ],
                    ),
                    ..._geminiUsage,
                  };
            response.add(utf8.encode(jsonEncode(result)));
          }
          await response.close();
        });
        final output = StringBuffer();
        TokenUsage? usage;
        late ModelTurn turn;
        final settings = ApiSettings(
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
          model: 'mock',
          format: format,
          capabilities: const ModelCapabilities(reasoning: true),
        );
        const question = ChatMessage(MessageRole.user, '测试');
        Future<void> run(List<ChatMessage> history) =>
            ChatEngine(const OpenAiChatClient(), const [PingTool()]).generate(
              settings: settings,
              history: history,
              cancellation: ChatCancellation(),
              onText: output.write,
              onToolActivity: (_) {},
              onCompleted: (counts, raw) {
                usage = counts;
                turn = raw;
              },
            );
        await run([question]);
        expect(turn.messages.first.visibleReasoning, claude ? '甲乙' : '思考');
        expect(output.toString(), '完成');
        expect(requests, hasLength(2));
        final body = requests.last;
        expect(body['tools'], requests.first['tools']);
        expect(body, isNot(contains('cache_control'))); // Local gateway.
        final dialogue = body[claude ? 'messages' : 'contents'] as List;
        expect(dialogue, hasLength(3));
        expect(dialogue.last['role'], 'user');
        if (claude) {
          expect(
            body['tools'].single['input_schema'],
            const PingTool().definition.parameters,
          );
          expect(dialogue[1]['content'], _claudeBlocks);
          final results = dialogue.last['content'] as List;
          expect(results.map((part) => part['tool_use_id']), ['one', 'two']);
          for (final part in results) {
            expect(part['type'], 'tool_result');
            expect(jsonDecode(part['content']), {'ok': true});
          }
        } else {
          expect(usage?.inputTokens, 6000);
          expect(usage?.cachedTokens, 4096);
          expect(usage?.outputTokens, 80);
          expect(
            body['tools']
                .single['functionDeclarations']
                .single['parametersJsonSchema'],
            const PingTool().definition.parameters,
          );
          expect(dialogue[1]['parts'], _geminiParts);
          final results = dialogue.last['parts'] as List;
          expect(results, hasLength(2));
          expect(results.first['functionResponse']['id'], 'one');
          expect(results.last['functionResponse'], isNot(contains('id')));
          for (final part in results) {
            expect(part['functionResponse']['name'], 'ping');
            expect(part['functionResponse']['response'], {'ok': true});
          }
        }
        await run(
          reloadAndContinue([
            question,
            ChatMessage(
              MessageRole.assistant,
              output.toString(),
              modelTurn: turn,
            ),
          ]),
        );
        final replay = requests.last[claude ? 'messages' : 'contents'] as List;
        expect(replay.take(dialogue.length), dialogue);
        expect(replay, hasLength(dialogue.length + 2));
      });
    }
  }
}

class _LoopbackTransport extends Fake implements HttpClient {
  _LoopbackTransport(this.port, this.expectedUrl);

  final int port;
  final String expectedUrl;
  final _client = HttpClient();

  @override
  set connectionTimeout(Duration? value) => _client.connectionTimeout = value;

  @override
  Future<HttpClientRequest> postUrl(Uri url) {
    expect(url.toString(), expectedUrl);
    return _client.postUrl(Uri.http('127.0.0.1:$port', url.path));
  }

  @override
  void close({bool force = false}) => _client.close(force: force);
}
