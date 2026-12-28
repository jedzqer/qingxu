import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/application/chat_engine.dart';
import 'package:qingxu/features/chat/data/openai_chat_client.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';

import 'support/ping_tool.dart';
import 'support/replay.dart';

void main() {
  late HttpServer server;
  late ApiSettings settings;
  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    settings = ApiSettings(
      baseUrl: 'http://127.0.0.1:${server.port}/v1',
      model: 'mock',
      format: ApiFormat.responses,
      capabilities: const ModelCapabilities(reasoning: true),
    );
  });
  tearDown(() => server.close(force: true));

  const reasoning = {
    'id': 'rs_1',
    'type': 'reasoning',
    'summary': [
      {'type': 'summary_text', 'text': '摘要'},
    ],
    'encrypted_content': 'opaque',
  };
  const preamble = {
    'id': 'msg_1',
    'type': 'message',
    'role': 'assistant',
    'phase': 'commentary',
    'content': [
      {'type': 'output_text', 'text': '查询中'},
    ],
  };
  const call = {
    'id': 'fc_1',
    'type': 'function_call',
    'call_id': 'call_1',
    'name': 'ping',
    'arguments': '{}',
  };

  for (final stream in [false, true]) {
    test('Responses 回传加密推理、原始消息和有序工具调用，流式 $stream', () async {
      final requests = <Map<String, dynamic>>[];
      final second = {...call, 'id': 'fc_2', 'call_id': 'call_2'};
      final output = [reasoning, preamble, call, second];
      server.listen((request) async {
        requests.add(jsonDecode(await utf8.decoder.bind(request).join()));
        final response = request.response;
        if (requests.length == 1 && stream) {
          response.headers.contentType = ContentType('text', 'event-stream');
          void event(Object data) =>
              response.add(utf8.encode('data: ${jsonEncode(data)}\n\n'));
          event({
            'type': 'response.output_item.added',
            'output_index': 0,
            'item': {...reasoning, 'encrypted_content': 'incomplete'},
          });
          event({
            'type': 'response.reasoning_summary_text.delta',
            'delta': '摘要',
          });
          event({'type': 'response.output_text.delta', 'delta': '查询'});
          for (final i in [0, 1, 3, 2]) {
            event({
              'type': 'response.output_item.done',
              'output_index': i,
              'item': output[i],
            });
          }
          event({
            'type': 'response.completed',
            'response': {
              'status': 'completed',
              'output': [
                {...reasoning, 'encrypted_content': null},
                preamble,
                call,
                second,
              ],
            },
          });
        } else {
          response.headers.contentType = ContentType.json;
          response.add(
            utf8.encode(
              jsonEncode({
                'status': 'completed',
                'output': requests.length == 1
                    ? output
                    : [
                        {
                          'type': 'message',
                          'content': [
                            {'type': 'output_text', 'text': '已完成'},
                          ],
                        },
                      ],
              }),
            ),
          );
        }
        await response.close();
      });
      final visible = StringBuffer();
      late ModelTurn turn;
      const question = ChatMessage(MessageRole.user, '测试');
      Future<void> run(List<ChatMessage> history) =>
          ChatEngine(const OpenAiChatClient(), const [PingTool()]).generate(
            settings: settings,
            history: history,
            cancellation: ChatCancellation(),
            onText: visible.write,
            onToolActivity: (_) {},
            onCompleted: (_, raw) => turn = raw,
          );
      await run([question]);
      expect(turn.messages.first.visibleReasoning, '摘要');
      expect(visible.toString(), '查询中\n\n已完成');
      expect(requests, hasLength(2));
      final first = requests.first;
      final last = requests.last;
      expect(first['store'], false);
      expect(first['include'], ['reasoning.encrypted_content']);
      expect(first['tools'].single['name'], 'ping');
      expect(last['tools'], first['tools']);
      final input = last['input'] as List;
      expect(input.take(5), [...first['input'], ...output]);
      expect(input.skip(5).map((item) => item['call_id']), [
        'call_1',
        'call_2',
      ]);
      for (final result in input.skip(5)) {
        expect(result['type'], 'function_call_output');
        expect(jsonDecode(result['output']), {'ok': true});
      }
      await run(
        reloadAndContinue([
          question,
          ChatMessage(
            MessageRole.assistant,
            visible.toString(),
            modelTurn: turn,
          ),
        ]),
      );
      final replay = requests.last['input'] as List;
      expect(replay.take(input.length), input);
      expect(replay, hasLength(input.length + 2));
    });
  }

  for (final gateway in [false, true]) {
    test('Responses 处理函数参数增量和缓存统计，网关混合字段 $gateway', () async {
      server.listen((request) async {
        await request.drain<void>();
        final response = request.response;
        response.headers.contentType = ContentType('text', 'event-stream');
        for (final event in [
          {
            'type': 'response.output_item.added',
            'output_index': 0,
            'item': {...call, 'arguments': ''},
          },
          for (final delta in ['{', '}'])
            {
              'type': 'response.function_call_arguments.delta',
              'output_index': 0,
              'delta': delta,
            },
          {
            'type': 'response.completed',
            if (gateway)
              'usage': {
                'prompt_tokens_details': {'cached_tokens': 1024},
              },
            'response': {
              'status': 'completed',
              'usage': {
                'input_tokens': 1280,
                'input_tokens_details': {'cached_tokens': gateway ? 0 : 1024},
                'output_tokens': 80,
                'output_tokens_details': {'reasoning_tokens': 20},
              },
            },
          },
        ]) {
          response.add(utf8.encode('data: ${jsonEncode(event)}\n\n'));
        }
        await response.close();
      });
      final result = await const OpenAiChatClient().complete(
        settings: settings,
        messages: const [ModelMessage(MessageRole.user, '测试')],
        tools: [const PingTool().definition],
        cancellation: ChatCancellation(),
        onText: (_) => fail('工具调用不应产生正文'),
      );
      expect(result.toolCalls.single.arguments, '{}');
      expect(result.native, [call]);
      expect(result.usage?.inputTokens, 1280);
      expect(result.usage?.cachedTokens, 1024);
      expect(result.usage?.outputTokens, 80);
    });
  }
}
