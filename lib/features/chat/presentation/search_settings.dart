// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/chat_controller.dart';
import 'motion_swap.dart';

Future<void> showSearchSettings(BuildContext context, ChatController chat) =>
    showDialog<void>(
      useRootNavigator: false,
      context: context,
      barrierDismissible: false,
      builder: (_) => _SearchDialog(chat: chat),
    );

class SearchSettingsCard extends StatelessWidget {
  const SearchSettingsCard({
    super.key,
    required this.chat,
    this.onboarding = false,
  });

  final ChatController chat;
  final bool onboarding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card.filled(
      margin: EdgeInsets.only(bottom: onboarding ? 0 : 12),
      color: onboarding
          ? scheme.secondaryContainer
          : scheme.surfaceContainerLow,
      shape: onboarding
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: scheme.primary.withValues(alpha: .18)),
            )
          : null,
      clipBehavior: Clip.antiAlias,
      child: ListenableBuilder(
        listenable: chat,
        builder: (context, _) {
          final settings = chat.settings;
          final configured = settings.hasSearchKey;
          final status = configured
              ? (settings.searchEnabled ? '已开启' : '已关闭')
              : (onboarding ? '可选' : '未配置');
          return ListTile(
            contentPadding: onboarding
                ? const EdgeInsets.symmetric(horizontal: 12)
                : null,
            horizontalTitleGap: onboarding ? 10 : null,
            leading: Icon(Icons.language_rounded, color: scheme.primary),
            title: Text(onboarding ? '配置联网搜索' : '搜索工具'),
            subtitle: Text('Tavily · $status'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: chat.busy ? null : () => showSearchSettings(context, chat),
          );
        },
      ),
    );
  }
}

class _SearchDialog extends StatefulWidget {
  const _SearchDialog({required this.chat});
  final ChatController chat;

  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<_SearchDialog> {
  late final _original = widget.chat.settings;
  late final _key = TextEditingController(text: _original.tavilyApiKey);
  late bool _enabled = !_original.hasSearchKey || _original.searchEnabled;
  late bool _autoLoadImages = _original.autoLoadSearchImages;
  bool _hidden = true;
  bool _saving = false;
  bool _copied = false;
  String? _error;

  bool get _removing => _original.hasSearchKey && _key.text.trim().isEmpty;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _copyLink() async {
    await Clipboard.setData(
      const ClipboardData(text: 'https://app.tavily.com/'),
    );
    if (mounted) setState(() => _copied = true);
  }

  Future<void> _save() async {
    if (_saving) return;
    final key = _key.text.trim();
    final validation = !_removing && key.isEmpty
        ? '请输入 Tavily API Key。'
        : widget.chat.settings.validateTavilyKey(key);
    if (validation != null) {
      setState(() => _error = validation);
      return;
    }
    setState(() => _saving = true);
    final saved = await widget.chat.saveSearchSettings(
      apiKey: key,
      enabled: !_removing && _enabled,
      autoLoadImages: !_removing && _autoLoadImages,
    );
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context);
    } else {
      setState(() {
        _saving = false;
        _error = '未能保存搜索设置，请重试。';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: const Text('Tavily 联网搜索'),
        content: SizedBox(
          width: 410,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('开启后，轻叙会将本轮提问的前 400 字发给 Tavily 搜索网页和图片，不含历史对话和附件。'),
              const SizedBox(height: 20),
              TextFormField(
                controller: _key,
                enabled: !_saving,
                obscureText: _hidden,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                onChanged: (_) => setState(() => _error = null),
                decoration: InputDecoration(
                  labelText: 'Tavily API Key',
                  helperText: '密钥保存在系统安全存储中。',
                  helperMaxLines: 3,
                  errorText: _error,
                  errorMaxLines: 4,
                  suffixIcon: IconButton(
                    tooltip: _hidden ? '显示密钥' : '隐藏密钥',
                    onPressed: () => setState(() => _hidden = !_hidden),
                    icon: Icon(
                      _hidden
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
              ),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: _copyLink,
                    icon: Icon(
                      _copied
                          ? Icons.check_rounded
                          : Icons.content_copy_rounded,
                      size: 16,
                    ),
                    label: Text(_copied ? '已复制申请链接' : '复制密钥申请链接'),
                  ),
                  if (_original.hasSearchKey && !_removing)
                    TextButton(
                      onPressed: _saving
                          ? null
                          : () => setState(() {
                              _key.clear();
                              _error = null;
                            }),
                      child: Text(
                        '清除密钥',
                        style: TextStyle(color: scheme.error),
                      ),
                    ),
                ],
              ),
              const Divider(),
              MotionSwap(
                child: _removing
                    ? Text(
                        '保存后将清除密钥并关闭联网搜索。',
                        style: theme.textTheme.bodyMedium!.copyWith(
                          color: scheme.error,
                        ),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('启用联网搜索'),
                            subtitle: Text(
                              _original.isOffline ? '离线模型不会联网搜索' : '可在聊天页随时切换',
                            ),
                            value: _enabled,
                            onChanged: _saving
                                ? null
                                : (value) => setState(() => _enabled = value),
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('自动加载新回复配图'),
                            subtitle: const Text('会直接访问图片网站。\n历史配图仍需点按加载'),
                            value: _autoLoadImages,
                            onChanged: _saving || !_enabled
                                ? null
                                : (value) =>
                                      setState(() => _autoLoadImages = value),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }
}
