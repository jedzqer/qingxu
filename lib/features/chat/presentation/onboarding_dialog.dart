// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../application/chat_controller.dart';
import 'api_settings_page.dart';
import 'import_history_dialog.dart';
import 'search_settings.dart';

class OnboardingDialog extends StatefulWidget {
  const OnboardingDialog({super.key, required this.chat, this.pickBackup});
  final ChatController chat;
  final BackupPicker? pickBackup;

  @override
  State<OnboardingDialog> createState() => _OnboardingDialogState();
}

class _OnboardingDialogState extends State<OnboardingDialog> {
  bool _saving = false;

  Future<void> _finish() async {
    if (_saving) return;
    setState(() => _saving = true);
    final saved =
        widget.chat.settings.onboardingCompleted ||
        await widget.chat.completeOnboarding();
    if (!mounted) return;
    if (!saved) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('未能保存引导状态，下次打开时可能再次显示。')));
    }
    Navigator.pop(context);
  }

  Future<void> _model() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ApiSettingsPage(chat: widget.chat),
      ),
    );
    if (mounted) setState(() {});
  }

  bool _importFinished = false;

  @override
  Widget build(BuildContext context) {
    if (!_importFinished && widget.pickBackup != null) {
      return ImportHistoryDialog(
        chat: widget.chat,
        pickBackup: widget.pickBackup!,
        onContinue: () => setState(() => _importFinished = true),
      );
    }
    final settings = widget.chat.settings;
    final configured = settings.isConfigured;
    final decisionConfigured = settings.hasDecisionModels;
    return PopScope(
      canPop: false,
      child: AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        icon: const Icon(Icons.tune_rounded),
        title: Text(configured ? '检查 API 配置' : '配置 API'),
        content: SizedBox(
          width: 410,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (configured) ...[
                Text(
                  settings.model,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(settings.format.label),
                Text(settings.baseUrl),
                const SizedBox(height: 12),
                const Text('发送消息前，请确认模型和服务地址正确。对话内容将发送给这个服务。'),
              ] else if (settings.hasVoiceModels)
                const Text('语音模型已配置。进入轻叙后，可从侧边栏打开语音对话。')
              else if (settings.hasDrawingModels)
                const Text('画图模型已配置。进入轻叙后，可从侧边栏打开画图页。')
              else if (decisionConfigured)
                const Text('决策模型已配置。进入轻叙后，可从侧边栏打开决策页。')
              else
                const Text('在模型设置中添加供应商，填写 API 地址、模型名称和密钥，或使用离线测试。'),
              if (settings.hasChatModels) ...[
                const SizedBox(height: 12),
                const Text('在模型设置中启用供应商后，可在聊天页顶部切换模型。'),
              ],
              const SizedBox(height: 16),
              SearchSettingsCard(chat: widget.chat, onboarding: true),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : _finish,
            child: Text(
              configured ||
                      decisionConfigured ||
                      settings.hasVoiceModels ||
                      settings.hasDrawingModels
                  ? '进入轻叙'
                  : '稍后设置',
            ),
          ),
          FilledButton(
            onPressed: _saving ? null : _model,
            child: const Text('模型设置'),
          ),
        ],
      ),
    );
  }
}
