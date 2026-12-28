part of 'chat_models.dart';

class ToolCall {
  const ToolCall(this.id, this.name, this.arguments);

  final String id;
  final String name;
  final String arguments;
}

/// Only provider-supplied display text. Signed and encrypted payloads stay
/// intact for replay, including turns saved by earlier clients.
mixin ModelReasoning {
  String? get reasoning;
  List<Map<String, dynamic>> get native;

  static String summaryText(Object? parts) => parts is List
      ? [
          for (final part in parts)
            if (part case {'type': 'summary_text', 'text': String summary})
              summary,
        ].join('\n').trim()
      : '';

  String get visibleReasoning {
    final value = reasoning?.trim();
    if (value != null && value.isNotEmpty) return value;
    final text = StringBuffer();
    for (final item in native) {
      switch (item) {
        case {'type': 'thinking', 'thinking': String block}
            when block.isNotEmpty:
          if (text.isNotEmpty) text.writeln();
          text.write(block);
        case {'thought': true, 'text': String delta}:
          text.write(delta);
        case {'type': 'reasoning', 'summary': List parts}:
          text.writeln(summaryText(parts));
      }
    }
    return text.toString().trim();
  }
}

class ModelMessage with ModelReasoning {
  const ModelMessage(
    this.role,
    this.text, {
    this.attachments = const [],
    this.toolCalls = const [],
    this.toolCallId,
    this.toolName,
    this.native = const [],
    this.promptCacheKey,
    this.reasoning,
  });

  final MessageRole role;
  final String text;
  final List<ChatAttachment> attachments;
  final List<ToolCall> toolCalls;
  final String? toolCallId;
  final String? toolName;
  final String? promptCacheKey;
  // Ordered provider items, including signed or encrypted reasoning blocks.
  @override
  final List<Map<String, dynamic>> native;
  @override
  final String? reasoning;
}

/// Local replay data for one reply version. Never included in sync payloads.
class ModelTurn {
  const ModelTurn(
    this.scope,
    this.messages, {
    this.account,
    this.directSearch,
    this.sentAttachments = true,
  });

  final String scope;
  final List<ModelMessage> messages;
  final String? account;
  // Exact excerpts, image IDs and empty-result notices appended to the question.
  final String? directSearch;
  // A text-only retry must stay text-only when that version is selected.
  final bool sentAttachments;
}

/// Counts are nullable independently. A missing cache counter is not a miss.
class TokenUsage {
  const TokenUsage({
    this.inputTokens,
    this.outputTokens,
    this.cachedTokens,
    this.tokensPerSecond,
  });
  final int? inputTokens;
  final int? outputTokens;
  final int? cachedTokens;
  final double? tokensPerSecond;
}
