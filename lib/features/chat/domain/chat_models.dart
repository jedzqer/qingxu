import 'dart:typed_data';

import 'web_search.dart';

part 'model_context.dart';

enum AppTheme { system, light, dark }

enum AppAccent { jade, blue, violet, rose, amber }

class ChatPreferences {
  static const defaultPersona = '你是一个 AI 助手。';
  static const maxPromptLength = 500;

  const ChatPreferences({
    this.extras = const {},
    this.theme = AppTheme.system,
    this.accent = AppAccent.jade,
    this.textScale = 1,
    this.reduceMotion = false,
    this.timeAwareness = true,
    this.timeIntervalMinutes = 30,
    this.showBubbles = true,
    this.useInAppBrowser = false,
    this.renderHtmlCards = false,
    this.customPrompt = '',
    this.contextTurns = 0,
    this.temperature,
  }) : assert(textScale >= .85 && textScale <= 1.3),
       assert(contextTurns >= 0 && contextTurns <= 50),
       assert(temperature == null || temperature >= 0 && temperature <= 2);

  final AppTheme theme;
  final Map<String, Object?> extras;
  final AppAccent accent;
  final double textScale;
  final bool reduceMotion;
  final bool timeAwareness;
  final int timeIntervalMinutes;
  final bool showBubbles;
  final bool useInAppBrowser;
  final bool renderHtmlCards;
  final String customPrompt;
  String get persona =>
      customPrompt.trim().isEmpty ? defaultPersona : customPrompt.trim();
  // The current user message counts as one turn. Zero keeps all history.
  final int contextTurns;
  final double? temperature;

  ChatPreferences copyWith({
    Map<String, Object?>? extras,
    AppTheme? theme,
    AppAccent? accent,
    double? textScale,
    bool? reduceMotion,
    bool? timeAwareness,
    int? timeIntervalMinutes,
    bool? showBubbles,
    bool? useInAppBrowser,
    bool? renderHtmlCards,
    String? customPrompt,
    int? contextTurns,
    double? temperature,
    bool resetTemperature = false,
  }) => ChatPreferences(
    extras: extras ?? this.extras,
    theme: theme ?? this.theme,
    accent: accent ?? this.accent,
    textScale: textScale ?? this.textScale,
    reduceMotion: reduceMotion ?? this.reduceMotion,
    timeAwareness: timeAwareness ?? this.timeAwareness,
    timeIntervalMinutes: timeIntervalMinutes ?? this.timeIntervalMinutes,
    showBubbles: showBubbles ?? this.showBubbles,
    useInAppBrowser: useInAppBrowser ?? this.useInAppBrowser,
    renderHtmlCards: renderHtmlCards ?? this.renderHtmlCards,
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

enum ModelKind {
  chat('对话模型'),
  decision('决策模型'),
  drawing('画图模型'),
  voice('语音模型');

  const ModelKind(this.label);
  final String label;
}

enum ThinkingEffort {
  none('关闭思考'),
  standard('默认'),
  minimal('最低'),
  low('低'),
  medium('中'),
  high('高'),
  xhigh('超高'),
  max('最高');

  const ThinkingEffort(this.label);
  final String label;

  String get value => this == standard ? 'default' : name;
  String get title => value[0].toUpperCase() + value.substring(1);

  static List<ThinkingEffort> parse(Object? raw) => raw is List
      ? List.unmodifiable(values.where((level) => raw.contains(level.value)))
      : const [];
}

class ModelCapabilities {
  const ModelCapabilities({
    this.vision = false,
    this.decisionImageInput,
    this.reasoning = false,
    bool? thinkingEnabled,
    this.efforts = const [],
    this.manualEfforts = false,
    this.effort,
    this.contextLength,
    this.maxInputTokens,
    this.maxOutputTokens,
    this.extras = const {},
  }) : thinkingEnabled = reasoning && (thinkingEnabled ?? true),
       legacy = false;

  const ModelCapabilities.legacy()
    : legacy = true,
      vision = false,
      decisionImageInput = null,
      reasoning = false,
      thinkingEnabled = false,
      efforts = const [],
      manualEfforts = false,
      effort = null,
      contextLength = null,
      maxInputTokens = null,
      maxOutputTokens = null,
      extras = const {};

  final bool legacy;
  final bool vision;
  // Null when a manually entered model has no Decisions catalogue metadata.
  final bool? decisionImageInput;
  final bool reasoning;
  final bool thinkingEnabled;
  final List<ThinkingEffort> efforts;
  final bool manualEfforts;
  final ThinkingEffort? effort;

  // Some providers cap input separately from the combined context window.
  // Unknown limits must not become an implicit zero when restoring a profile.
  final int? contextLength;
  final int? maxInputTokens;
  final int? maxOutputTokens;
  final Map<String, Object?> extras;

  static int? tokenLimit(Object? value) =>
      value is int && value > 0 && value <= 100000000 ? value : null;

  ModelCapabilities copyWith({
    bool? vision,
    bool? decisionImageInput,
    bool? reasoning,
    bool? thinkingEnabled,
    List<ThinkingEffort>? efforts,
    bool? manualEfforts,
    ThinkingEffort? effort,
    int? contextLength,
    int? maxInputTokens,
    int? maxOutputTokens,
    bool replaceLimits = false,
  }) => ModelCapabilities(
    vision: vision ?? this.vision,
    decisionImageInput: decisionImageInput ?? this.decisionImageInput,
    reasoning: reasoning ?? this.reasoning,
    thinkingEnabled:
        (reasoning ?? this.reasoning) &&
        (thinkingEnabled ?? (!this.reasoning || this.thinkingEnabled)),
    efforts: efforts ?? this.efforts,
    manualEfforts: manualEfforts ?? this.manualEfforts,
    effort: effort ?? this.effort,
    contextLength: replaceLimits
        ? contextLength
        : contextLength ?? this.contextLength,
    maxInputTokens: replaceLimits
        ? maxInputTokens
        : maxInputTokens ?? this.maxInputTokens,
    maxOutputTokens: replaceLimits
        ? maxOutputTokens
        : maxOutputTokens ?? this.maxOutputTokens,
    extras: extras,
  );
}

class ApiProfile {
  const ApiProfile({
    this.extras = const {},
    required this.name,
    required this.baseUrl,
    required this.model,
    required this.apiKey,
    this.enabled = true,
    this.capabilities = const ModelCapabilities(),
    this.format = ApiFormat.chatCompletions,
    this.kind = ModelKind.chat,
    this.titleModel = false,
    this.drawingTool = false,
  });

  final Map<String, Object?> extras;
  final String name;
  final String baseUrl;
  final String model;
  final String apiKey;
  final bool enabled;
  final ModelCapabilities capabilities;
  final ApiFormat format;
  final ModelKind kind;
  final bool titleModel;
  final bool drawingTool;

  bool get canDraw =>
      enabled &&
      kind == ModelKind.drawing &&
      model.trim().isNotEmpty &&
      supportsDrawing(format, baseUrl) &&
      (!isOpenRouterEndpoint(baseUrl) || apiKey.trim().isNotEmpty);

  static bool supportsDrawing(ApiFormat format, String baseUrl) =>
      (format == ApiFormat.chatCompletions || format == ApiFormat.responses) &&
      ApiSettings.isValidBaseUrl(baseUrl) &&
      Uri.parse(baseUrl).host != 'mock.invalid';

  bool get canName =>
      enabled &&
      kind == ModelKind.chat &&
      model.isNotEmpty &&
      ApiSettings.isValidBaseUrl(baseUrl);

  bool get canTalk =>
      enabled &&
      kind == ModelKind.voice &&
      model.trim().isNotEmpty &&
      apiKey.trim().isNotEmpty &&
      isOpenRouterEndpoint(baseUrl);
  bool get canDecide =>
      enabled &&
      kind == ModelKind.decision &&
      model.trim().isNotEmpty &&
      apiKey.trim().isNotEmpty &&
      isOpenRouterEndpoint(baseUrl);

  static bool isOpenRouterEndpoint(String value) {
    if (!ApiSettings.isValidBaseUrl(value)) return false;
    final uri = Uri.parse(value);
    return uri.scheme == 'https' &&
        uri.host == 'openrouter.ai' &&
        uri.port == 443;
  }

  ApiProfile copyWith({
    bool? titleModel,
    bool? drawingTool,
    Map<String, Object?>? extras,
    bool? enabled,
    ModelCapabilities? capabilities,
  }) => ApiProfile(
    extras: extras ?? this.extras,
    name: name,
    baseUrl: baseUrl,
    model: model,
    apiKey: apiKey,
    format: format,
    kind: kind,
    titleModel: titleModel ?? this.titleModel,
    drawingTool: drawingTool ?? this.drawingTool,
    enabled: enabled ?? this.enabled,
    capabilities: capabilities ?? this.capabilities,
  );
}

class ApiSettings {
  static const demoUrl = 'https://mock.invalid/v1';

  const ApiSettings({
    this.extras = const {},
    this.format = ApiFormat.chatCompletions,
    this.baseUrl = 'https://api.openai.com/v1',
    this.model = '',
    this.apiKey = '',
    this.onboardingCompleted = false,
    this.tavilyApiKey = '',
    this.searchEnabled = true,
    this.imageSearchEnabled = true,
    this.autoLoadSearchImages = true,
    this.profiles = const [],
    this.capabilities = const ModelCapabilities(),
    this.preferences = const ChatPreferences(),
  });

  final Map<String, Object?> extras;
  final String baseUrl;
  final String model;
  final String apiKey;
  final ApiFormat format;
  final bool onboardingCompleted;
  final String tavilyApiKey;
  final bool searchEnabled;
  // Requesting image metadata and contacting image hosts are separate choices.
  final bool imageSearchEnabled;
  final bool autoLoadSearchImages;
  final List<ApiProfile> profiles;
  final ModelCapabilities capabilities;
  final ChatPreferences preferences;

  bool get hasSearchKey => tavilyApiKey.trim().isNotEmpty;
  ApiProfile? get titleProfile =>
      profiles.where((p) => p.titleModel && p.canName).firstOrNull;
  bool get hasChatModels => profiles.any(
    (profile) => profile.enabled && profile.kind == ModelKind.chat,
  );
  bool get hasDecisionModels => profiles.any((profile) => profile.canDecide);
  bool get hasVoiceModels => profiles.any((p) => p.canTalk);
  bool get hasDrawingModels => profiles.any((p) => p.canDraw);
  ApiProfile? get drawingProfile =>
      profiles.where((p) => p.drawingTool && p.canDraw).firstOrNull;
  bool get drawingEnabled => drawingProfile != null;
  bool get isOffline => Uri.tryParse(baseUrl)?.host == 'mock.invalid';
  bool get canSearch => searchEnabled && hasSearchKey && !isOffline;
  bool get canSearchImages => canSearch && imageSearchEnabled;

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

  bool get useThinking =>
      capabilities.reasoning && capabilities.thinkingEnabled;

  bool get isDeepSeek =>
      format == ApiFormat.chatCompletions &&
      (Uri.tryParse(baseUrl)?.host == 'api.deepseek.com' ||
          model.toLowerCase().split('/').last.startsWith('deepseek-'));

  List<ThinkingEffort> get thinkingLevels {
    if (!capabilities.reasoning) return const [];

    return capabilities.efforts.where((v) => v != ThinkingEffort.none).toList();
  }

  ThinkingEffort? get thinkingLevel => useThinking ? preferredLevel : null;

  ThinkingEffort? get preferredLevel {
    final levels = thinkingLevels;
    for (final level in [
      capabilities.effort,
      ThinkingEffort.standard,
      ThinkingEffort.medium,
      ThinkingEffort.high,
    ]) {
      if (levels.contains(level)) return level;
    }
    return levels.firstOrNull;
  }

  String? get requestEffort {
    if (!capabilities.reasoning) return null;
    if (!useThinking) {
      return !isDeepSeek && capabilities.efforts.contains(ThinkingEffort.none)
          ? 'none'
          : null;
    }
    return thinkingLevel?.value;
  }

  ApiSettings copyWith({
    ApiFormat? format,
    String? baseUrl,
    String? model,
    String? apiKey,
    bool? onboardingCompleted,
    String? tavilyApiKey,
    bool? searchEnabled,
    bool? imageSearchEnabled,
    bool? autoLoadSearchImages,
    List<ApiProfile>? profiles,
    ModelCapabilities? capabilities,
    ChatPreferences? preferences,
  }) => ApiSettings(
    extras: extras,
    format: format ?? this.format,
    baseUrl: baseUrl ?? this.baseUrl,
    model: model ?? this.model,
    apiKey: apiKey ?? this.apiKey,
    onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
    tavilyApiKey: tavilyApiKey ?? this.tavilyApiKey,
    searchEnabled: searchEnabled ?? this.searchEnabled,
    imageSearchEnabled: imageSearchEnabled ?? this.imageSearchEnabled,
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
    this.extras = const {},
    this.bytes,
    this.remoteHash,
  });

  final Map<String, Object?> extras;
  final String name;
  final String mimeType;
  // Missing files remain identifiable without keeping a source URI.
  final Uint8List? bytes;
  // Preserve the reference while this device has file transfers disabled.
  final String? remoteHash;

  bool get isImage => mimeType.startsWith('image/');
}

class ChatMessage {
  const ChatMessage(
    this.role,
    this.text, {
    this.extras = const {},
    this.compactedTurns = 0,
    this.usage,
    this.modelTurn,
    this.interrupted = false,
    this.answer,
    this.search,
    this.id,
    this.modelId,
    this.createdAt,
    this.timeContextOffsetMinutes,
    this.attachments = const [],
  }) : _versions = null,
       versionExtras = const {},
       selectedIndex = 0;

  // Keep a flat set of alternatives. Existing callers always see the
  // selected version, so other versions never enter model context.
  factory ChatMessage.fromVersions(
    List<ChatMessage> versions,
    int selectedIndex, {
    Map<String, Object?> versionExtras = const {},
  }) {
    final flat = List<ChatMessage>.unmodifiable(
      versions.map((v) => v._versions?[v.selectedIndex] ?? v),
    );
    final active = flat[selectedIndex];
    return flat.length == 1 && versionExtras.isEmpty
        ? active
        : ChatMessage._selected(flat, selectedIndex, active, versionExtras);
  }

  ChatMessage._selected(
    List<ChatMessage> versions,
    this.selectedIndex,
    ChatMessage active,
    this.versionExtras,
  ) : _versions = versions,
      extras = active.extras,
      compactedTurns = active.compactedTurns,
      usage = active.usage,
      modelTurn = active.modelTurn,
      role = active.role,
      text = active.text,
      interrupted = active.interrupted,
      answer = active.answer,
      search = active.search,
      id = active.id,
      modelId = active.modelId,
      createdAt = active.createdAt,
      timeContextOffsetMinutes = active.timeContextOffsetMinutes,
      attachments = active.attachments;

  final List<ChatAttachment> attachments;
  final List<ChatMessage>? _versions;
  final Map<String, Object?> versionExtras;
  List<ChatMessage> get versions => _versions ?? [this];
  final int selectedIndex;

  final MessageRole role;
  final Map<String, Object?> extras;
  final int compactedTurns;
  final TokenUsage? usage;
  final ModelTurn? modelTurn;
  final String text;
  final bool interrupted;
  final String? id;
  final String? modelId;
  final String? createdAt;
  final int? timeContextOffsetMinutes;
  final SearchResults? search;
  // Only the user's readable text is sent to the model. The indices let the
  // preceding questionnaire show the submitted choices after reopening it.
  final ({int block, List<List<int>> selections})? answer;
}

class Conversation {
  Conversation({
    this.extras = const {},
    required this.id,
    required Iterable<ChatMessage> messages,
    this.customTitle,
    this.pinned = false,
    this.source,
    this.createdAtMs,
    this.updatedAtMs,
  }) : messages = List.unmodifiable(messages);

  final String id;
  final Map<String, Object?> extras;
  final List<ChatMessage> messages;
  final String? customTitle;
  final bool pinned;
  final String? source;
  final int? createdAtMs;
  final int? updatedAtMs;

  // Sync the marker as conversation metadata. Reading a reply must never
  // edit its message node (which would create a fork on another device).
  static const _unreadKey = 'unreadReplyAt';
  String? get unreadReplyAt {
    final last = messages.lastOrNull;
    if (last == null || last.role != MessageRole.assistant) return null;
    return last.createdAt == extras[_unreadKey] ? last.createdAt : null;
  }

  String get title {
    final name = customTitle?.trim();
    if (name != null && name.isNotEmpty) return name;
    if (messages.isEmpty) return '新对话';
    final first = messages.where((m) => m.role == MessageRole.user).firstOrNull;
    if (first == null) return '新对话';
    final question = first.text.trim();
    return question.isEmpty
        ? first.attachments.firstOrNull?.name ?? '新对话'
        : question;
  }

  Conversation withMessages(Iterable<ChatMessage> messages) =>
      copyWith(messages: messages);

  Conversation copyWith({
    String? customTitle,
    bool? pinned,
    Iterable<ChatMessage>? messages,
    int? updatedAtMs,
    bool? unreadReply,
  }) {
    var metadata = extras;
    if (unreadReply != null) {
      metadata = {...extras}..remove(_unreadKey);
      if (unreadReply) {
        metadata[_unreadKey] =
            (messages ?? this.messages).lastOrNull?.createdAt;
      }
    }
    return Conversation(
      extras: metadata,
      id: id,
      messages: messages ?? this.messages,
      customTitle: customTitle ?? this.customTitle,
      pinned: pinned ?? this.pinned,
      source: source,
      createdAtMs: createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }
}

/// The installed reader cannot safely interpret a newer storage contract.
class UnsupportedStorageVersion extends FormatException {
  const UnsupportedStorageVersion() : super('当前版本无法读取这份数据。原文件已保留，请更新轻叙后重试。');
}

abstract interface class ChatStore {
  Future<ApiSettings> readSettings();
  Future<void> writeSettings(ApiSettings settings);
  Future<List<Conversation>> readConversations();
  Future<void> writeConversations(List<Conversation> conversations);
}

// Legacy replies used local IDs. Keep those for display and assign each
// batch a distinct range when referencing it from a later message.
class ConversationImages {
  final entries = <int, ({int index, SearchResults owner})>{};
  int offset = 0;

  ConversationImages(List<ChatMessage> history) {
    for (final (index, message) in history.indexed) {
      if (message.role != MessageRole.assistant) continue;
      // Reserve ranges for alternative replies too. Switching versions must
      // never redirect a later reference to a different search result.
      for (final (version, reply) in message.versions.indexed) {
        final search = reply.search;
        if (search == null || search.images.isEmpty) continue;
        final start = search.imageOffset == 0 ? offset : search.imageOffset;
        final end = start + search.images.length;
        if (end > offset) offset = end;
        if (message.selectedIndex != version || reply.interrupted) continue;
        final owner = start == search.imageOffset
            ? search
            : SearchResults(images: search.images, imageOffset: start);
        for (var i = 1; i <= search.images.length; i++) {
          entries[start + i] = (index: index, owner: owner);
        }
      }
    }
  }

  SearchResults? before(int index, int id) {
    final item = entries[id];
    return item != null && item.index < index ? item.owner : null;
  }
}
