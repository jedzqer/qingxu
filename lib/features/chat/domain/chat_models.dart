enum AppTheme { system, light, dark }

enum AppAccent { jade, blue, violet, rose, amber }

class ChatPreferences {
  static const maxPromptLength = 500;

  const ChatPreferences({
    this.theme = AppTheme.system,
    this.accent = AppAccent.jade,
    this.textScale = 1,
    this.reduceMotion = false,
    this.enterToSend = false,
    this.showSuggestions = true,
    this.showBubbles = true,
    this.customPrompt = '',
    this.contextTurns = 0,
    this.temperature,
  }) : assert(textScale >= .85 && textScale <= 1.3),
       assert(contextTurns >= 0 && contextTurns <= 50),
       assert(temperature == null || temperature >= 0 && temperature <= 2);

  final AppTheme theme;
  final AppAccent accent;
  final double textScale;
  final bool reduceMotion;
  final bool enterToSend;
  final bool showSuggestions;
  final bool showBubbles;
  final String customPrompt;
  // The current user message counts as one turn. Zero keeps all history.
  final int contextTurns;
  final double? temperature;

  ChatPreferences copyWith({
    AppTheme? theme,
    AppAccent? accent,
    double? textScale,
    bool? reduceMotion,
    bool? enterToSend,
    bool? showSuggestions,
    bool? showBubbles,
    String? customPrompt,
    int? contextTurns,
    double? temperature,
    bool resetTemperature = false,
  }) => ChatPreferences(
    theme: theme ?? this.theme,
    accent: accent ?? this.accent,
    textScale: textScale ?? this.textScale,
    reduceMotion: reduceMotion ?? this.reduceMotion,
    enterToSend: enterToSend ?? this.enterToSend,
    showSuggestions: showSuggestions ?? this.showSuggestions,
    showBubbles: showBubbles ?? this.showBubbles,
    customPrompt: customPrompt ?? this.customPrompt,
    contextTurns: contextTurns ?? this.contextTurns,
    temperature: resetTemperature ? null : temperature ?? this.temperature,
  );
}

class ImportedBackup {
  const ImportedBackup({required this.conversations, this.profiles = const []});

  final List<Conversation> conversations;
  final List<ApiProfile> profiles;
}

enum ApiFormat { chatCompletions, responses, anthropic, gemini }

class ApiProfile {
  const ApiProfile({
    required this.name,
    required this.baseUrl,
    required this.model,
    required this.apiKey,
    this.enabled = true,
    this.format = ApiFormat.chatCompletions,
  });

  final String name;
  final String baseUrl;
  final String model;
  final String apiKey;
  final bool enabled;
  final ApiFormat format;
}

class ApiSettings {
  static const demoUrl = 'https://mock.invalid/v1';

  const ApiSettings({
    this.format = ApiFormat.chatCompletions,
    this.baseUrl = 'https://api.openai.com/v1',
    this.model = '',
    this.apiKey = '',
    this.toolsEnabled = false,
    this.onboardingCompleted = false,
    this.profiles = const [],
    this.preferences = const ChatPreferences(),
  });

  final String baseUrl;
  final String model;
  final String apiKey;
  final ApiFormat format;
  final bool toolsEnabled;
  final bool onboardingCompleted;
  final List<ApiProfile> profiles;
  final ChatPreferences preferences;

  ApiSettings copyWith({
    ApiFormat? format,
    String? baseUrl,
    String? model,
    String? apiKey,
    bool? toolsEnabled,
    bool? onboardingCompleted,
    List<ApiProfile>? profiles,
    ChatPreferences? preferences,
  }) => ApiSettings(
    format: format ?? this.format,
    baseUrl: baseUrl ?? this.baseUrl,
    model: model ?? this.model,
    apiKey: apiKey ?? this.apiKey,
    toolsEnabled: toolsEnabled ?? this.toolsEnabled,
    onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
    profiles: profiles ?? this.profiles,
    preferences: preferences ?? this.preferences,
  );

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
    this.id,
    this.modelId,
    this.createdAt,
  });

  final MessageRole role;
  final String text;
  final bool interrupted;
  final String? id;
  final String? modelId;
  final String? createdAt;
  // Only the user's readable text is sent to the model. The indices let the
  // preceding questionnaire show the submitted choices after reopening it.
  final ({int block, List<List<int>> selections})? answer;
}

class Conversation {
  Conversation({
    required this.id,
    required Iterable<ChatMessage> messages,
    this.customTitle,
    this.pinned = false,
    this.source,
    this.createdAtMs,
    this.updatedAtMs,
  }) : messages = List.unmodifiable(messages);

  final String id;
  final List<ChatMessage> messages;
  final String? customTitle;
  final bool pinned;
  final String? source;
  final int? createdAtMs;
  final int? updatedAtMs;

  String get title {
    final name = customTitle?.trim();
    if (name != null && name.isNotEmpty) return name;
    if (messages.isEmpty) return '新对话';
    final firstLine = messages.first.text.split('\n').first.trim();
    final characters = firstLine.runes;
    if (characters.length <= 30) return firstLine;
    return '${String.fromCharCodes(characters.take(30))}…';
  }

  Conversation withMessages(Iterable<ChatMessage> messages) =>
      copyWith(messages: messages);

  Conversation copyWith({
    String? customTitle,
    bool? pinned,
    Iterable<ChatMessage>? messages,
    int? updatedAtMs,
  }) => Conversation(
    id: id,
    messages: messages ?? this.messages,
    customTitle: customTitle ?? this.customTitle,
    pinned: pinned ?? this.pinned,
    source: source,
    createdAtMs: createdAtMs,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );
}

abstract interface class ChatStore {
  Future<ApiSettings> readSettings();
  Future<void> writeSettings(ApiSettings settings);
  Future<List<Conversation>> readConversations();
  Future<void> writeConversations(List<Conversation> conversations);
}
