// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../application/chat_controller.dart';
import '../domain/chat_models.dart';

typedef BackupPicker = Future<ImportedBackup?> Function({
  required bool includeProfiles,
});

Future<void> showImportHistoryDialog(
  BuildContext context,
  ChatController chat,
  BackupPicker pickBackup,
) => showDialog<void>(
  useRootNavigator: false,
  context: context,
  barrierDismissible: false,
  builder: (_) => ImportHistoryDialog(chat: chat, pickBackup: pickBackup),
);

class ImportHistoryDialog extends StatefulWidget {
  const ImportHistoryDialog({
    super.key,
    required this.chat,
    required this.pickBackup,
    this.onContinue,
  });
  final ChatController chat;
  final BackupPicker pickBackup;
  final VoidCallback? onContinue;

  @override
  State<ImportHistoryDialog> createState() => _ImportHistoryDialogState();
}

class _ImportHistoryDialogState extends State<ImportHistoryDialog> {
  bool _busy = false;
  bool _includeProfiles = true;
  String? _error;
  String? _result;

  Future<void> _import() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final backup = await widget.pickBackup(includeProfiles: _includeProfiles);
      if (!mounted || backup == null) return;
      final history = backup.conversations;
      final profiles = _includeProfiles
          ? backup.profiles
          : const <ApiProfile>[];
      if (history.isEmpty && profiles.isEmpty) {
        _error = _includeProfiles ? '未找到可导入的对话或兼容的 API 配置。' : '未找到可导入的对话。';
        return;
      }
      final outcomes = <String>[];
      final errors = <String>[];
      if (history.isNotEmpty) {
        try {
          final result = await widget.chat.importHistory(history);
          final skipped = history.length - result.added - result.updated;
          outcomes.add('对话新增 ${result.added} 个，跳过重复 $skipped 个。');
          if (result.updated > 0) {
            outcomes.add('已为 ${result.updated} 个已有对话补充版本或附件。');
          }
          var extraVersions = 0;
          var files = 0;
          var missing = 0;
          for (final node in history.expand((item) => item.messages)) {
            extraVersions += node.versions.length - 1;
            for (final file in node.versions.expand((v) => v.attachments)) {
              if (file.bytes == null) {
                missing++;
              } else {
                files++;
              }
            }
          }
          if (extraVersions + files + missing > 0) {
            outcomes.add('备份中有 $extraVersions 个备选版本、$files 处可用附件。');
            if (missing > 0) outcomes.add('$missing 处附件缺失或不受支持，仅保留占位。');
          }
        } catch (_) {
          errors.add('对话未保存，请检查本机空间。');
        }
      } else {
        outcomes.add('备份中没有可导入的对话。');
      }
      if (profiles.isNotEmpty) {
        try {
          final (:added, :updated) = await widget.chat.importModels(profiles);
          final skipped = profiles.length - added - updated;
          outcomes.add('API 配置新增 $added 个，跳过重复 $skipped 个。可在聊天页顶部切换模型。');
          if (updated > 0) outcomes.add('已补充 $updated 个旧模型的能力信息。');
        } catch (_) {
          errors.add('API 配置未保存，请检查系统安全存储。');
        }
      } else {
        outcomes.add(_includeProfiles ? '未找到兼容的 API 配置。' : '已按选择跳过 API 配置。');
      }
      _result = outcomes.join('\n');
      if (errors.isNotEmpty) _error = errors.join('\n');
    } catch (_) {
      _error = '无法读取备份，请检查 RikkaHub ZIP 文件的格式和大小。';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final welcome = widget.onContinue != null;
    final finished = _result != null;
    final title = finished
        ? (_error == null ? '导入完成' : '部分内容未导入')
        : (welcome ? '欢迎使用轻叙' : '导入对话历史');
    void leave() => welcome ? widget.onContinue!() : Navigator.pop(context);
    return PopScope(
      canPop: !_busy && !welcome,
      child: AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        icon: Icon(
          finished
              ? (_error == null
                    ? Icons.check_circle_outline
                    : Icons.info_outline)
              : Icons.file_download_outlined,
        ),
        title: Text(title),
        content: SizedBox(
          width: 410,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_result case final result?)
                Text(result)
              else ...[
                if (welcome) ...[
                  Text(
                    '要导入 RikkaHub 备份吗？',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                ],
                const Text(
                  '请选择可信的 RikkaHub ZIP 备份。对话、消息版本和可用附件将保存在本机。再次导入可为旧版记录补回版本和附件，保留本地改名与续聊。',
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  value: _includeProfiles,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _includeProfiles = v ?? false),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('同时导入兼容的 API 配置和密钥'),
                  subtitle: const Text(
                    '密钥存入系统安全存储。已有配置不会被覆盖，首次配置优先选用备份中已启用的当前模型。',
                  ),
                ),
                if (_busy) ...[
                  const SizedBox(height: 20),
                  const LinearProgressIndicator(semanticsLabel: '正在导入'),
                ],
              ],
              if (_error case final error?) ...[
                const SizedBox(height: 12),
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (finished)
            FilledButton(onPressed: leave, child: Text(welcome ? '下一步' : '完成'))
          else ...[
            TextButton(
              onPressed: _busy ? null : leave,
              child: Text(welcome ? '跳过' : '取消'),
            ),
            FilledButton(
              onPressed: _busy ? null : _import,
              child: Text(_busy ? '正在导入…' : '选择 ZIP 文件'),
            ),
          ],
        ],
      ),
    );
  }
}
