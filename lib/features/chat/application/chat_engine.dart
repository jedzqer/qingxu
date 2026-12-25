import 'dart:async';
import 'dart:convert';

import '../domain/chat_models.dart';
import '../domain/model_client.dart';
import 'attachment_policy.dart';

const _readingPrompt = '''
你是轻叙助手。用适合手机阅读的 Markdown 回答，先给结论，分短段，只加粗关键句。引用仅用于原文，重要提醒用提示块。
表格最多 3 列、6 行数据，每格不超过 12 个字。更长的内容用分项说明或纵向对比块，保留关键信息。
按需在正文间插入以下组件，每个 JSON 对象单独放在以 ```qingxu 开头、以 ``` 结尾的代码块中，标记各占一行。
{"type":"notice","level":"important","title":"提示标题","content":"提示内容"}
{"type":"comparison","columns":["方案","适用场景"],"rows":[["甲","短途"],["乙","长途"]]}
{"type":"question","questions":[{"title":"出行方式？","type":"single","options":["步行","骑行"]}]}
提示级别可选 info、important、warning。仅在补充偏好确有帮助时，末尾最多附一个可跳过的问卷块，题型为单选 single 或多选 multiple。允许只答部分、自由回复或换话题，直接结束本轮，不等待提交。''';

abstract interface class ChatTool {
  ToolDefinition get definition;
  Future<Object?> execute(
    Map<String, Object?> arguments,
    ChatCancellation cancellation,
  );
}

class CurrentTimeTool implements ChatTool {
  const CurrentTimeTool();

  @override
  ToolDefinition get definition => const ToolDefinition(
    'get_local_time',
    'Get the current date, time, and UTC offset on the user’s device.',
    {'type': 'object', 'properties': {}, 'additionalProperties': false},
  );

  @override
  Future<Object?> execute(
    Map<String, Object?> arguments,
    ChatCancellation cancellation,
  ) async {
    if (arguments.isNotEmpty) throw const FormatException();
    final now = DateTime.now();
    return {
      'local_time': now.toIso8601String(),
      'utc_time': now.toUtc().toIso8601String(),
      'utc_offset_minutes': now.timeZoneOffset.inMinutes,
    };
  }
}

class ChatEngine {
  ChatEngine(this._client, Iterable<ChatTool> tools)
    : _tools = {for (final tool in tools) tool.definition.name: tool};

  final ModelClient _client;
  final Map<String, ChatTool> _tools;
  static const _toolCallLimit = 8;
  static const _toolRoundLimit = 4;

  Future<void> generate({
    required ApiSettings settings,
    required List<ChatMessage> history,
    List<ChatAttachment> attachments = const [],
    required ChatCancellation cancellation,
    required void Function(String) onText,
    required void Function(bool) onToolActivity,
  }) async {
    cancellation.check();
    validateAttachments(attachments, settings: settings);
    if (attachments.isNotEmpty &&
        history.lastOrNull?.role != MessageRole.user) {
      throw const ChatException('附件只能随本轮提问发送。');
    }
    final preferences = settings.preferences;
    final prompt = preferences.customPrompt.trim();
    final messages = [
      ModelMessage(
        MessageRole.system,
        prompt.isEmpty ? _readingPrompt : '$_readingPrompt\n\n$prompt',
      ),
    ];
    // Files in a restored history belong to the device. Only explicitly
    // selected files for this request may be passed to a provider.
    final start = _firstTurn(history, preferences.contextTurns);
    for (var i = start; i < history.length; i++) {
      final message = history[i];
      if (message.interrupted || message.role == MessageRole.system) continue;
      if (i == history.length - 1 && attachments.isNotEmpty) {
        final text = [
          if (message.text.isNotEmpty) message.text,
          for (final file in attachments)
            if (isTextAttachment(file))
              '附件「${file.name}」\n${utf8.decode(file.bytes!)}',
        ];
        messages.add(
          ModelMessage(
            message.role,
            text.join('\n\n'),
            attachments: [
              for (final file in attachments)
                if (!isTextAttachment(file)) file,
            ],
          ),
        );
      } else if (message.text.trim().isNotEmpty) {
        messages.add(ModelMessage(message.role, message.text));
      }
    }
    final tools = settings.canUseTools
        ? _tools.values.map((tool) => tool.definition).toList()
        : const <ToolDefinition>[];
    var totalCalls = 0;
    var hasText = false;

    for (var round = 0; round <= _toolRoundLimit; round++) {
      cancellation.check();
      var firstDelta = true;
      final reply = await _client.complete(
        settings: settings,
        messages: List.unmodifiable(messages),
        tools: tools,
        cancellation: cancellation,
        onText: (delta) {
          if (delta.isEmpty || cancellation.isStopped) return;
          if (firstDelta && hasText) onText('\n\n');
          firstDelta = false;
          hasText = true;
          onText(delta);
        },
      );
      cancellation.check();

      if (reply.toolCalls.isEmpty) return;
      if (tools.isEmpty) throw const ChatException('当前设置未启用工具调用。');
      totalCalls += reply.toolCalls.length;
      if (round == _toolRoundLimit || totalCalls > _toolCallLimit) {
        throw const ChatException('工具调用次数已达上限。');
      }

      messages.add(
        ModelMessage(
          MessageRole.assistant,
          reply.text,
          toolCalls: reply.toolCalls,
          reasoning: reply.reasoning,
        ),
      );
      onToolActivity(true);
      try {
        for (final call in reply.toolCalls) {
          cancellation.check();
          final result = await _execute(call, cancellation);
          cancellation.check();
          messages.add(
            ModelMessage(MessageRole.tool, result, toolCallId: call.id),
          );
        }
      } finally {
        onToolActivity(false);
      }
    }
  }

  int _firstTurn(List<ChatMessage> history, int turns) {
    if (turns == 0) return 0;
    for (var i = history.length - 1; i >= 0; i--) {
      final message = history[i];
      if (message.role != MessageRole.user || message.interrupted) continue;
      turns--;
      if (turns == 0) return i;
    }
    return 0;
  }

  Future<String> _execute(ToolCall call, ChatCancellation cancellation) async {
    final tool = _tools[call.name];
    if (tool == null) return '{"error":"Unknown tool"}';
    try {
      if (call.arguments.length > 16000) throw const FormatException();
      final arguments = jsonDecode(call.arguments);
      if (arguments is! Map<String, Object?>) throw const FormatException();
      final result = await Future.any([
        tool
            .execute(arguments, cancellation)
            .timeout(const Duration(seconds: 30)),
        cancellation.whenStopped.then((_) => throw const RequestStopped()),
      ]);
      final encoded = jsonEncode(result);
      if (encoded.length > 32000) return '{"error":"Tool output too large"}';
      return encoded;
    } on RequestStopped {
      rethrow;
    } on FormatException {
      return '{"error":"Invalid tool arguments"}';
    } on TimeoutException {
      return '{"error":"Tool timed out"}';
    } catch (_) {
      return '{"error":"Tool failed"}';
    }
  }
}
