import 'dart:async';
import 'dart:convert';

import '../domain/chat_models.dart';
import '../domain/model_client.dart';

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
    required ChatCancellation cancellation,
    required void Function(String) onText,
    required void Function(bool) onToolActivity,
  }) async {
    final messages = [
      for (final message in history)
        if (!message.interrupted) ModelMessage(message.role, message.text),
    ];
    final tools = settings.toolsEnabled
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
