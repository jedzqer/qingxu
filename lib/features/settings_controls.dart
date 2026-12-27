// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The save handler closes its route only after validation and persistence.
class UnsavedChangesScope extends StatelessWidget {
  const UnsavedChangesScope({
    super.key,
    required this.dirty,
    required this.onSave,
    required this.child,
    this.saving = false,
    this.autofocus = true,
    this.title = '保存更改？',
    this.message = '更改尚未保存，放弃后将保留原来的设置。',
    this.confirmLabel = '保存并返回',
  });

  final bool dirty;
  final bool saving;

  /// Set to false when a text field inside the dialog takes initial focus.
  final bool autofocus;

  final VoidCallback onSave;
  final Widget child;
  final String title;
  final String message;
  final String confirmLabel;

  Future<void> _confirm(BuildContext context) async {
    if (ModalRoute.isCurrentOf(context) != true) return;
    final save = await showDialog<bool>(
      useRootNavigator: false,
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('继续编辑'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('放弃更改'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    if (!context.mounted ||
        save == null ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    if (save) {
      onSave();
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: !dirty && !saving,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && dirty && !saving) _confirm(context);
    },
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.maybePop(context),
      },
      child: Focus(autofocus: autofocus, skipTraversal: true, child: child),
    ),
  );
}

class SettingsSaveBar extends StatelessWidget {
  const SettingsSaveBar({
    super.key,
    required this.onSave,
    this.saving = false,
    this.error,
  });
  final VoidCallback? onSave;
  final bool saving;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (error != null)
                  Text(error!, style: TextStyle(color: colors.error)),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    disabledBackgroundColor: colors.surfaceContainerHighest,
                    disabledForegroundColor: colors.onSurfaceVariant,
                  ),
                  onPressed: saving ? null : onSave,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.save_outlined),
                      const SizedBox(width: 8),
                      Text(saving ? '正在保存…' : '保存设置'),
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
