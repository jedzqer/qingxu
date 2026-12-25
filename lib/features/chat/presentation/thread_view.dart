// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../application/chat_controller.dart';
import '../domain/chat_models.dart';
import 'conversation_sidebar.dart';
import 'motion_swap.dart';
import 'streaming_text.dart';

class ThreadView extends StatelessWidget {
  const ThreadView({
    super.key,
    required this.chat,
    required this.onSettings,
    required this.onPrompt,
    required this.onRetry,
  });

  final ChatController chat;
  final VoidCallback onSettings;
  final ValueChanged<String> onPrompt;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final conversation = chat.selected;
    if (conversation == null) {
      return MotionSwap(
        child: _Welcome(
          configured: chat.settings.isConfigured,
          onSettings: onSettings,
          onPrompt: onPrompt,
        ),
      );
    }

    final messages = conversation.messages;
    final partial = chat.partialReply;
    final tail = <Widget>[
      if (!chat.generatingHere && messages.isNotEmpty)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: chat.busy || !chat.settings.isConfigured
                ? null
                : onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(
              messages.last.role == MessageRole.assistant ? '重新生成' : '重试',
            ),
          ),
        ),
      if (chat.responseError case final error?)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      if (chat.generatingHere)
        _Activity(
          label: chat.stopping
              ? '正在停止…'
              : chat.usingTool
              ? '正在调用工具…'
              : '正在生成…',
        ),
    ];
    final count = messages.length + (partial.isEmpty ? 0 : 1);
    return MotionSwap(
      child: ListView.builder(
        key: ValueKey(conversation.id),
        primary: false,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        itemCount: count + 1,
        itemBuilder: (context, index) {
          if (index == count) {
            return MotionSwap(
              child: Column(key: ValueKey(chat.generatingHere), children: tail),
            );
          }
          final streaming = index == messages.length;
          return MotionSwap(
            child: _MessageCard(
              message: streaming
                  ? ChatMessage(MessageRole.assistant, partial)
                  : messages[index],
              streaming: streaming,
            ),
          );
        },
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({
    required this.configured,
    required this.onSettings,
    required this.onPrompt,
  });

  final bool configured;
  final VoidCallback onSettings;
  final ValueChanged<String> onPrompt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const QingxuMark(size: 64),
                  const SizedBox(height: 22),
                  Text(
                    '打开就聊。',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    configured ? '写下一点想法，或从一个问题开始。' : '连接你喜欢的模型，开始第一段对话。',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (configured)
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        ActionChip(
                          label: const Text('帮我梳理思路'),
                          onPressed: () => onPrompt('帮我梳理一下这个想法：'),
                        ),
                        ActionChip(
                          label: const Text('帮我润色文字'),
                          onPressed: () => onPrompt('帮我润色这段文字：'),
                        ),
                      ],
                    )
                  else
                    FilledButton.icon(
                      onPressed: onSettings,
                      icon: const Icon(Icons.tune_rounded),
                      label: const Text('配置模型'),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Activity extends StatelessWidget {
  const _Activity({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          const SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({required this.message, this.streaming = false});

  final ChatMessage message;
  final bool streaming;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final user = message.role == MessageRole.user;
    final style = theme.textTheme.bodyMedium?.copyWith(height: 1.55);

    return LayoutBuilder(
      builder: (context, constraints) {
        return Align(
          alignment: user ? Alignment.centerRight : Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: user
                  ? constraints.maxWidth * .88
                  : constraints.maxWidth,
            ),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Column(
                crossAxisAlignment: user
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                children: [
                  Text(
                    user ? '你' : 'AI 助手',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 5),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: user
                          ? scheme.secondaryContainer
                          : scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 12,
                      ),
                      child: user
                          ? SelectableText(
                              message.text,
                              style: style?.copyWith(
                                color: scheme.onSecondaryContainer,
                              ),
                            )
                          : StreamingText(
                              message.text,
                              key: ValueKey(message.interrupted),
                              style: style,
                              finished: streaming
                                  ? null
                                  : MarkdownBody(
                                      data: message.text,
                                      selectable: true,
                                      forceStrutHeight: false,
                                      styleSheet: MarkdownStyleSheet.fromTheme(
                                        theme,
                                      ).copyWith(p: style),
                                      // Rendering a reply must not trigger outbound requests or read local files.
                                      imageBuilder: (uri, title, alt) => Text(
                                        alt?.isNotEmpty == true
                                            ? '[图片：$alt]'
                                            : '[图片]',
                                      ),
                                      onTapLink: (_, href, _) {
                                        final uri = Uri.tryParse(href ?? '');
                                        if (uri != null &&
                                            (uri.scheme == 'https' ||
                                                uri.scheme == 'http') &&
                                            uri.host.isNotEmpty) {
                                          _copy(context, href!, '已复制链接');
                                        }
                                      },
                                    ),
                            ),
                    ),
                  ),
                  if (!streaming)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (message.interrupted)
                          Text(
                            '回复未完成',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        IconButton(
                          tooltip: '复制消息',
                          iconSize: 15,
                          onPressed: () =>
                              _copy(context, message.text, '已复制消息'),
                          icon: const Icon(Icons.content_copy_rounded),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _copy(BuildContext context, String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(label), duration: const Duration(seconds: 2)),
      );
  }
}
