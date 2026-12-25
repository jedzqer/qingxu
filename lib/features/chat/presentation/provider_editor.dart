part of 'api_settings_page.dart';

class _ProviderEditor extends StatefulWidget {
  const _ProviderEditor({
    required this.chat,
    required this.catalog,
    this.provider,
  });
  final ChatController chat;
  final ModelCatalog catalog;
  final ModelProvider? provider;

  @override
  State<_ProviderEditor> createState() => _ProviderEditorState();
}

class _ProviderEditorState extends State<_ProviderEditor> {
  final _form = GlobalKey<FormState>();
  late final _original = widget.provider;
  late final _name = TextEditingController(text: _original?.name);
  late final _url = TextEditingController(
    text: _original?.baseUrl ?? _format.defaultUrl,
  );
  late final _model = TextEditingController(
    text: _original?.models.keys.join('\n'),
  );
  late final _capabilities = <String, ModelCapabilities>{...?_original?.models};
  late String? _editingModel = _original == widget.catalog.current
      ? widget.catalog.settings.model
      : null;
  late final _key = TextEditingController(text: _original?.apiKey);
  late ApiFormat _format = _original?.format ?? ApiFormat.chatCompletions;
  late bool _tools = _original?.toolsEnabled ?? false;
  late bool _enabled = _original?.enabled ?? true;
  bool _hideKey = true;
  bool _saving = false;
  String? _error;

  void _changeFormat(ApiFormat? format) {
    if (format == null || format == _format) return;
    setState(() {
      _format = format;
      _hideKey = true;
      _url.text = format.defaultUrl;
      _model.clear();
      _capabilities.clear();
      _key.clear();
      _error = null;
    });
  }

  Future<void> _remove() async {
    final approved = await showDialog<bool>(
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

  List<String> get _models => _model.text
      .split('\n')
      .map((m) => m.trim())
      .where((m) => m.isNotEmpty)
      .toSet()
      .toList();

  Future<void> _save() async {
    if (_saving) return;
    final invalid = _form.currentState!.validateGranularly();
    if (invalid.isNotEmpty) {
      await Scrollable.ensureVisible(invalid.first.context, alignment: .35);
      return;
    }
    final url = _url.text.trim();
    final provider = ModelProvider(
      name: _name.text.trim().isEmpty ? Uri.parse(url).host : _name.text.trim(),
      format: _format,
      baseUrl: url,
      models: {
        for (final model in _models)
          model: _capabilities[model] ?? const ModelCapabilities(),
      },
      apiKey: _key.text.trim(),
      enabled: _enabled,
      toolsEnabled: _format == ApiFormat.chatCompletions && _tools,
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
    if (key.isEmpty) return null;
    if (RegExp(r'[^!-~]').hasMatch(key)) return '密钥不能包含空格或特殊控制字符。';
    final destination = Uri.tryParse(_url.text.trim());
    if (destination == null) return null;
    final known = widget.catalog.providers.where(
      (provider) => provider.apiKey == key,
    );
    bool sameService(ModelProvider provider) {
      final original = Uri.parse(provider.baseUrl);
      return destination.scheme == original.scheme &&
          destination.authority == original.authority;
    }

    if (_original?.apiKey == key
        ? !sameService(_original!)
        : known.isNotEmpty && !known.any(sameService)) {
      return 'API 服务地址已更换，请填写该服务的密钥，或清空密钥。';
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

  Widget _capabilityEditor(
    BuildContext context,
    TextEditingValue _,
    Widget? child,
  ) {
    final models = _models;
    if (models.isEmpty) return const SizedBox.shrink();
    final model = models.contains(_editingModel)
        ? _editingModel!
        : models.first;
    final capabilities = _capabilities[model] ?? const ModelCapabilities();
    void setCapabilities(ModelCapabilities value) => setState(() {
      _editingModel = model;
      _capabilities[model] = value;
    });
    final theme = Theme.of(context);
    return Card.filled(
      margin: const EdgeInsets.only(top: 16),
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('模型能力', style: theme.textTheme.titleMedium),
            if (models.length > 1)
              DropdownButton<String>(
                isExpanded: true,
                value: model,
                items: [
                  for (final id in models)
                    DropdownMenuItem(
                      value: id,
                      child: Text(id, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (id) => setState(() => _editingModel = id),
              ),
            const SizedBox(height: 6),
            Text(
              '按服务商说明为每个模型单独选择。服务不支持的参数可能导致请求失败。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                FilterChip(
                  label: const Text('视觉'),
                  selected: capabilities.vision,
                  onSelected: _saving
                      ? null
                      : (v) =>
                            setCapabilities(capabilities.copyWith(vision: v)),
                ),
                FilterChip(
                  label: const Text('思考'),
                  selected: capabilities.reasoning,
                  onSelected: _saving
                      ? null
                      : (v) => setCapabilities(
                          capabilities.copyWith(
                            reasoning: v,
                            thinkingEnabled: v && capabilities.thinkingEnabled,
                          ),
                        ),
                ),
                FilterChip(
                  label: const Text('工具调用'),
                  selected: capabilities.tools,
                  onSelected: _saving
                      ? null
                      : (v) => setCapabilities(capabilities.copyWith(tools: v)),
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
            if (capabilities.tools && _format != ApiFormat.chatCompletions)
              const Text('当前仅 Chat Completions 协议可调用工具。'),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(_original == null ? '添加供应商' : '编辑供应商')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
              // Keep every validator mounted, even with a small keyboard viewport.
              children: [
                Form(
                  key: _form,
                  canPop: !_saving,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '聊天时，对话内容会发送给所选模型的服务。',
                        style: theme.textTheme.bodyMedium,
                      ),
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
                                    _model.text = 'mock';
                                    _capabilities.clear();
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
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(256),
                        ],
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
                              child: Text(
                                format.label,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: _saving ? null : _changeFormat,
                      ),
                      const SizedBox(height: 20),
                      TextFormField(
                        controller: _url,
                        enabled: !_saving,
                        keyboardType: TextInputType.url,
                        textInputAction: TextInputAction.next,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(2048),
                        ],
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: 'API 地址',
                          hintText: _format.defaultUrl,
                          helperText: _format.addressHint,
                          helperMaxLines: 2,
                        ),
                        validator: (value) =>
                            ApiSettings.isValidBaseUrl((value ?? '').trim())
                            ? null
                            : '请输入有效的 HTTP 或 HTTPS 地址。',
                      ),
                      const SizedBox(height: 20),
                      TextFormField(
                        controller: _model,
                        enabled: !_saving,
                        keyboardType: TextInputType.multiline,
                        textInputAction: TextInputAction.newline,
                        minLines: 2,
                        maxLines: 6,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: '模型名称',
                          alignLabelWithHint: true,
                          helperText: '填写服务商给出的模型 ID，每行一个。',
                          helperMaxLines: 2,
                        ),
                        validator: (_) {
                          final models = _models;
                          if (models.isEmpty) return '请输入模型名称。';
                          if (models.any((model) => model.length > 512)) {
                            return '模型 ID 最长为 512 个字符。';
                          }
                          return null;
                        },
                      ),
                      ValueListenableBuilder(
                        valueListenable: _model,
                        builder: _capabilityEditor,
                      ),
                      const SizedBox(height: 20),
                      TextFormField(
                        controller: _key,
                        enabled: !_saving,
                        obscureText: _hideKey,
                        autocorrect: false,
                        enableSuggestions: false,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(4096),
                        ],
                        decoration: InputDecoration(
                          labelText: 'API Key（可选）',
                          helperText: '保存在系统安全存储；本地服务若无需认证可留空。',
                          helperMaxLines: 2,
                          errorMaxLines: 3,
                          suffixIcon: IconButton(
                            tooltip: _hideKey ? '显示密钥' : '隐藏密钥',
                            onPressed: () =>
                                setState(() => _hideKey = !_hideKey),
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
                        '远程服务请使用 HTTPS；普通 HTTP 仅适合受信任的本地服务。',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 12),
                      SwitchListTile(
                        title: const Text('启用供应商'),
                        subtitle: const Text('在聊天页显示此供应商的模型'),
                        value: _enabled,
                        onChanged: _saving
                            ? null
                            : (value) => setState(() => _enabled = value),
                      ),
                      if (_format == ApiFormat.chatCompletions) ...[
                        Card(
                          elevation: 0,
                          margin: EdgeInsets.zero,
                          child: SwitchListTile(
                            title: const Text('启用工具调用'),
                            subtitle: const Text(
                              '允许此供应商中标记为支持工具调用的模型查询本机日期和时间。',
                            ),
                            secondary: const Icon(Icons.extension_outlined),
                            value: _tools,
                            onChanged: _saving
                                ? null
                                : (value) => setState(() => _tools = value),
                          ),
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 16),
                        Text(
                          _error!,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ],
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        onPressed: _saving ? null : _save,
                        icon: const Icon(Icons.check_rounded),
                        label: Text(_saving ? '正在保存…' : '保存设置'),
                      ),
                      if (_original != null)
                        TextButton.icon(
                          icon: const Icon(Icons.delete_outline_rounded),
                          label: const Text('移除供应商'),
                          style: TextButton.styleFrom(
                            foregroundColor: theme.colorScheme.error,
                          ),
                          onPressed: _saving ? null : _remove,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
