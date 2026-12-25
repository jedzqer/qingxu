import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/application/chat_engine.dart';
import 'package:qingxu/features/chat/data/openai_chat_client.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';
import 'package:qingxu/features/chat/domain/reply_content.dart';
import 'package:qingxu/features/chat/domain/web_search.dart';

void main() {
  test('关闭、未配密钥、离线、仅发附件或不是本轮用户输入时跳过联网搜索', () {
    const settings = ApiSettings(model: 'demo', tavilyApiKey: 'fixture');
    const user = ChatMessage(MessageRole.user, '测试');
    expect(shouldSearch(settings, user), isTrue);
    for (final disabled in [
      settings.copyWith(searchEnabled: false),
      settings.copyWith(tavilyApiKey: ''),
      settings.copyWith(baseUrl: ApiSettings.demoUrl),
    ]) {
      expect(shouldSearch(disabled, user), isFalse);
    }
    for (final message in const [
      null,
      ChatMessage(MessageRole.user, '  '),
      ChatMessage(MessageRole.user, '中断', interrupted: true),
      ChatMessage(MessageRole.assistant, '旧回复'),
    ]) {
      expect(shouldSearch(settings, message), isFalse);
    }
  });

  test('空结果明确提示无网页、无配图，搜索失败时终止生成', () async {
    final model = _RecordingModel();
    final search = _Search();
    final engine = ChatEngine(model, const [], search: search);
    Future<void> run() => engine.generate(
      settings: const ApiSettings(model: 'demo', tavilyApiKey: 'fixture'),
      history: const [ChatMessage(MessageRole.user, '检索测试')],
      cancellation: ChatCancellation(),
      onText: (_) {},
      onToolActivity: (_) {},
    );
    await run();
    final prompt = model.requests.single.first.text;
    expect(prompt, contains('未找到可用网页'));
    expect(prompt, contains('没有可用图片'));
    expect(prompt, isNot(contains('"type":"image"')));
    search.error = const ChatException('联网搜索超时');
    await expectLater(run(), throwsA(same(search.error)));
    expect(model.requests, hasLength(1));
  });

  for (final format in ApiFormat.values) {
    test('$format 不开启工具也能检索，仅向搜索服务发送本轮文字，图片按编号引用', () async {
      const results = SearchResults(
        sources: [
          SearchSource(
            title: '景区',
            url: 'https://example.org/',
            content: '开放时间',
          ),
        ],
        images: [
          SearchImage(url: 'https://example.org/image.jpg', description: '山景'),
        ],
      );
      final model = _RecordingModel();
      final search = _Search()..results = results;
      final events = <Object>[];
      await ChatEngine(model, const [], search: search).generate(
        settings: ApiSettings(
          model: 'demo',
          format: format,
          tavilyApiKey: 'fixture',
        ),
        history: const [
          ChatMessage(MessageRole.user, '历史内容'),
          ChatMessage(
            MessageRole.assistant,
            '```qingxu\n{"type":"image","id":1,"caption":"旧图"}\n```',
            search: results,
          ),
          ChatMessage(MessageRole.user, ' 查询景区 '),
        ],
        attachments: [
          ChatAttachment(
            name: '备注.txt',
            mimeType: 'text/plain',
            bytes: utf8.encode('附件内容'),
          ),
        ],
        cancellation: ChatCancellation(),
        onText: events.add,
        onSearchResults: events.add,
        onToolActivity: (_) => fail('联网搜索无需模型调用工具'),
      );
      expect(search.queries, ['查询景区']);
      expect(events, [results, '完成']);
      final messages = model.requests.single;
      final prompt = messages.first.text;
      expect(prompt, contains('图文混排'));
      expect(prompt, contains('[1]'));
      expect(prompt, contains('"type":"image","id":1'));
      expect(prompt, isNot(contains('开放时间')));
      expect(messages[2].text, contains('旧图'));
      expect(messages[2].text, isNot(contains('qingxu')));
      final turn = messages.last;
      expect(turn.role, MessageRole.user);
      expect(turn.text, contains('附件内容'));
      expect(turn.text, contains('开放时间'));
      expect(turn.text, contains('山景'));
      for (final message in messages) {
        expect(message.text, isNot(contains('fixture')));
        expect(message.text, isNot(contains('image.jpg')));
      }
    });

    test('$format 只发送本轮显式附件，保留所选版本的文字，跳过空消息', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final body = Completer<Map<String, dynamic>>();
      server.listen((request) async {
        body.complete(jsonDecode(await utf8.decoder.bind(request).join()));
        request.response.headers.contentType = ContentType.json;
        final reply = format == ApiFormat.chatCompletions
            ? {
                'choices': [
                  {
                    'message': {'content': '完成'},
                  },
                ],
              }
            : _fixture(format).$3;
        request.response.add(utf8.encode(jsonEncode(reply)));
        await request.response.close();
      });
      final image = Uint8List.fromList([0xff, 0xd8, 0xff, 1]);
      final pdf = utf8.encode('%PDF-1.7');
      final old = ChatAttachment(
        name: 'old.txt',
        mimeType: 'text/plain',
        bytes: utf8.encode('旧文件'),
      );
      final attachments = [
        ChatAttachment(
          name: '新.py',
          mimeType: 'text/plain',
          bytes: utf8.encode('print(1)'),
        ),
        ChatAttachment(name: '图.jpg', mimeType: 'image/jpeg', bytes: image),
        ChatAttachment(name: '文档.pdf', mimeType: 'application/pdf', bytes: pdf),
      ];
      await ChatEngine(const OpenAiChatClient(), const []).generate(
        settings: ApiSettings(
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
          model: 'mock',
          format: format,
          capabilities: const ModelCapabilities(vision: true),
        ),
        history: [
          ChatMessage(MessageRole.user, '', attachments: [old]),
          const ChatMessage(MessageRole.assistant, '  '),
          ChatMessage.fromVersions([
            const ChatMessage(MessageRole.user, '未选版本'),
            ChatMessage(MessageRole.user, '所选版本', attachments: [old]),
          ], 1),
          const ChatMessage(MessageRole.assistant, '上轮回复'),
          ChatMessage(MessageRole.user, '', attachments: attachments),
        ],
        attachments: attachments,
        cancellation: ChatCancellation(),
        onText: (_) {},
        onToolActivity: (_) {},
      );
      final request = await body.future;
      final dialogue =
          (request['messages'] ?? request['input'] ?? request['contents'])
              as List;
      expect(dialogue, hasLength(format == ApiFormat.chatCompletions ? 4 : 3));
      expect(request.toString(), contains('所选版本'));
      for (final excluded in ['old.txt', '旧文件', '未选版本']) {
        expect(request.toString(), isNot(contains(excluded)));
      }
      final parts =
          (dialogue.last['content'] ?? dialogue.last['parts']) as List;
      expect(parts, hasLength(3));
      expect(parts.first['text'], '附件「新.py」\nprint(1)');
      final jpgUrl = 'data:image/jpeg;base64,${base64Encode(image)}';
      final pdfUrl = 'data:application/pdf;base64,${base64Encode(pdf)}';
      switch (format) {
        case ApiFormat.chatCompletions:
          expect(parts[1]['image_url']['url'], jpgUrl);
          expect(parts[2]['file']['file_data'], pdfUrl);
        case ApiFormat.responses:
          expect(parts[0]['type'], 'input_text');
          expect(parts[1]['image_url'], jpgUrl);
          expect(parts[2]['file_data'], pdfUrl);
        case ApiFormat.anthropic:
          expect(parts[1]['source']['data'], base64Encode(image));
          expect(parts[2]['type'], 'document');
          expect(parts[2]['source']['data'], base64Encode(pdf));
        case ApiFormat.gemini:
          expect(parts[1]['inlineData']['data'], base64Encode(image));
          expect(parts[2]['inlineData']['data'], base64Encode(pdf));
      }
    });

    test('$format 能力和授权同时满足才请求思考与工具，思考不进入正文', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final bodies = <Map<String, dynamic>>[];
      server.listen((request) async {
        bodies.add(jsonDecode(await utf8.decoder.bind(request).join()));
        final response = request.response;
        response.headers.contentType = ContentType('text', 'event-stream');
        if (format == ApiFormat.chatCompletions) {
          _event(response, {'reasoning_content': '略'});
          _event(response, {'content': '你好'}, finishReason: 'stop');
        } else {
          for (final event in _fixture(format).$2) {
            response.add(utf8.encode('data: ${jsonEncode(event)}\n\n'));
          }
        }
        await response.close();
      });
      for (final (supports, enabled) in [
        (true, false),
        (false, true),
        (true, true),
      ]) {
        final received = StringBuffer();
        await ChatEngine(const OpenAiChatClient(), const [
          CurrentTimeTool(),
        ]).generate(
          settings: ApiSettings(
            baseUrl: 'http://127.0.0.1:${server.port}/v1',
            model: 'mock',
            format: format,
            toolsEnabled: enabled,
            capabilities: ModelCapabilities(
              reasoning: supports,
              thinkingEnabled: enabled,
              tools: supports,
            ),
            preferences: const ChatPreferences(temperature: 0.5),
          ),
          history: const [ChatMessage(MessageRole.user, '测试')],
          cancellation: ChatCancellation(),
          onText: received.write,
          onToolActivity: (_) {},
        );
        final body = bodies.last;
        expect(received.toString(), '你好');
        final active = enabled && supports;
        expect(
          body.containsKey('tools'),
          active && format == ApiFormat.chatCompletions,
        );
        final config = (body['generationConfig'] ?? body) as Map;
        expect(config['temperature'], active ? null : 0.5);
        switch (format) {
          case ApiFormat.chatCompletions:
            expect(config['reasoning_effort'], active ? 'medium' : null);
          case ApiFormat.responses:
            expect(config['reasoning'], active ? {'effort': 'medium'} : null);
          case ApiFormat.anthropic:
            expect(
              config['thinking'],
              active ? {'type': 'enabled', 'budget_tokens': 1024} : null,
            );
          case ApiFormat.gemini:
            expect(
              config['thinkingConfig'],
              active ? {'thinkingBudget': 1024} : null,
            );
        }
      }
    });
  }

  test('明确拒绝缺失、超限、格式错误或不支持的附件', () async {
    for (final file in [
      const ChatAttachment(name: '缺失', mimeType: 'image/png'),
      ChatAttachment(name: '空文件', mimeType: 'text/plain', bytes: Uint8List(0)),
      ChatAttachment(
        name: '超限',
        mimeType: 'text/plain',
        bytes: Uint8List(256 * 1024 + 1),
      ),
      ChatAttachment(name: '不支持', mimeType: 'video/mp4', bytes: Uint8List(2)),
      ChatAttachment(
        name: '无视觉',
        mimeType: 'application/pdf',
        bytes: utf8.encode('%PDF-1.7'),
      ),
      ChatAttachment(
        name: '无视觉',
        mimeType: 'image/jpeg',
        bytes: Uint8List.fromList([255, 216, 255]),
      ),
      ChatAttachment(
        name: '伪装',
        mimeType: 'image/jpeg',
        bytes: utf8.encode('test'),
      ),
      ChatAttachment(
        name: '非 UTF-8',
        mimeType: 'text/plain',
        bytes: Uint8List.fromList([0xff]),
      ),
    ]) {
      final run = ChatEngine(const OpenAiChatClient(), const []).generate(
        settings: const ApiSettings(
          baseUrl: ApiSettings.demoUrl,
          model: 'mock',
        ),
        history: const [ChatMessage(MessageRole.user, '测试')],
        attachments: [file],
        cancellation: ChatCancellation(),
        onText: (_) => fail('不应发起生成'),
        onToolActivity: (_) {},
      );
      await expectLater(run, throwsA(isA<ChatException>()));
    }
  });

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
          capabilities: const ModelCapabilities(tools: true),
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

class _Search implements WebSearchClient {
  final queries = <String>[];
  SearchResults results = const SearchResults();
  ChatException? error;

  @override
  Future<SearchResults> search({
    required String apiKey,
    required String query,
    required ChatCancellation cancellation,
  }) async {
    expect(apiKey, 'fixture');
    queries.add(query);
    if (error != null) throw error!;
    return results;
  }
}

class _RecordingModel implements ModelClient {
  final requests = <List<ModelMessage>>[];

  @override
  Future<ModelReply> complete({
    required ApiSettings settings,
    required List<ModelMessage> messages,
    required List<ToolDefinition> tools,
    required ChatCancellation cancellation,
    required void Function(String) onText,
  }) async {
    expect(settings.tavilyApiKey, isEmpty);
    expect(tools, isEmpty);
    requests.add(messages);
    onText('完成');
    return const ModelReply('完成', []);
  }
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
