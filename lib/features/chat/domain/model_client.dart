import 'dart:async';

import 'chat_models.dart';

export 'chat_models.dart' show ModelMessage, ToolCall;

// Public catalogs must never receive credentials, conversation text or model IDs.
typedef CapabilityCatalog = Map<String, Map<String, ModelCapabilities>>;
typedef ModelCapabilityLoader = Future<CapabilityCatalog> Function(
  ChatCancellation cancellation,
);

typedef ModelListLoader = Future<Map<String, ModelCapabilities>> Function(
  ApiSettings settings,
  ChatCancellation cancellation,
);

typedef DecisionModelListLoader =
    Future<Map<String, ModelCapabilities>> Function(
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

class ModelReply with ModelReasoning {
  const ModelReply(
    this.text,
    this.toolCalls, {
    this.reasoning,
    this.native = const [],
    this.usage,
  });

  final String text;
  final List<ToolCall> toolCalls;
  @override
  final String? reasoning;
  @override
  final List<Map<String, dynamic>> native;
  final TokenUsage? usage;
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
