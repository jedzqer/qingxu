// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/chat_controller.dart';
import '../domain/chat_models.dart';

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
  late bool _tools = _original.toolsEnabled;
  bool _hideKey = true;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final saved = await widget.chat.saveSettings(
      ApiSettings(
        baseUrl: _url.text.trim(),
        model: _model.text.trim(),
        apiKey: _key.text.trim(),
        toolsEnabled: _tools,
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
    final original = Uri.tryParse(_original.baseUrl);
    if (destination != null && original != null && key == _original.apiKey) {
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
            child: Form(
              key: _form,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
                children: [
                  Text('连接你的 AI', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 8),
                  Text(
                    '使用 OpenAI 兼容的 Chat Completions 接口。聊天时，对话内容会发给你配置的服务。',
                    style: theme.textTheme.bodyMedium,
                  ),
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
                            },
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _url,
                    enabled: !_saving,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.next,
                    inputFormatters: [LengthLimitingTextInputFormatter(600)],
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'API 地址',
                      hintText: 'https://api.openai.com/v1',
                      helperText: '可填写基础地址，或完整的 /chat/completions 地址。',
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
                    inputFormatters: [LengthLimitingTextInputFormatter(200)],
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
                    inputFormatters: [LengthLimitingTextInputFormatter(1800)],
                    decoration: InputDecoration(
                      labelText: 'API Key（可选）',
                      helperText: '保存在系统安全存储；本地服务若无需认证可留空。',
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
                    '远程服务请使用 HTTPS；普通 HTTP 仅适合受信任的本地服务。',
                    style: theme.textTheme.bodySmall,
                  ),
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
          ),
        ),
      ),
    );
  }
}
