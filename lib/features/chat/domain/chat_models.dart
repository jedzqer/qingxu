class ApiSettings {
  static const demoUrl = 'https://mock.invalid/v1';

  const ApiSettings({
    this.baseUrl = 'https://api.openai.com/v1',
    this.model = '',
    this.apiKey = '',
    this.toolsEnabled = false,
  });

  final String baseUrl;
  final String model;
  final String apiKey;
  final bool toolsEnabled;

  bool get isConfigured => model.isNotEmpty && isValidBaseUrl(baseUrl);

  static bool isValidBaseUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.hasAuthority &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment;
  }
}

enum MessageRole { user, assistant, tool, system }

class ChatMessage {
  const ChatMessage(
    this.role,
    this.text, {
    this.interrupted = false,
    this.answer,
  });

  final MessageRole role;
  final String text;
  final bool interrupted;
  // Only the user's readable text is sent to the model. The indices let the
  // preceding questionnaire show the submitted choices after reopening it.
  final ({int block, List<List<int>> selections})? answer;
}

class Conversation {
  Conversation({required this.id, required Iterable<ChatMessage> messages})
    : messages = List.unmodifiable(messages);

  final String id;
  final List<ChatMessage> messages;

  String get title {
    if (messages.isEmpty) return '新对话';
    final firstLine = messages.first.text.split('\n').first.trim();
    final characters = firstLine.runes;
    if (characters.length <= 30) return firstLine;
    return '${String.fromCharCodes(characters.take(30))}…';
  }

  Conversation withMessages(Iterable<ChatMessage> messages) {
    return Conversation(id: id, messages: messages);
  }
}

abstract interface class ChatStore {
  Future<ApiSettings> readSettings();
  Future<void> writeSettings(ApiSettings settings);
  Future<List<Conversation>> readConversations();
  Future<void> writeConversations(List<Conversation> conversations);
}
