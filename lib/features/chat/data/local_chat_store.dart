import 'dart:convert';
import 'dart:isolate';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../../sync/sync_pack.dart';
import '../domain/chat_models.dart';
import 'conversation_database.dart';
import 'extra_fields.dart';

typedef SyncResult = ({
  List<Conversation>? history,
  Map<String, String> redirects,
  int forks,
  int count,
});

class LocalChatStore implements ChatStore {
  LocalChatStore({this.directory});
  final String? directory;
  String? syncTarget;
  Future<String> get path async =>
      directory ?? (await getApplicationSupportDirectory()).path;
  static const _vault = FlutterSecureStorage();
  static const _profile = 'qingxu.api.v1';

  @override
  Future<ApiSettings> readSettings() async {
    final saved = await _vault.read(key: _profile);
    if (saved == null) return const ApiSettings();
    final json = jsonDecode(saved) as Map<String, dynamic>;
    if ((json['version'] ?? 1) != 1) {
      throw const UnsupportedStorageVersion();
    }
    return ApiSettings(
      extras: extraFields(json, const {
        'version',
        'format',
        'baseUrl',
        'model',
        'apiKey',
        'toolsEnabled',
        'tavilyApiKey',
        'searchEnabled',
        'imageSearchEnabled',
        'autoLoadSearchImages', // Retire the opt-in flag on the next save.
        'autoLoadReplyImages',
        'capabilities',
        'onboardingCompleted',
        'profiles',
        'preferences',
      }),
      format: _format(json['format']),
      baseUrl: json['baseUrl'] as String,
      model: json['model'] as String,
      apiKey: json['apiKey'] as String,
      tavilyApiKey: json['tavilyApiKey'] as String? ?? '',
      searchEnabled: json['searchEnabled'] != false,
      imageSearchEnabled: json['imageSearchEnabled'] != false,
      autoLoadSearchImages: json['autoLoadReplyImages'] != false,
      capabilities: _readCapabilities(json),
      onboardingCompleted: json['onboardingCompleted'] == true,
      profiles: List.unmodifiable([
        for (final profile in json['profiles'] as List? ?? const [])
          ApiProfile(
            extras: extraFields(profile, const {
              'name',
              'format',
              'kind',
              'baseUrl',
              'model',
              'apiKey',
              'enabled',
              'titleModel',
              'drawingTool',
              'toolsEnabled',
              'capabilities',
            }),
            name: profile['name'] as String,
            baseUrl: profile['baseUrl'] as String,
            model: profile['model'] as String,
            apiKey: profile['apiKey'] as String,
            enabled: profile['enabled'] != false,
            titleModel: profile['titleModel'] == true,
            drawingTool: profile['drawingTool'] == true,
            capabilities: _readCapabilities(profile),
            format: _format(profile['format']),
            kind: profile['kind'] == null
                ? ModelKind.chat
                : ModelKind.values.asNameMap()[profile['kind']] ??
                      (throw const UnsupportedStorageVersion()),
          ),
      ]),
      preferences: _readPreferences(json['preferences']),
    );
  }

  @override
  Future<void> writeSettings(ApiSettings settings) => _vault.write(
    key: _profile,
    value: jsonEncode({
      ...settings.extras,
      'version': 1,
      'format': settings.format.name,
      'baseUrl': settings.baseUrl,
      'model': settings.model,
      'apiKey': settings.apiKey,
      if (settings.hasSearchKey) 'tavilyApiKey': settings.tavilyApiKey,
      'searchEnabled': settings.searchEnabled,
      'imageSearchEnabled': settings.imageSearchEnabled,
      'autoLoadReplyImages': settings.autoLoadSearchImages,
      if (!settings.capabilities.legacy)
        'capabilities': _encodeCapabilities(settings.capabilities),
      'onboardingCompleted': settings.onboardingCompleted,
      'profiles': [
        for (final profile in settings.profiles)
          {
            ...profile.extras,
            'name': profile.name,
            'baseUrl': profile.baseUrl,
            'model': profile.model,
            'apiKey': profile.apiKey,
            'enabled': profile.enabled,
            if (profile.titleModel) 'titleModel': true,
            if (profile.drawingTool) 'drawingTool': true,
            if (!profile.capabilities.legacy)
              'capabilities': _encodeCapabilities(profile.capabilities),
            'format': profile.format.name,
            if (profile.kind != ModelKind.chat) 'kind': profile.kind.name,
          },
      ],
      'preferences': _encodePreferences(settings.preferences),
    }),
  );

  ModelCapabilities _readCapabilities(Map model) {
    final flags = model['capabilities'];
    if (flags is! Map) {
      return const ModelCapabilities.legacy();
    }
    return ModelCapabilities(
      contextLength: ModelCapabilities.tokenLimit(flags['contextLength']),
      maxInputTokens: ModelCapabilities.tokenLimit(flags['maxInputTokens']),
      maxOutputTokens: ModelCapabilities.tokenLimit(flags['maxOutputTokens']),
      extras: extraFields(flags, const {
        'contextLength',
        'maxInputTokens',
        'maxOutputTokens',
        'vision',
        'decisionImageInput',
        'tools',
        'reasoning',
        'thinkingEnabled',
        'efforts',
        'manualEfforts',
        'effort',
      }),
      vision: flags['vision'] == true,
      decisionImageInput: switch (flags['decisionImageInput']) {
        final bool supported => supported,
        _ => null,
      },
      reasoning: flags['reasoning'] == true,
      thinkingEnabled: flags['thinkingEnabled'] != false,
      manualEfforts: flags['manualEfforts'] == true,
      efforts: ThinkingEffort.parse(flags['efforts']),
      effort: ThinkingEffort.values.asNameMap()[flags['effort']],
    );
  }

  Map<String, Object?> _encodeCapabilities(ModelCapabilities value) => {
    ...value.extras,
    'contextLength': ?value.contextLength,
    'maxInputTokens': ?value.maxInputTokens,
    'maxOutputTokens': ?value.maxOutputTokens,
    'vision': value.vision,
    'decisionImageInput': ?value.decisionImageInput,
    'reasoning': value.reasoning,
    'thinkingEnabled': value.thinkingEnabled,
    if (value.manualEfforts) 'manualEfforts': true,
    if (value.efforts.isNotEmpty)
      'efforts': value.efforts.map((e) => e.value).toList(),
    'effort': ?value.effort?.name,
  };

  ApiFormat _format(Object? name) => name == null
      ? ApiFormat.chatCompletions
      : ApiFormat.values.asNameMap()[name] ??
            (throw const UnsupportedStorageVersion());

  ChatPreferences _readPreferences(Object? json) {
    const defaults = ChatPreferences();
    if (json is! Map<String, dynamic>) return defaults;
    T? read<T>(String key) {
      final value = json[key];
      return value is T ? value : null;
    }

    final scale = read<num>('textScale');
    final turns = read<int>('contextTurns');
    final temperature = read<num>('temperature');
    return defaults.copyWith(
      extras: extraFields(json, _encodePreferences(defaults).keys.toSet()),
      theme: AppTheme.values.asNameMap()[json['theme']],
      accent: AppAccent.values.asNameMap()[json['accent']],
      textScale: scale != null && scale >= .85 && scale <= 1.3
          ? scale.toDouble()
          : null,
      reduceMotion: read<bool>('reduceMotion'),
      enterToSend: read<bool>('enterToSend'),
      timeAwareness: read<bool>('timeAwareness'),
      timeIntervalMinutes: switch (read<int>('timeIntervalMinutes')) {
        final int n when n >= 0 && n <= 1440 => n,
        _ => null,
      },
      showBubbles: read<bool>('showBubbles'),
      useInAppBrowser: read<bool>('useInAppBrowser'),
      renderHtmlCards: read<bool>('renderHtmlCards'),
      customPrompt: read<String>('customPrompt'),
      contextTurns: turns != null && turns >= 0 && turns <= 50 ? turns : null,
      temperature: temperature != null && temperature >= 0 && temperature <= 2
          ? temperature.toDouble()
          : null,
    );
  }

  Map<String, Object?> _encodePreferences(ChatPreferences preferences) => {
    ...preferences.extras,
    'theme': preferences.theme.name,
    'accent': preferences.accent.name,
    'textScale': preferences.textScale,
    'reduceMotion': preferences.reduceMotion,
    'enterToSend': preferences.enterToSend,
    'timeAwareness': preferences.timeAwareness,
    'timeIntervalMinutes': preferences.timeIntervalMinutes,
    'showBubbles': preferences.showBubbles,
    'useInAppBrowser': preferences.useInAppBrowser,
    'renderHtmlCards': preferences.renderHtmlCards,
    'customPrompt': preferences.customPrompt,
    'contextTurns': preferences.contextTurns,
    'temperature': preferences.temperature,
  };

  // Conversations are immutable. Reuse their identities to send only changed
  // records to the worker, even for histories with many large messages.
  Map<String, Conversation> _saved = const {};
  int? _revision;

  @override
  Future<List<Conversation>> readConversations() async {
    final path = await this.path;
    final (history, revision) = await Isolate.run(
      () => ConversationDatabase(path).read(),
    );
    _revision = revision;
    _saved = {for (final item in history) item.id: item};
    return history;
  }

  @override
  Future<void> writeConversations(List<Conversation> conversations) async {
    final snapshot = {for (final item in conversations) item.id: item};
    if (snapshot.length != conversations.length) throw const FormatException();
    final order = snapshot.keys.toList();
    final changes = {
      for (final item in conversations)
        if (!identical(_saved[item.id], item)) item.id: item,
    };
    final revision = _revision;
    final path = await this.path;
    final target = syncTarget;
    _revision = await Isolate.run(
      () => ConversationDatabase(path).write(order, changes, revision, target),
    );
    _saved = snapshot;
  }

  Future<SyncResult> receive(String target, SyncDownload input) async {
    final location = await path;
    final revision = _revision!;
    final result = await Isolate.run(
      () => ConversationDatabase(location).receive(target, input, revision),
    );
    _revision = result.revision;
    final order = result.order;
    // Keep object identity for untouched rows.
    final merged = order == null
        ? null
        : List<Conversation>.unmodifiable([
            for (final id in order) result.updates[id] ?? _saved[id]!,
          ]);
    if (merged != null) _saved = {for (final item in merged) item.id: item};
    return (
      history: merged,
      count: result.touched.length,
      redirects: result.redirects,
      forks: result.forks,
    );
  }
}
