import 'dart:async';

import 'chat_models.dart';

// Public catalogs must never receive credentials, conversation text or model IDs.
typedef CapabilityCatalog = Map<String, Map<String, ModelCapabilities>>;
typedef ModelCapabilityLoader = Future<CapabilityCatalog> Function(
  ChatCancellation cancellation,
);

typedef ModelListLoader = Future<Map<String, ModelCapabilities>> Function(
  ApiSettings settings,
  ChatCancellation cancellation,
);

class ChatException implements Exception {
  const ChatException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ContextOverflow extends ChatException {
  const ContextOverflow() : super('超出模型上下文长度。请缩短本轮提问、减少附件或切换到上下文更长的模型。');
}

class RequestStopped implements Exception {
  const RequestStopped();
}

class ChatCancellation {
  final _signal = Completer<void>();

  bool get isStopped => _signal.isCompleted;
  Future<void> get whenStopped => _signal.future;

  void stop() {
    if (!isStopped) _signal.complete();
  }

  void check() {
    if (isStopped) throw const RequestStopped();
  }
}

class ToolDefinition {
  const ToolDefinition(this.name, this.description, this.parameters);

  final String name;
  final String description;
  final Map<String, Object?> parameters;
}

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
    this.reasoning,
  });

  final MessageRole role;
  final String text;
  final List<ChatAttachment> attachments;
  final List<ToolCall> toolCalls;
  final String? toolCallId;
  final String? reasoning;
}

class ModelReply {
  const ModelReply(this.text, this.toolCalls, {this.reasoning});

  final String text;
  final List<ToolCall> toolCalls;
  final String? reasoning;
}

abstract interface class ModelClient {
  /// Emits user-visible text in order through [onText] and returns the
  /// complete turn for follow-up tool requests. Honors [cancellation].
  Future<ModelReply> complete({
    required ApiSettings settings,
    required List<ModelMessage> messages,
    required List<ToolDefinition> tools,
    required ChatCancellation cancellation,
    required void Function(String delta) onText,
  });
}
