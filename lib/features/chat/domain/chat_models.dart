import 'dart:typed_data';

import 'web_search.dart';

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

// Capabilities describe one model. Importing support for a feature never
// authorizes local tools or asks a provider to incur extra thinking costs.
class ModelCapabilities {
  const ModelCapabilities({
    this.vision = false,
    this.reasoning = false,
    this.tools = false,
    this.thinkingEnabled = false,
  }) : legacy = false;

  const ModelCapabilities.legacy({required this.tools})
    : legacy = true,
      vision = false,
      reasoning = false,
      thinkingEnabled = false;

  final bool legacy;
  final bool vision;
  final bool reasoning;
  final bool tools;
  final bool thinkingEnabled;

  ModelCapabilities copyWith({
    bool? vision,
    bool? reasoning,
    bool? tools,
    bool? thinkingEnabled,
  }) => ModelCapabilities(
    vision: vision ?? this.vision,
    reasoning: reasoning ?? this.reasoning,
    tools: tools ?? this.tools,
    thinkingEnabled:
        (reasoning ?? this.reasoning) &&
        (thinkingEnabled ?? this.thinkingEnabled),
  );
}

class ApiProfile {
  const ApiProfile({
    required this.name,
    required this.baseUrl,
    required this.model,
    required this.apiKey,
    this.enabled = true,
    this.capabilities = const ModelCapabilities(),
    this.toolsEnabled = false,
    this.format = ApiFormat.chatCompletions,
  });

  final String name;
  final String baseUrl;
  final String model;
  final String apiKey;
  final bool enabled;
  final ModelCapabilities capabilities;
  final bool toolsEnabled;
  final ApiFormat format;

  ApiProfile copyWith({
    bool? enabled,
    bool? toolsEnabled,
    ModelCapabilities? capabilities,
  }) => ApiProfile(
    name: name,
    baseUrl: baseUrl,
    model: model,
    apiKey: apiKey,
    format: format,
    enabled: enabled ?? this.enabled,
    toolsEnabled: toolsEnabled ?? this.toolsEnabled,
    capabilities: capabilities ?? this.capabilities,
  );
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
    this.tavilyApiKey = '',
    this.searchEnabled = true,
    this.autoLoadSearchImages = false,
    this.profiles = const [],
    this.capabilities = const ModelCapabilities(),
    this.preferences = const ChatPreferences(),
  });

  final String baseUrl;
  final String model;
  final String apiKey;
  final ApiFormat format;
  final bool toolsEnabled;
  final bool onboardingCompleted;
  final String tavilyApiKey;
  final bool searchEnabled;
  final bool autoLoadSearchImages;
  final List<ApiProfile> profiles;
  final ModelCapabilities capabilities;
  final ChatPreferences preferences;

  bool get hasSearchKey => tavilyApiKey.trim().isNotEmpty;
  bool get isOffline => Uri.tryParse(baseUrl)?.host == 'mock.invalid';
  bool get canSearch => searchEnabled && hasSearchKey && !isOffline;

  String? validateTavilyKey(String key) {
    if (key.isEmpty) return null;
    if (key.length > 512 || RegExp(r'[^!-~]').hasMatch(key)) {
      return '请检查密钥长度，去掉空格或特殊字符。';
    }
    if (key == apiKey || profiles.any((profile) => profile.apiKey == key)) {
      return '不能使用模型服务的密钥，请填写 Tavily API Key。';
    }
    return null;
  }

  bool get canUseTools =>
      format == ApiFormat.chatCompletions && toolsEnabled && capabilities.tools;
  bool get useThinking =>
      capabilities.reasoning && capabilities.thinkingEnabled;

  ApiSettings copyWith({
    ApiFormat? format,
    String? baseUrl,
    String? model,
    String? apiKey,
    bool? toolsEnabled,
    bool? onboardingCompleted,
    String? tavilyApiKey,
    bool? searchEnabled,
    bool? autoLoadSearchImages,
    List<ApiProfile>? profiles,
    ModelCapabilities? capabilities,
    ChatPreferences? preferences,
  }) => ApiSettings(
    format: format ?? this.format,
    baseUrl: baseUrl ?? this.baseUrl,
    model: model ?? this.model,
    apiKey: apiKey ?? this.apiKey,
    toolsEnabled: toolsEnabled ?? this.toolsEnabled,
    onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
    tavilyApiKey: tavilyApiKey ?? this.tavilyApiKey,
    searchEnabled: searchEnabled ?? this.searchEnabled,
    autoLoadSearchImages: autoLoadSearchImages ?? this.autoLoadSearchImages,
    profiles: profiles ?? this.profiles,
    capabilities: capabilities ?? this.capabilities,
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

class ChatAttachment {
  const ChatAttachment({
    required this.name,
    required this.mimeType,
    this.bytes,
  });

  final String name;
  final String mimeType;
  // Missing files remain identifiable without keeping a source URI.
  final Uint8List? bytes;

  bool get isImage => mimeType.startsWith('image/');
}

class ChatMessage {
  const ChatMessage(
    this.role,
    this.text, {
    this.interrupted = false,
    this.answer,
    this.search,
    this.id,
    this.modelId,
    this.createdAt,
    this.attachments = const [],
  }) : _versions = null,
       selectedIndex = 0;

  // Keep a flat set of alternatives. Existing callers always see the
  // selected version, so other versions never enter model context.
  factory ChatMessage.fromVersions(
    List<ChatMessage> versions,
    int selectedIndex,
  ) {
    final flat = List<ChatMessage>.unmodifiable(
      versions.map((v) => v._versions?[v.selectedIndex] ?? v),
    );
    final active = flat[selectedIndex];
    return flat.length == 1
        ? active
        : ChatMessage._selected(flat, selectedIndex, active);
  }

  ChatMessage._selected(
    List<ChatMessage> versions,
    this.selectedIndex,
    ChatMessage active,
  ) : _versions = versions,
      role = active.role,
      text = active.text,
      interrupted = active.interrupted,
      answer = active.answer,
      search = active.search,
      id = active.id,
      modelId = active.modelId,
      createdAt = active.createdAt,
      attachments = active.attachments;

  final List<ChatAttachment> attachments;
  final List<ChatMessage>? _versions;
  List<ChatMessage> get versions => _versions ?? [this];
  final int selectedIndex;

  final MessageRole role;
  final String text;
  final bool interrupted;
  final String? id;
  final String? modelId;
  final String? createdAt;
  final SearchResults? search;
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
    if (firstLine.isEmpty) {
      return messages.first.attachments.firstOrNull?.name ?? '新对话';
    }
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
