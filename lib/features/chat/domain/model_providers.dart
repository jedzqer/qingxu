import 'chat_models.dart';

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
    required this.toolsEnabled,
  });

  final String name;
  final ApiFormat format;
  final String baseUrl;
  final String apiKey;
  final Map<String, ModelCapabilities> models;
  final bool enabled;
  final bool toolsEnabled;

  ModelProvider withEnabled(bool value) => ModelProvider(
    name: name,
    format: format,
    baseUrl: baseUrl,
    apiKey: apiKey,
    models: models,
    enabled: value,
    toolsEnabled: toolsEnabled,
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
      toolsEnabled: toolsEnabled,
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
          group.any((item) => item.model == settings.model);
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
        toolsEnabled: selected ? settings.toolsEnabled : first.toolsEnabled,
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
        toolsEnabled: settings.toolsEnabled,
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
        !provider.models.containsKey(model)) {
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
    final active = selected != null && selected.enabled ? selected : null;
    final modelId = active == null
        ? ''
        : active.models.containsKey(model)
        ? model
        : active.models.keys.first;
    return settings.copyWith(
      profiles: List.unmodifiable(next.expand((provider) => provider.profiles)),
      format: active?.format ?? ApiFormat.chatCompletions,
      baseUrl: active?.baseUrl ?? const ApiSettings().baseUrl,
      model: modelId,
      capabilities: active?.models[modelId] ?? const ModelCapabilities(),
      apiKey: active?.apiKey ?? '',
      toolsEnabled:
          active != null &&
          active.format == ApiFormat.chatCompletions &&
          active.toolsEnabled,
    );
  }
}
