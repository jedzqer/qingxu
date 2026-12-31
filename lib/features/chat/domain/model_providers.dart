import 'chat_models.dart';
import 'model_client.dart';

/// The endpoint is a reviewed local default. Public catalog data can only
/// supplement model metadata, never configure where credentials are sent.
class ProviderPreset {
  const ProviderPreset(
    this.id,
    this.name,
    this.baseUrl, [
    this.format = ApiFormat.chatCompletions,
  ]);

  final String id;
  final String name;
  final String baseUrl;
  final ApiFormat format;

  static const openRouter = ProviderPreset(
    'openrouter',
    'OpenRouter',
    'https://openrouter.ai/api/v1',
  );

  static const all = [
    ProviderPreset('deepseek', 'DeepSeek', 'https://api.deepseek.com/v1'),
    ProviderPreset(
      'alibaba-cn',
      '阿里云百炼',
      'https://dashscope.aliyuncs.com/compatible-mode/v1',
    ),
    ProviderPreset('moonshotai-cn', 'Kimi', 'https://api.moonshot.cn/v1'),
    ProviderPreset('zhipuai', '智谱 AI', 'https://open.bigmodel.cn/api/paas/v4'),
    ProviderPreset('siliconflow-cn', '硅基流动', 'https://api.siliconflow.cn/v1'),
    ProviderPreset(
      'volcengine',
      '火山方舟',
      'https://ark.cn-beijing.volces.com/api/v3',
    ),
    ProviderPreset('openai', 'OpenAI', 'https://api.openai.com/v1'),
    ProviderPreset(
      'anthropic',
      'Anthropic',
      'https://api.anthropic.com/v1',
      ApiFormat.anthropic,
    ),
    ProviderPreset(
      'google',
      'Google Gemini',
      'https://generativelanguage.googleapis.com/v1beta',
      ApiFormat.gemini,
    ),
    openRouter,
    ProviderPreset('xai', 'xAI', 'https://api.x.ai/v1'),
    ProviderPreset('mistral', 'Mistral', 'https://api.mistral.ai/v1'),
  ];

  static ProviderPreset? forEndpoint(String endpoint) {
    if (!ApiSettings.isValidBaseUrl(endpoint)) return null;
    final uri = Uri.parse(endpoint);
    final path = uri.path
        .replaceFirst(RegExp(r'/+$'), '')
        .replaceFirst(
          RegExp(r'/(chat/completions|responses|messages|models)$'),
          '',
        );
    final base = uri.replace(path: path).toString();
    if (base == 'https://api.deepseek.com') {
      return all.singleWhere((p) => p.id == 'deepseek');
    }
    return all.where((p) => p.baseUrl == base).firstOrNull;
  }
}

typedef CapabilityCandidate = ({
  String provider,
  String id,
  ModelCapabilities capabilities,
});

class CapabilitySuggestions {
  final _index = <String, List<CapabilityCandidate>>{};
  static final _separator = RegExp(r'[_ ]+|(?<=[0-9])[.](?=[0-9])');
  static final _suffix = RegExp(
    r'(?::(?:free|nitro|online|extended)|-(?:non-thinking|thinking|latest|20[0-9]{2}-?[0-9]{2}-?[0-9]{2}))$',
  );
  static String _key(String id) =>
      id.split('/').last.trim().toLowerCase().replaceAll(_separator, '-');
  CapabilitySuggestions(CapabilityCatalog catalog) {
    catalog.forEach((provider, models) {
      models.forEach((id, capabilities) {
        final key = _key(id);
        if (key.isNotEmpty) {
          (_index[key] ??= []).add((
            provider: provider,
            id: id,
            capabilities: capabilities,
          ));
        }
      });
    });
  }
  List<CapabilityCandidate> forModel(String id, {String? provider}) {
    var key = _key(id);
    while (!_index.containsKey(key)) {
      final shorter = key.replaceFirst(_suffix, '');
      if (shorter == key) return [];
      key = shorter;
    }
    final parts = id.toLowerCase().split('/');
    final upstream = parts.length > 1 ? parts[parts.length - 2] : null;
    final origin = _origins.entries
        .where((e) => key.startsWith(e.key))
        .firstOrNull
        ?.value;
    int rank(CapabilityCandidate c) {
      if (c.provider == provider) return 0;
      if (c.provider == upstream) return 1;
      if (c.provider == origin) return 2;
      return c.id.contains('/') ? 4 : 3;
    }

    return [..._index[key]!]..sort((a, b) {
      final order = rank(a).compareTo(rank(b));
      if (order != 0) return order;
      final source = a.provider.compareTo(b.provider);
      return source != 0 ? source : a.id.compareTo(b.id);
    });
  }
}

const _origins = {
  'gpt-': 'openai',
  'claude-': 'anthropic',
  'gemini-': 'google',
  'deepseek-': 'deepseek',
  'grok-': 'xai',
  'kimi-': 'moonshotai',
  'minimax-': 'minimax',
  'glm-': 'zhipuai',
  'qwen': 'alibaba',
};

extension CapabilityLookup on CapabilityCatalog {
  ModelCapabilities? lookup(String id, {String? provider}) {
    final direct = this[provider]?[id];
    if (direct != null) return direct;

    // A gateway may expose the upstream model as provider/model.
    final slash = id.indexOf('/');
    if (slash > 0) {
      final upstream = this[id.substring(0, slash)]?[id.substring(slash + 1)];
      if (upstream != null) return upstream;
    }
    for (final origin in _origins.entries) {
      if (!id.startsWith(origin.key)) continue;
      final official = this[origin.value]?[id];
      if (official != null) return official;
    }

    // Never let directory order decide between conflicting entries.
    ModelCapabilities? match;
    for (final models in values) {
      final candidate = models[id];
      if (candidate == null) continue;
      if (match != null && match.metadata != candidate.metadata) return null;
      match = candidate;
    }
    return match;
  }
}

extension PublicModelMetadata on ModelCapabilities {
  (bool, bool, int?, int?, int?, String) get metadata => (
    vision,
    reasoning,
    contextLength,
    maxInputTokens,
    maxOutputTokens,
    efforts.join(','),
  );

  /// Only fill gaps. An endpoint can have lower limits than a public model,
  /// and an explicit opt-out must survive subsequent catalog refreshes.
  ModelCapabilities supplement(ModelCapabilities metadata) => copyWith(
    vision: vision || metadata.vision,
    reasoning: reasoning || metadata.reasoning,
    efforts: metadata.reasoning && !manualEfforts ? metadata.efforts : efforts,
    contextLength: contextLength ?? metadata.contextLength,
    maxInputTokens: maxInputTokens ?? metadata.maxInputTokens,
    maxOutputTokens: maxOutputTokens ?? metadata.maxOutputTokens,
  );
}

/// One card shares a credential and tool preference across its models. The
/// secure store and importer keep their flat, one-profile-per-model format.
class ModelProvider {
  const ModelProvider({
    required this.name,
    required this.format,
    required this.baseUrl,
    required this.apiKey,
    required this.models,
    required this.enabled,
    this.decisionModels = const {},
    this.drawingModels = const {},
    this.voiceModels = const {},
  });

  final String name;
  final ApiFormat format;
  final String baseUrl;
  final String apiKey;
  final Map<String, ModelCapabilities> models;
  final bool enabled;
  final Set<String> decisionModels;
  final Set<String> drawingModels;
  final Set<String> voiceModels;

  Iterable<String> get chatModels => models.keys.where(
    (model) =>
        !decisionModels.contains(model) &&
        !drawingModels.contains(model) &&
        !voiceModels.contains(model),
  );

  ModelProvider withEnabled(bool value) => ModelProvider(
    name: name,
    format: format,
    baseUrl: baseUrl,
    apiKey: apiKey,
    models: models,
    enabled: value,
    decisionModels: decisionModels,
    drawingModels: drawingModels,
    voiceModels: voiceModels,
  );

  Iterable<ApiProfile> get profiles => models.entries.map(
    (entry) => ApiProfile(
      name: name,
      baseUrl: baseUrl,
      format: format,
      model: entry.key,
      capabilities: entry.value,
      apiKey: apiKey,
      enabled: enabled,
      kind: decisionModels.contains(entry.key)
          ? ModelKind.decision
          : drawingModels.contains(entry.key)
          ? ModelKind.drawing
          : voiceModels.contains(entry.key)
          ? ModelKind.voice
          : ModelKind.chat,
    ),
  );
}

/// Updates change both the provider list and the active request settings
/// together, including clearing the current key when its provider is removed.
class ModelCatalog {
  ModelCatalog(this.settings) {
    final groups = <(String, ApiFormat, String, String), List<ApiProfile>>{};
    for (final profile in settings.profiles) {
      final key = (
        profile.name,
        profile.format,
        profile.baseUrl,
        profile.apiKey,
      );
      (groups[key] ??= []).add(profile);
    }
    for (final group in groups.values) {
      final first = group.first;
      final selected =
          current == null &&
          settings.isConfigured &&
          first.format == settings.format &&
          first.baseUrl == settings.baseUrl &&
          first.apiKey == settings.apiKey &&
          group.any(
            (item) =>
                item.model == settings.model && item.kind == ModelKind.chat,
          );
      final provider = ModelProvider(
        name: first.name,
        format: first.format,
        baseUrl: first.baseUrl,
        apiKey: first.apiKey,
        models: Map.unmodifiable({
          for (final item in group)
            item.model: selected && item.model == settings.model
                ? settings.capabilities
                : item.capabilities,
        }),
        enabled: selected || first.enabled,
        voiceModels: Set.unmodifiable([
          for (final item in group)
            if (item.kind == ModelKind.voice) item.model,
        ]),
        drawingModels: Set.unmodifiable([
          for (final item in group)
            if (item.kind == ModelKind.drawing) item.model,
        ]),
        decisionModels: Set.unmodifiable([
          for (final item in group)
            if (item.kind == ModelKind.decision) item.model,
        ]),
      );
      providers.add(provider);
      if (selected) current = provider;
    }
    // A manually configured legacy model need not be in profiles.
    if (current == null && settings.isConfigured) {
      final legacy = ModelProvider(
        name: settings.baseUrl == ApiSettings.demoUrl
            ? '离线测试'
            : Uri.parse(settings.baseUrl).host,
        format: settings.format,
        baseUrl: settings.baseUrl,
        models: {settings.model: settings.capabilities},
        apiKey: settings.apiKey,
        enabled: true,
      );
      providers.insert(0, legacy);
      current = legacy;
    }
  }

  final ApiSettings settings;
  final providers = <ModelProvider>[];
  ModelProvider? current;

  ApiSettings choose(ModelProvider provider, String model) {
    if (!providers.contains(provider) ||
        !provider.enabled ||
        !provider.chatModels.contains(model)) {
      throw ArgumentError('请选择已启用供应商的模型。');
    }
    return _settings(providers, provider, model);
  }

  ApiSettings update(ModelProvider? original, ModelProvider? replacement) {
    final next = [...providers];
    if (original != null) {
      final index = next.indexOf(original);
      if (replacement == null) {
        next.removeAt(index);
      } else {
        next[index] = replacement;
      }
    } else if (replacement != null) {
      next.add(replacement);
    }
    // Never silently switch services when deleting or disabling the current one.
    final active = current == null || current == original
        ? replacement
        : current;
    return _settings(next, active, settings.model);
  }

  ApiSettings _settings(
    List<ModelProvider> next,
    ModelProvider? selected,
    String model,
  ) {
    final active =
        selected != null && selected.enabled && selected.chatModels.isNotEmpty
        ? selected
        : null;
    final modelId = active == null
        ? ''
        : active.chatModels.contains(model)
        ? model
        : active.chatModels.first;
    // A provider card groups a flat list. Keep each model's opaque metadata
    // when rebuilding that list, scoped to its original endpoint and account.
    (String, ApiFormat, String, String, String) identity(ApiProfile p) =>
        (p.name, p.format, p.baseUrl, p.apiKey, p.model);
    final extras = {
      for (final p in settings.profiles)
        if (p.extras.isNotEmpty) identity(p): p.extras,
    };
    final title = settings.titleProfile;
    final drawing = settings.drawingProfile;
    return settings.copyWith(
      profiles: List.unmodifiable([
        for (final p in next.expand((provider) => provider.profiles))
          p.copyWith(
            extras: extras[identity(p)],
            drawingTool:
                p.canDraw &&
                drawing != null &&
                identity(p) == identity(drawing),
            titleModel:
                p.canName && title != null && identity(p) == identity(title),
          ),
      ]),
      format: active?.format ?? ApiFormat.chatCompletions,
      baseUrl: active?.baseUrl ?? const ApiSettings().baseUrl,
      model: modelId,
      capabilities: active?.models[modelId] ?? const ModelCapabilities(),
      apiKey: active?.apiKey ?? '',
    );
  }
}
