// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/chat_controller.dart';
import '../domain/chat_models.dart';

extension ApiFormatDetails on ApiFormat {
  String get label => switch (this) {
    ApiFormat.chatCompletions => 'OpenAI Chat Completions',
    ApiFormat.responses => 'OpenAI Responses',
    ApiFormat.anthropic => 'Anthropic Messages',
    ApiFormat.gemini => 'Google Gemini',
  };

  String get defaultUrl => switch (this) {
    ApiFormat.chatCompletions ||
    ApiFormat.responses => 'https://api.openai.com/v1',
    ApiFormat.anthropic => 'https://api.anthropic.com/v1',
    ApiFormat.gemini => 'https://generativelanguage.googleapis.com/v1beta',
  };

  String get addressHint => switch (this) {
    ApiFormat.chatCompletions => '填写基础地址，或完整的 /chat/completions 地址。',
    ApiFormat.responses => '填写基础地址，或完整的 /responses 地址。',
    ApiFormat.anthropic => '填写基础地址，或完整的 /messages 地址。',
    ApiFormat.gemini => '填写包含 API 版本的基础地址，例如以 /v1beta 结尾。',
  };
}

class ApiSettingsPage extends StatefulWidget {
  const ApiSettingsPage({super.key, required this.chat});

  final ChatController chat;

  @override
  State<ApiSettingsPage> createState() => _ApiSettingsPageState();
}

class _ApiSettingsPageState extends State<ApiSettingsPage> {
  final _form = GlobalKey<FormState>();
  late final _original = widget.chat.settings;
  late final _url = TextEditingController(text: _original.baseUrl);
  late final _model = TextEditingController(text: _original.model);
  late final _key = TextEditingController(text: _original.apiKey);
  late ApiFormat _format = _original.format;
  late bool _tools = _original.toolsEnabled;
  bool _hideKey = true;
  bool _saving = false;
  String? _error;
  ApiProfile? _selected;

  Future<void> _profiles() async {
    final settings = widget.chat.settings;
    final decision = await showDialog<({ApiProfile profile, bool remove})>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('已导入配置'),
        insetPadding: const EdgeInsets.all(16),
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        content: SizedBox(
          width: 480,
          height: 360,
          child: ListView.builder(
            itemCount: settings.profiles.length,
            itemBuilder: (context, index) {
              final profile = settings.profiles[index];
              return ListTile(
                title: Text(profile.model),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(profile.name),
                    Text(profile.format.label),
                    Text(profile.baseUrl),
                    if (!profile.enabled) const Text('备份中未启用'),
                  ],
                ),
                onTap: () =>
                    Navigator.pop(context, (profile: profile, remove: false)),
                trailing: IconButton(
                  tooltip: '移除配置',
                  onPressed: () =>
                      Navigator.pop(context, (profile: profile, remove: true)),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (!mounted || decision == null) return;
    final profile = decision.profile;
    if (!decision.remove) {
      setState(() {
        _selected = profile;
        _format = profile.format;
        _hideKey = true;
        _url.text = profile.baseUrl;
        _model.text = profile.model;
        _key.text = profile.apiKey;
        _error = null;
      });
      return;
    }
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('移除已导入配置？'),
        scrollable: true,
        content: Text('从列表移除「${profile.model}」及其密钥。当前模型设置和对话不会改变。'),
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
    if (!mounted || approved != true) return;
    setState(() => _saving = true);
    final saved = await widget.chat.saveSettings(
      settings.copyWith(
        profiles: List.unmodifiable(
          settings.profiles.where((p) => p != profile),
        ),
      ),
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (saved && _selected == profile) {
        _selected = null;
        _format = settings.format;
        _hideKey = true;
        _url.text = settings.baseUrl;
        _model.text = settings.model;
        _key.text = settings.apiKey;
      }
    });
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(saved ? '已移除配置' : '移除失败，请重试。')));
  }

  void _changeFormat(ApiFormat? format) {
    if (format == null || format == _format) return;
    setState(() {
      _format = format;
      _selected = null;
      _hideKey = true;
      _url.text = format.defaultUrl;
      _model.clear();
      _key.clear();
      _error = null;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final invalid = _form.currentState!.validateGranularly();
    if (invalid.isNotEmpty) {
      await Scrollable.ensureVisible(invalid.first.context, alignment: .35);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final saved = await widget.chat.saveSettings(
      widget.chat.settings.copyWith(
        format: _format,
        baseUrl: _url.text.trim(),
        model: _model.text.trim(),
        apiKey: _key.text.trim(),
        toolsEnabled: _format == ApiFormat.chatCompletions && _tools,
      ),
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
    final source = _selected;
    final original = Uri.tryParse(
      key == source?.apiKey ? source!.baseUrl : _original.baseUrl,
    );
    if (destination != null &&
        original != null &&
        (key == _original.apiKey || key == source?.apiKey)) {
      if (destination.scheme != original.scheme ||
          destination.authority != original.authority) {
        return 'API 服务地址已更换，请填写该服务的密钥，或清空密钥。';
      }
    }
    return null;
  }

  @override
  void dispose() {
    _url.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('模型设置')),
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
                      Text('连接你的 AI', style: theme.textTheme.headlineSmall),
                      const SizedBox(height: 8),
                      Text(
                        '可使用官方或兼容的第三方服务。聊天时，对话内容会发给你配置的服务。',
                        style: theme.textTheme.bodyMedium,
                      ),
                      if (widget.chat.settings.profiles.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.dns_outlined),
                          label: const Text('已导入配置'),
                          onPressed: _saving ? null : _profiles,
                        ),
                      ],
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
                                  _key.clear();
                                  setState(() {
                                    _format = ApiFormat.chatCompletions;
                                    _selected = null;
                                    _hideKey = true;
                                  });
                                },
                        ),
                      ),
                      const SizedBox(height: 12),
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
                          LengthLimitingTextInputFormatter(600),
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
                        textInputAction: TextInputAction.next,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(200),
                        ],
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: '模型名称',
                          helperText: '填写服务商给出的模型 ID。',
                        ),
                        validator: (value) =>
                            (value ?? '').trim().isEmpty ? '请输入模型名称。' : null,
                      ),
                      const SizedBox(height: 20),
                      TextFormField(
                        controller: _key,
                        enabled: !_saving,
                        obscureText: _hideKey,
                        autocorrect: false,
                        enableSuggestions: false,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(1800),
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
                      if (_format == ApiFormat.chatCompletions) ...[
                        const SizedBox(height: 24),
                        Card(
                          elevation: 0,
                          margin: EdgeInsets.zero,
                          child: SwitchListTile(
                            title: const Text('启用工具调用'),
                            subtitle: const Text('当前提供本机日期和时间。需要模型支持函数调用。'),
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
