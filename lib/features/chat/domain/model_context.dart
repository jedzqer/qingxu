part of 'chat_models.dart';

class ToolCall {
  const ToolCall(this.id, this.name, this.arguments);

  final String id;
  final String name;
  final String arguments;
}

class ModelMessage {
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
  final List<Map<String, dynamic>> native;
  final String? reasoning;
}

/// Transient only. Never write raw reasoning or tool transcripts to storage.
class ModelTurn {
  const ModelTurn(this.scope, this.messages);
  final String scope;
  final List<ModelMessage> messages;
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
