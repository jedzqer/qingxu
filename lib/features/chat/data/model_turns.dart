part of 'conversation_database.dart';

// A sync merge or an older client can replace a reply at the same position.
// Bind local data to the visible version, independently of the selected index.
String _turnKey(int index, int version, Map row) {
  final identity = [
    index,
    version,
    row['id'],
    row['createdAt'],
    row['modelId'],
    row['text'],
  ];
  return sha256.convert(utf8.encode(jsonEncode(identity))).toString();
}

Map<String, Object?> _encodeTurn(ModelTurn turn, String visible) => {
  'scope': turn.scope,
  'account': ?turn.account,
  'search': ?turn.directSearch,
  'sentAttachments': turn.sentAttachments,
  'messages': [
    for (final message in turn.messages)
      {
        'role': message.role.name,
        // The usual single text reply already lives in the conversation body.
        if (message.text != visible) 'text': message.text,
        'reasoning': ?message.reasoning,
        if (message.native.isNotEmpty) 'native': message.native,
        if (message.toolCalls.isNotEmpty)
          'calls': [
            for (final call in message.toolCalls)
              {'id': call.id, 'name': call.name, 'arguments': call.arguments},
          ],
        'callId': ?message.toolCallId,
        'tool': ?message.toolName,
      },
  ],
};

Map<String, dynamic> _readReplay(Object? payload) {
  if (payload is String) {
    try {
      final data = jsonDecode(payload);
      if (data is Map<String, dynamic>) return data;
    } on FormatException {
      // The visible conversation is independent of the optional replay data.
    }
  }
  return const {};
}

ModelTurn? _readTurn(
  Map<String, dynamic> replay,
  int index,
  int version,
  Map row,
) {
  if (replay.isEmpty ||
      row['role'] != 'assistant' ||
      row['interrupted'] == true) {
    return null;
  }
  final data = replay[_turnKey(index, version, row)];
  if (data is! Map || data['messages'] is! List) return null;
  try {
    final messages = <ModelMessage>[];
    final pending = <ToolCall>[];
    for (final item in data['messages'] as List) {
      if (item is! Map) return null;
      final text = (item['text'] ?? row['text']) as String;
      if (pending.isNotEmpty) {
        final call = pending.removeAt(0);
        if (item['role'] != 'tool' ||
            item['callId'] != call.id ||
            item['tool'] != call.name) {
          return null;
        }
        jsonDecode(text); // Gemini re-encodes the JSON result on replay.
        messages.add(
          ModelMessage(
            MessageRole.tool,
            text,
            toolCallId: call.id,
            toolName: call.name,
          ),
        );
        continue;
      }
      if (item['role'] != 'assistant') return null;
      final calls = <ToolCall>[];
      for (final call in item['calls'] as List? ?? const []) {
        if (call is! Map) return null;
        calls.add(
          ToolCall(
            call['id'] as String,
            call['name'] as String,
            call['arguments'] as String,
          ),
        );
      }
      pending.addAll(calls);
      messages.add(
        ModelMessage(
          MessageRole.assistant,
          text,
          reasoning: item['reasoning'] as String?,
          native: List<Map<String, dynamic>>.unmodifiable(
            item['native'] as List? ?? const [],
          ),
          toolCalls: List.unmodifiable(calls),
        ),
      );
    }
    if (messages.isEmpty ||
        messages.last.role != MessageRole.assistant ||
        pending.isNotEmpty) {
      return null;
    }
    return ModelTurn(
      data['scope'] as String,
      List.unmodifiable(messages),
      account: data['account'] as String?,
      directSearch: data['search'] as String?,
      sentAttachments: data['sentAttachments'] as bool,
    );
  } on TypeError {
    return null;
  } on FormatException {
    return null;
  }
}
