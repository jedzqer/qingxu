part of 'api_settings_page.dart';

class _ProviderEditor extends StatefulWidget {
  const _ProviderEditor({
    required this.chat,
    required this.catalog,
    this.provider,
    this.preset,
    this.addDecision = false,
    this.addVoice = false,
  });
  final ChatController chat;
  final ModelCatalog catalog;
  final ModelProvider? provider;
  final ProviderPreset? preset;
  final bool addDecision;
  final bool addVoice;

  @override
  State<_ProviderEditor> createState() => _ProviderEditorState();
}

class _ProviderEditorState extends State<_ProviderEditor> {
  final _form = GlobalKey<FormState>();
  late final _original = widget.provider;
  late final _name = TextEditingController(
    text: _original?.name ?? widget.preset?.name,
  );
  late final _url = TextEditingController(
    text: _original?.baseUrl ?? widget.preset?.baseUrl ?? _format.defaultUrl,
  );
  final _model = TextEditingController();
  final _addressField = GlobalKey<FormFieldState<String>>();
  final _keyField = GlobalKey<FormFieldState<String>>();
  Uri? _keyDestination;
  final _modelField = GlobalKey<FormFieldState<String>>();
  late final _initialModels = <String, ModelCapabilities>{
    ...?_original?.models,
    if (widget.addDecision &&
        !(_original?.models.containsKey(defaultDecisionModel) ?? false))
      defaultDecisionModel: const ModelCapabilities(decisionImageInput: true),
  };
  late final _initialDecisionModels = <String>{
    ...?_original?.decisionModels,
    if (widget.addDecision &&
        !(_original?.models.containsKey(defaultDecisionModel) ?? false))
      defaultDecisionModel,
  };
  late final _capabilities = {..._initialModels};
  late final _decisionModels = {..._initialDecisionModels};
  late final _voiceModels = <String>{...?_original?.voiceModels};
  late final _drawingModels = <String>{...?_original?.drawingModels};
  String? _editingModel;
  late final _key = TextEditingController(text: _original?.apiKey);
  late ApiFormat _format =
      _original?.format ?? widget.preset?.format ?? ApiFormat.chatCompletions;
  late bool _enabled = _original?.enabled ?? true;
  bool _hideKey = true;
  bool _saving = false;
  String? _error;

  late final _fields = Listenable.merge([_name, _url, _key, _model]);

  bool get _dirty {
    final original = _original;
    final preset = widget.preset;
    final format =
        original?.format ?? preset?.format ?? ApiFormat.chatCompletions;
    if (_format != format ||
        _name.text.trim() != (original?.name ?? preset?.name ?? '') ||
        _url.text.trim() !=
            (original?.baseUrl ?? preset?.baseUrl ?? format.defaultUrl) ||
        _key.text.trim() != (original?.apiKey ?? '') ||
        _enabled != (original?.enabled ?? true) ||
        _model.text.trim().isNotEmpty) {
      return true;
    }
    if (!setEquals(_voiceModels, _original?.voiceModels ?? const <String>{})) {
      return true;
    }
    if (!setEquals(_decisionModels, _initialDecisionModels)) return true;
    if (!setEquals(
      _drawingModels,
      _original?.drawingModels ?? const <String>{},
    )) {
      return true;
    }
    if (_capabilities.length != _initialModels.length) return true;
    final ids = _initialModels.keys.iterator;
    for (final entry in _capabilities.entries) {
      if (!ids.moveNext() || ids.current != entry.key) return true;
      final before = _initialModels[entry.key]!;
      final after = entry.value;
      if (identical(before, after)) continue;
      if (before.metadata != after.metadata ||
          before.decisionImageInput != after.decisionImageInput ||
          before.thinkingEnabled != after.thinkingEnabled ||
          before.manualEfforts != after.manualEfforts ||
          before.effort != after.effort) {
        return true;
      }
    }
    return false;
  }

  void _changeFormat(ApiFormat? format) {
    if (format == null || format == _format) return;
    setState(() {
      final address = _url.text.trim();
      if (_original == null &&
          widget.preset == null &&
          _key.text.isEmpty &&
          address == _format.defaultUrl) {
        _url.text = format.defaultUrl;
      } else if (ApiSettings.isValidBaseUrl(address)) {
        // Keep the provider's base URL. The client appends the new endpoint.
        final suffix = switch (_format) {
          ApiFormat.chatCompletions => RegExp(r'/chat/completions/*$'),
          ApiFormat.responses => RegExp(r'/responses/*$'),
          ApiFormat.anthropic => RegExp(r'/messages/*$'),
          ApiFormat.gemini => RegExp(
            r'/models(?:/[^/]+:(?:streamGenerateContent|generateContent))?/*$',
          ),
        };
        final uri = Uri.parse(address);
        if (suffix.hasMatch(uri.path)) {
          _url.text = uri
              .replace(path: uri.path.replaceFirst(suffix, ''))
              .toString();
        }
      }
      _format = format;
      _hideKey = true;
      _keyDestination = null;
      _error = null;
    });
  }

  Future<void> _remove() async {
    final approved = await showDialog<bool>(
      useRootNavigator: false,
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('移除供应商？'),
        scrollable: true,
        content: Text('将移除「${_original!.name}」的所有模型和密钥。已有对话会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (mounted && approved == true) await _commit(null);
  }

  Set<String> get _pending => _model.text
      .split(RegExp(r'[\r\n,，]+'))
      .map((id) => id.trim())
      .where((id) => id.isNotEmpty)
      .toSet();

  Set<String> get _savedVoiceModels => {
    ..._voiceModels,
    if (widget.addVoice)
      ..._pending.where((id) => !_capabilities.containsKey(id)),
  };
  Set<String> get _savedDecisionModels => {
    ..._decisionModels,
    if (widget.addDecision)
      ..._pending.where((id) => !_capabilities.containsKey(id)),
  };

  String? _validateModels(String? _) {
    final ids = _pending;
    if (ids.isEmpty && _capabilities.isEmpty) return '请输入模型 ID 或从列表中添加模型。';
    if (ids.any((id) => id.length > 512)) return '模型 ID 最长为 512 个字符。';
    if (ids.any((id) => RegExp(r'[\x00-\x1f]').hasMatch(id))) {
      return '模型 ID 不能包含控制字符。';
    }
    return null;
  }

  void _addModels(
    Map<String, ModelCapabilities> additions, {
    bool decisions = false,
    bool voice = false,
  }) {
    final fresh = additions.keys
        .where((id) => !_capabilities.containsKey(id))
        .toList();
    setState(() {
      for (final id in fresh) {
        _capabilities[id] = additions[id]!;
      }
      if (voice) _voiceModels.addAll(fresh);
      if (decisions) {
        for (final entry in additions.entries) {
          final images = entry.value.decisionImageInput;
          if (images != null && _decisionModels.contains(entry.key)) {
            _capabilities[entry.key] = _capabilities[entry.key]!.copyWith(
              decisionImageInput: images,
            );
          }
        }
        _decisionModels.addAll(fresh);
      }
      _editingModel = fresh.firstOrNull ?? additions.keys.firstOrNull;
      _error = null;
    });
    _modelField.currentState?.validate();
  }

  void _addManual() {
    if (_saving || !_modelField.currentState!.validate()) return;
    final ids = _pending;
    if (ids.isEmpty) return;
    _model.clear();
    _addModels(
      {for (final id in ids) id: const ModelCapabilities()},
      decisions: widget.addDecision,
      voice: widget.addVoice,
    );
  }

  Future<void> _fetchModels({bool voice = false}) async {
    FocusScope.of(context).unfocus();
    for (final field in [_addressField, _keyField]) {
      if (!field.currentState!.validate()) {
        await Scrollable.ensureVisible(field.currentContext!, alignment: .35);
        return;
      }
    }
    if (voice && _key.text.trim().isEmpty) {
      setState(() => _error = '请输入 OpenRouter API Key。');
      return;
    }
    final load = voice ? widget.chat.listVoiceModels : widget.chat.listModels;
    if (load == null) return;
    final settings = ApiSettings(
      format: _format,
      baseUrl: _url.text.trim(),
      apiKey: _key.text.trim(),
    );
    await _pickModels(
      (cancellation) => load(settings, cancellation),
      voice: voice,
    );
  }

  Future<void> _pickModels(
    DecisionModelListLoader load, {
    bool decisions = false,
    bool voice = false,
  }) async {
    FocusScope.of(context).unfocus();
    final added = await showDialog<Map<String, ModelCapabilities>>(
      context: context,
      useRootNavigator: false,
      builder: (_) => _ModelChooser(
        load: load,
        existing: decisions
            ? {
                for (final entry in _capabilities.entries)
                  if (!_decisionModels.contains(entry.key) ||
                      entry.value.decisionImageInput != null)
                    entry.key,
              }
            : {..._capabilities.keys, ..._pending},
        decisions: decisions,
      ),
    );
    if (mounted && added != null) {
      _addModels(added, decisions: decisions, voice: voice);
    }
  }

  Future<void> _supplement(ProviderPreset? preset) async {
    FocusScope.of(context).unfocus();
    final catalog = await showDialog<CapabilityCatalog>(
      context: context,
      useRootNavigator: false,
      builder: (_) => _CapabilityDownload(widget.chat.loadCapabilities!),
    );
    if (!mounted || catalog == null) return;
    final matches = <String, ModelCapabilities>{};
    final suggestions = <String, List<CapabilityCandidate>>{};
    late final index = CapabilitySuggestions(catalog);
    for (final id in _capabilities.keys) {
      if (_decisionModels.contains(id) ||
          _voiceModels.contains(id) ||
          _drawingModels.contains(id)) {
        continue;
      }
      final exact = catalog.lookup(id, provider: preset?.id);
      if (exact != null) {
        matches[id] = exact;
        continue;
      }
      final candidates = index.forModel(id, provider: preset?.id);
      if (candidates.isNotEmpty) suggestions[id] = candidates;
    }
    if (suggestions.isNotEmpty) {
      final selected = {
        for (final entry in suggestions.entries) entry.key: entry.value.first,
      };
      final apply = await showDialog<bool>(
        context: context,
        useRootNavigator: false,
        builder: (context) => StatefulBuilder(
          builder: (context, refresh) => UnsavedChangesScope(
            dirty: suggestions.entries.any(
              (entry) => selected[entry.key] != entry.value.first,
            ),
            title: '应用所选模型能力？',
            message: '能力来源已更改。应用后还需保存供应商设置。',
            confirmLabel: '应用所选',
            onSave: () => Navigator.pop(context, true),
            child: AlertDialog(
              title: const Text('确认相似模型'),
              content: SizedBox(
                width: 440,
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    const Text('请选择能力来源。模型 ID 保持不变，保存设置后生效。'),
                    for (final entry in suggestions.entries) ...[
                      const SizedBox(height: 16),
                      Text(
                        entry.key,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      DropdownButton<CapabilityCandidate>(
                        isExpanded: true,
                        value: selected[entry.key],
                        hint: const Text('跳过'),
                        items: [
                          const DropdownMenuItem<CapabilityCandidate>(
                            child: Text('跳过'),
                          ),
                          for (final c in entry.value)
                            DropdownMenuItem(
                              value: c,
                              child: Text(
                                '${c.provider} · ${c.id}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) => refresh(() {
                          if (value == null) {
                            selected.remove(entry.key);
                          } else {
                            selected[entry.key] = value;
                          }
                        }),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('仅精确匹配'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('应用所选'),
                ),
              ],
            ),
          ),
        ),
      );
      if (!mounted || apply == null) return;
      if (apply) {
        matches.addAll(selected.map((id, c) => MapEntry(id, c.capabilities)));
      }
    }
    var updated = 0;
    var unmatched = 0;
    setState(() {
      _capabilities.updateAll((id, current) {
        final metadata = matches[id];
        if (metadata == null) {
          unmatched++;
          return current;
        }
        final next = current.supplement(metadata);
        if (next.metadata == current.metadata) return current;
        updated++;
        return next;
      });
    });
    final message = [
      if (updated > 0)
        '已补全 $updated 个模型，保存设置后生效。'
      else if (unmatched < _capabilities.length)
        '已匹配的模型无需补充。',
      if (unmatched > 0) '$unmatched 个模型未匹配或已跳过，已保留原设置。',
    ].join();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save() async {
    if (_saving) return;
    final invalid = _form.currentState!.validateGranularly();
    if (invalid.isNotEmpty) {
      await Scrollable.ensureVisible(invalid.first.context, alignment: .35);
      return;
    }
    final url = _url.text.trim();
    final decisionModels = _savedDecisionModels;
    if (_savedVoiceModels.isNotEmpty && !ApiProfile.isOpenRouterEndpoint(url)) {
      setState(() => _error = '语音模型需要使用 OpenRouter 的 HTTPS 服务地址。');
      return;
    }
    if (_drawingModels.isNotEmpty &&
        !ApiProfile.supportsDrawing(_format, url)) {
      setState(
        () => _error =
            '画图需要使用 OpenRouter 或兼容 OpenAI 图片生成接口的服务，请选择 OpenAI 协议并检查地址。',
      );
      await Scrollable.ensureVisible(
        _addressField.currentContext!,
        alignment: .35,
      );
      return;
    }
    if (decisionModels.isNotEmpty && !ApiProfile.isOpenRouterEndpoint(url)) {
      setState(() => _error = '决策模型需要使用 OpenRouter 的 HTTPS 服务地址。');
      await Scrollable.ensureVisible(
        _addressField.currentContext!,
        alignment: .35,
      );
      return;
    }
    final provider = ModelProvider(
      name: _name.text.trim().isEmpty ? Uri.parse(url).host : _name.text.trim(),
      format: _format,
      baseUrl: url,
      models: {
        ..._capabilities,
        for (final id in _pending)
          if (!_capabilities.containsKey(id)) id: const ModelCapabilities(),
      },
      apiKey: _key.text.trim(),
      enabled: _enabled,
      decisionModels: Set.unmodifiable(decisionModels),
      voiceModels: Set.unmodifiable(_savedVoiceModels),
      drawingModels: Set.unmodifiable(_drawingModels),
    );
    // The active model in legacy settings has no provider ID. Keep its
    // combination of endpoint, protocol, credential and model unambiguous.
    for (final other in widget.catalog.providers) {
      if (other != _original &&
          other.format == provider.format &&
          other.baseUrl == url &&
          other.apiKey == provider.apiKey &&
          (other.name == provider.name ||
              other.models.keys.any(provider.models.containsKey))) {
        setState(() => _error = '该服务已存在相同的供应商或模型，请在原卡片中编辑。');
        return;
      }
    }
    await _commit(provider);
  }

  Future<void> _commit(ModelProvider? provider) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final saved = await widget.chat.saveSettings(
      widget.catalog.update(_original, provider),
    );
    if (!mounted) return;
    if (saved) {
      if (provider == null) _key.clear();
      Navigator.pop(context);
    } else {
      setState(() {
        _saving = false;
        _error = '无法保存到系统安全存储，请重试。';
      });
    }
  }

  String? _validateKey(String? value) {
    final key = (value ?? '').trim();
    if (key.isEmpty) {
      if (_savedVoiceModels.isNotEmpty ||
          _savedDecisionModels.isNotEmpty ||
          (_drawingModels.isNotEmpty &&
              ApiProfile.isOpenRouterEndpoint(_url.text.trim()))) {
        return '请输入 OpenRouter API Key。';
      }
      return null;
    }
    if (key == widget.chat.settings.tavilyApiKey) {
      return '这是 Tavily 搜索密钥，请填写模型服务的密钥。';
    }
    if (RegExp(r'[^!-~]').hasMatch(key)) return '密钥不能包含空格或特殊控制字符。';
    final destination = Uri.tryParse(_url.text.trim());
    if (destination == null) return null;
    bool sameService(Uri original) {
      return destination.scheme == original.scheme &&
          destination.authority == original.authority;
    }

    final original = _original;
    const changedService = 'API 服务地址已更换，请填写该服务的密钥，或清空密钥。';
    if (original != null && original.apiKey == key) {
      if (sameService(Uri.parse(original.baseUrl))) return null;
      if (original.format == _format) return changedService;
      // Never carry the saved key to a new host automatically.
      if (_keyDestination == null || !sameService(_keyDestination!)) {
        return 'API 服务地址已更换，请核对地址后重新输入密钥。';
      }
    }
    final known = widget.catalog.providers.where(
      (provider) => provider != original && provider.apiKey == key,
    );
    if (known.isNotEmpty &&
        !known.any((p) => sameService(Uri.parse(p.baseUrl)))) {
      return changedService;
    }
    return null;
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  Widget _modelCard(String model) {
    final capabilities = _capabilities[model]!;
    final expanded = _editingModel == model;
    final decision = _decisionModels.contains(model);
    final drawing = _drawingModels.contains(model);
    final voice = _voiceModels.contains(model);
    final kind = voice
        ? ModelKind.voice
        : drawing
        ? ModelKind.drawing
        : decision
        ? ModelKind.decision
        : ModelKind.chat;
    void setCapabilities(ModelCapabilities value) =>
        setState(() => _capabilities[model] = value);
    final theme = Theme.of(context);
    return Card.filled(
      key: ValueKey(model),
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      color: theme.colorScheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () =>
                setState(() => _editingModel = expanded ? null : model),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          model,
                          style: theme.textTheme.titleSmall,
                          maxLines: expanded ? null : 2,
                          overflow: expanded ? null : TextOverflow.ellipsis,
                        ),
                        if (!expanded)
                          Text(
                            voice
                                ? ModelKind.voice.label
                                : drawing
                                ? ModelKind.drawing.label
                                : decision
                                ? decisionImageInputLabel(
                                    capabilities.decisionImageInput,
                                  )
                                : _limitText(capabilities) ?? '配置模型类型与能力',
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                  if (!expanded && kind == ModelKind.chat)
                    _CapabilityIcons(capabilities),
                  Icon(
                    expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                  ),
                  IconButton(
                    tooltip: '移除模型 $model',
                    icon: const Icon(
                      Icons.remove_circle_outline_rounded,
                      size: 20,
                    ),
                    onPressed: () => setState(() {
                      _capabilities.remove(model);
                      _decisionModels.remove(model);
                      _voiceModels.remove(model);
                      _drawingModels.remove(model);
                      if (expanded) _editingModel = null;
                    }),
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 8),
                  DropdownButtonFormField<ModelKind>(
                    key: ValueKey((model, kind)),
                    initialValue: kind,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '模型类型'),
                    items: [
                      for (final kind in ModelKind.values)
                        DropdownMenuItem(value: kind, child: Text(kind.label)),
                    ],
                    onChanged: _saving
                        ? null
                        : (kind) => setState(() {
                            _voiceModels.remove(model);
                            _drawingModels.remove(model);
                            _decisionModels.remove(model);
                            if (kind == ModelKind.voice) {
                              _voiceModels.add(model);
                            }
                            if (kind == ModelKind.decision) {
                              _decisionModels.add(model);
                            }
                            if (kind == ModelKind.drawing) {
                              _drawingModels.add(model);
                            }
                            _error = null;
                          }),
                  ),
                  const SizedBox(height: 8),
                  if (voice) ...[
                    const Text(
                      '用于实时语音对话，需要支持 OpenAI Realtime 事件的 OpenRouter 模型。',
                    ),
                  ] else if (drawing) ...[
                    const Text('在画图页使用。可在设置中允许对话模型调用此模型画图。'),
                  ] else if (decision) ...[
                    Text(
                      decisionImageInputLabel(capabilities.decisionImageInput),
                    ),
                    ?_limitSubtitle(capabilities),
                  ] else ...[
                    Wrap(
                      spacing: 8,
                      children: [
                        FilterChip(
                          label: const Text('视觉'),
                          selected: capabilities.vision,
                          onSelected: _saving
                              ? null
                              : (v) => setCapabilities(
                                  capabilities.copyWith(vision: v),
                                ),
                        ),
                        FilterChip(
                          label: const Text('思考'),
                          selected: capabilities.reasoning,
                          onSelected: _saving
                              ? null
                              : (v) => setCapabilities(
                                  capabilities.copyWith(
                                    reasoning: v,
                                    thinkingEnabled: v,
                                  ),
                                ),
                        ),
                      ],
                    ),
                    if (capabilities.reasoning)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('启用思考'),
                        subtitle: const Text('请求模型深入推理，可能增加耗时和费用。'),
                        value: capabilities.thinkingEnabled,
                        onChanged: _saving
                            ? null
                            : (v) => setCapabilities(
                                capabilities.copyWith(thinkingEnabled: v),
                              ),
                      ),
                    if (capabilities.reasoning) ...[
                      const Text('支持的思考级别'),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final level in ThinkingEffort.values)
                            FilterChip(
                              label: Text(level.title),
                              selected: capabilities.efforts.contains(level),
                              onSelected: _saving
                                  ? null
                                  : (selected) {
                                      final levels = capabilities.efforts
                                          .toSet();
                                      if (selected) {
                                        levels.add(level);
                                      } else {
                                        levels.remove(level);
                                      }
                                      setCapabilities(
                                        capabilities.copyWith(
                                          efforts: ThinkingEffort.values
                                              .where(levels.contains)
                                              .toList(),
                                          manualEfforts: true,
                                        ),
                                      );
                                    },
                            ),
                        ],
                      ),
                      const Text('按服务商文档勾选。None 表示支持显式关闭思考。'),
                      if (capabilities.manualEfforts)
                        TextButton(
                          onPressed: _saving
                              ? null
                              : () => setCapabilities(
                                  capabilities.copyWith(manualEfforts: false),
                                ),
                          child: const Text('允许下次从目录更新级别'),
                        ),
                    ],
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('上下文与输出限制'),
                      subtitle: Text(
                        _limitText(capabilities) ?? '按模型文档填写，单位为 token',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () async {
                        final edited = await _editLimits(context, capabilities);
                        if (mounted && edited != null) setCapabilities(edited);
                      },
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _connectionFields(ThemeData theme) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('连接设置', style: theme.textTheme.titleMedium),
      if (_original == null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.science_outlined),
            label: const Text('填入离线测试地址（无需密钥）'),
            onPressed: _saving
                ? null
                : () {
                    _url.text = ApiSettings.demoUrl;
                    _model.clear();
                    _capabilities
                      ..clear()
                      ..['mock'] = const ModelCapabilities();
                    _decisionModels.clear();
                    _voiceModels.clear();
                    _drawingModels.clear();
                    _editingModel = 'mock';
                    _key.clear();
                    setState(() {
                      _format = ApiFormat.chatCompletions;
                      _name.text = '离线测试';
                      _hideKey = true;
                    });
                  },
          ),
        ),
      const SizedBox(height: 12),
      TextFormField(
        controller: _name,
        enabled: !_saving,
        textInputAction: TextInputAction.next,
        inputFormatters: [LengthLimitingTextInputFormatter(256)],
        decoration: const InputDecoration(
          labelText: '供应商名称',
          hintText: '留空则使用服务域名',
        ),
      ),
      const SizedBox(height: 20),
      DropdownButtonFormField<ApiFormat>(
        key: ValueKey(_format),
        initialValue: _format,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'API 协议'),
        items: [
          for (final format in ApiFormat.values)
            DropdownMenuItem(
              value: format,
              child: Text(format.label, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: _saving ? null : _changeFormat,
      ),
      const SizedBox(height: 20),
      TextFormField(
        key: _addressField,
        controller: _url,
        enabled: !_saving,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.next,
        inputFormatters: [LengthLimitingTextInputFormatter(2048)],
        autocorrect: false,
        decoration: InputDecoration(
          labelText: 'API 地址',
          hintText: _format.defaultUrl,
          helperText: _format.addressHint,
          helperMaxLines: 2,
        ),
        validator: (value) => ApiSettings.isValidBaseUrl((value ?? '').trim())
            ? null
            : '请输入有效的 HTTP 或 HTTPS 地址。',
      ),
      const SizedBox(height: 20),
      TextFormField(
        key: _keyField,
        controller: _key,
        onChanged: (_) => _keyDestination = Uri.tryParse(_url.text.trim()),
        enabled: !_saving,
        obscureText: _hideKey,
        autocorrect: false,
        enableSuggestions: false,
        inputFormatters: [LengthLimitingTextInputFormatter(4096)],
        decoration: InputDecoration(
          labelText: 'API Key（可选）',
          helperText: '密钥保存在系统安全存储中。无需认证时可留空。',
          helperMaxLines: 2,
          errorMaxLines: 3,
          suffixIcon: IconButton(
            tooltip: _hideKey ? '显示密钥' : '隐藏密钥',
            onPressed: () => setState(() => _hideKey = !_hideKey),
            icon: Icon(
              _hideKey
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
            ),
          ),
        ),
        validator: _validateKey,
      ),
      const SizedBox(height: 12),
      Text(
        '获取列表和调用模型时会使用此地址与密钥。远程服务请使用 HTTPS。',
        style: theme.textTheme.bodySmall,
      ),
      const SizedBox(height: 12),
      SwitchListTile(
        title: const Text('启用供应商'),
        subtitle: const Text('在对应页面显示此供应商的模型'),
        value: _enabled,
        onChanged: _saving ? null : (value) => setState(() => _enabled = value),
      ),
    ],
  );

  Widget _modelFields(ThemeData theme) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Divider(height: 32),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '模型（${_capabilities.length}）',
            style: theme.textTheme.titleMedium,
          ),
          if (!widget.addDecision && !widget.addVoice)
            TextButton.icon(
              onPressed: widget.chat.listModels == null ? null : _fetchModels,
              icon: const Icon(Icons.cloud_download_outlined, size: 18),
              label: const Text('获取模型列表'),
            ),
          if (widget.chat.listVoiceModels != null)
            ValueListenableBuilder(
              valueListenable: _url,
              builder: (context, value, _) =>
                  ApiProfile.isOpenRouterEndpoint(value.text.trim())
                  ? TextButton.icon(
                      onPressed: () => _fetchModels(voice: true),
                      icon: const Icon(Icons.graphic_eq),
                      label: const Text('在线获取语音模型'),
                    )
                  : const SizedBox.shrink(),
            ),
          if (widget.chat.listDecisionModels case final load?)
            ValueListenableBuilder(
              valueListenable: _url,
              builder: (context, value, _) =>
                  ApiProfile.isOpenRouterEndpoint(value.text.trim())
                  ? TextButton.icon(
                      onPressed: () => _pickModels(load, decisions: true),
                      icon: const Icon(Icons.cloud_download_outlined, size: 18),
                      label: const Text('在线获取决策模型'),
                    )
                  : const SizedBox.shrink(),
            ),
        ],
      ),
      const SizedBox(height: 10),
      TextFormField(
        key: _modelField,
        controller: _model,
        minLines: 1,
        maxLines: 4,
        textInputAction: TextInputAction.done,
        onFieldSubmitted: (_) => _addManual(),
        autocorrect: false,
        enableSuggestions: false,
        validator: _validateModels,
        decoration: InputDecoration(
          labelText: '模型名称',
          hintText: widget.addVoice ? '例如 openai/gpt-realtime-2.1' : '输入模型 ID',
          helperText: '可批量粘贴，用换行或逗号分隔。',
          helperMaxLines: 2,
          errorMaxLines: 2,
          suffixIcon: IconButton(
            tooltip: '添加模型',
            onPressed: _addManual,
            icon: const Icon(Icons.add_circle_outline_rounded),
          ),
        ),
      ),
      const SizedBox(height: 14),
      if (_capabilities.isNotEmpty)
        Text('点开模型，设置模型类型与能力。', style: theme.textTheme.bodySmall),
      if (_capabilities.length >
              _decisionModels.length +
                  _drawingModels.length +
                  _voiceModels.length &&
          widget.chat.loadCapabilities != null)
        ValueListenableBuilder(
          valueListenable: _url,
          builder: (context, value, _) {
            final url = value.text.trim();
            if (!ApiSettings.isValidBaseUrl(url) ||
                Uri.parse(url).host == 'mock.invalid') {
              return const SizedBox.shrink();
            }
            final provider = ProviderPreset.forEndpoint(url);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextButton.icon(
                  onPressed: () => _supplement(provider),
                  icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                  label: const Text('从 models.dev 补全能力'),
                ),
                Text(
                  provider == null
                      ? '在本机按模型 ID 自动匹配，不上传密钥和模型名称。自定义服务的限制可能不同，请核对后保存。'
                      : '下载公开目录，在本机匹配 ${provider.name} 的模型，不上传密钥和模型名称。',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
              ],
            );
          },
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _fields,
    builder: (context, child) => UnsavedChangesScope(
      dirty: _dirty,
      saving: _saving,
      title: '保存供应商设置？',
      onSave: _save,
      child: child!,
    ),
    child: _page(context),
  );

  Widget _page(BuildContext context) {
    final theme = Theme.of(context);
    final ids = _capabilities.keys.toList();
    return Scaffold(
      appBar: AppBar(title: Text(_original == null ? '添加供应商' : '编辑供应商')),
      bottomNavigationBar: SettingsSaveBar(
        onSave: _save,
        saving: _saving,
        error: _error,
      ),
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: IgnorePointer(
              ignoring: _saving,
              child: Form(
                key: _form,
                child: CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _connectionFields(theme),
                            _modelFields(theme),
                          ],
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      sliver: SliverList.builder(
                        itemCount: ids.length,
                        itemBuilder: (context, index) => _modelCard(ids[index]),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 24),
                        child: _original == null
                            ? const SizedBox.shrink()
                            : TextButton.icon(
                                icon: const Icon(Icons.delete_outline_rounded),
                                label: const Text('移除供应商'),
                                style: TextButton.styleFrom(
                                  foregroundColor: theme.colorScheme.error,
                                ),
                                onPressed: _remove,
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
