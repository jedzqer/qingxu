import 'package:qingxu/features/chat/application/chat_engine.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';

class PingTool implements ChatTool {
  const PingTool();

  @override
  ToolDefinition get definition => const ToolDefinition(
    'ping',
    'Return a test response.',
    {'type': 'object', 'properties': {}, 'additionalProperties': false},
  );

  @override
  Future<Object?> execute(
    Map<String, Object?> arguments,
    ChatCancellation cancellation,
  ) async {
    cancellation.check();
    if (arguments.isNotEmpty) throw const FormatException();
    return {'ok': true};
  }
}
