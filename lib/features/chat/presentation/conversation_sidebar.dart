// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../application/chat_controller.dart';

class ConversationSidebar extends StatelessWidget {
  const ConversationSidebar({
    super.key,
    required this.chat,
    required this.onSelect,
    required this.onSettings,
    required this.dismissOnSelect,
  });

  final ChatController chat;
  final ValueChanged<String?> onSelect;
  final VoidCallback onSettings;
  final bool dismissOnSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    void dismiss() {
      if (dismissOnSelect) Navigator.of(context).pop();
    }

    return Material(
      color: scheme.surfaceContainerLow,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 20, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 26),
                child: Row(
                  children: [
                    const QingxuMark(),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '轻叙',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            '打开就聊。',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              FilledButton.tonalIcon(
                onPressed: () {
                  onSelect(null);
                  dismiss();
                },
                icon: const Icon(Icons.add_rounded),
                label: const Text('新对话'),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 26, 10, 8),
                child: Text(
                  '本地对话',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              Expanded(
                child: chat.conversations.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          '还没有对话',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: EdgeInsets.zero,
                        itemCount: chat.conversations.length,
                        itemBuilder: (context, index) {
                          final item = chat.conversations[index];
                          return ListTile(
                            dense: true,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            leading: const Icon(
                              Icons.chat_bubble_outline_rounded,
                              size: 17,
                            ),
                            title: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            selected: item.id == chat.selectedId,
                            selectedTileColor: scheme.secondaryContainer,
                            onTap: () {
                              onSelect(item.id);
                              dismiss();
                            },
                          );
                        },
                      ),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.tune_rounded),
                title: const Text('模型设置'),
                enabled: !chat.busy,
                onTap: () {
                  dismiss();
                  onSettings();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class QingxuMark extends StatelessWidget {
  const QingxuMark({super.key, this.size = 42});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(size * .31),
      ),
      child: Icon(
        Icons.forum_outlined,
        size: size * .51,
        color: scheme.onPrimaryContainer,
      ),
    );
  }
}
