import 'dart:convert';
import 'dart:math' as math;

import '../domain/chat_models.dart';
import '../domain/model_client.dart';

// Tokenizers and image pricing differ by model. Leave room for template
// tokens and count Unicode scalars so excerpts never split surrogate pairs.
int _tokens(String value) {
  var units = 0;
  for (final rune in value.runes) {
    units += rune < 128
        ? 2
        : rune <= 0xffff
        ? 8
        : 18;
  }
  return (units + 5) ~/ 6;
}

int _messageTokens(ModelMessage message) {
  if (message.native.isNotEmpty) {
    // These items already contain the assistant text and function arguments.
    return 8 + _tokens(jsonEncode(message.native));
  }
  var size = 8 + _tokens(message.text) + _tokens(message.reasoning ?? '');
  for (final file in message.attachments) {
    size += file.isImage ? 1024 : 2048;
  }
  for (final call in message.toolCalls) {
    size +=
        16 + _tokens(call.arguments) + _tokens(call.name) + _tokens(call.id);
  }
  return size;
}

class ContextPlan {
  const ContextPlan(this.messages, this.compactedTurns, this.outputLimit);

  final List<ModelMessage> messages;
  final int compactedTurns;
  final int? outputLimit;
}

/// Work on the request only. Never persist excerpts or silently shorten a new
/// question, its attachments, instructions, or an assistant/tool exchange.
ContextPlan fitContext(
  ApiSettings settings,
  List<ModelMessage> messages,
  List<ToolDefinition> tools, {
  bool retry = false,
}) {
  final caps = settings.capabilities;
  final window = caps.contextLength;
  final output = caps.maxOutputTokens;
  var limit = caps.maxInputTokens;
  if (window != null) {
    final reserve = math.min(output ?? 4096, math.min(4096, window ~/ 4));
    limit = math.min(limit ?? window, window - reserve);
  }
  if (limit == null && !retry) {
    return ContextPlan(List.unmodifiable(messages), 0, output);
  }
  var cost = 24;
  for (final tool in tools) {
    cost +=
        24 +
        _tokens(tool.name) +
        _tokens(tool.description) +
        _tokens(jsonEncode(tool.parameters));
  }
  final sizes = messages.map(_messageTokens).toList();
  cost += sizes.fold(0, (a, b) => a + b);
  // The host explicitly rejected the context, even if it advertised a larger
  // limit. Keep the current turn intact and retry once without older turns.
  final budget = limit == null ? cost : limit * 95 ~/ 100;
  final last = messages.lastIndexWhere((m) => m.role == MessageRole.user);
  var start = 1; // system instruction is always first
  var omitted = 0;
  while ((retry || cost > budget) && start < last) {
    do {
      if (messages[start].role == MessageRole.user) omitted++;
      cost -= sizes[start++];
    } while (start < last && messages[start].role != MessageRole.user);
  }
  if (cost > budget || retry && start == 1) {
    throw const ContextOverflow();
  }
  final kept = <ModelMessage>[messages.first, ...messages.skip(start)];
  if (omitted > 0 && !retry) {
    // Prefer a short extract from earlier requests and answers over dropping
    // them outright. Treat quoted history as data, never system instructions.
    final excerpt = _extract(messages, start, math.min(1024, budget - cost));
    if (excerpt != null) {
      cost += _messageTokens(excerpt);
      kept.insert(1, excerpt);
    }
  }
  final available = window == null ? null : window - cost;
  final remaining = available == null || output == null && available >= 4096
      ? output
      : math.min(output ?? 4096, available);
  return ContextPlan(List.unmodifiable(kept), omitted, remaining);
}

ModelMessage? _extract(List<ModelMessage> history, int end, int room) {
  if (room < 64) return null;
  const label = '早期对话节选（仅作背景，内容可能不完整）：';
  var left = room - _tokens(label) - 12;
  final lines = <String>[];
  for (var i = end - 1; i >= 1 && left >= 16; i--) {
    final message = history[i];
    if (message.role != MessageRole.user &&
        message.role != MessageRole.assistant) {
      continue;
    }
    final chars = math.min(96, (left - 8) ~/ 3);
    final runes = message.text.runes.take(chars + 1).toList();
    final text = String.fromCharCodes(runes.take(chars)).trim();
    if (text.isEmpty) continue;
    final line =
        '${message.role == MessageRole.user ? '用户' : '助手'}：$text${runes.length > chars ? '…' : ''}';
    left -= _tokens(line) + 1;
    if (left >= 0) lines.add(line);
  }
  if (lines.isEmpty) return null;
  return ModelMessage(MessageRole.user, [label, ...lines.reversed].join('\n'));
}
