// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/chat_controller.dart';
import '../domain/chat_models.dart';
import '../domain/reply_content.dart';
import 'conversation_sidebar.dart';
import 'motion_swap.dart';
import 'reply_body.dart';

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
    final preferences = chat.settings.preferences;
    if (conversation == null) {
      return MotionSwap(
        child: _Welcome(
          configured: chat.settings.isConfigured,
          showSuggestions: preferences.showSuggestions,
          onSettings: onSettings,
          onPrompt: onPrompt,
        ),
      );
    }

    final messages = conversation.messages;
    final partial = chat.partialReply;
    final tail = <Widget>[
      if (!chat.generatingHere && messages.lastOrNull?.role == MessageRole.user)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: chat.busy || !chat.settings.isConfigured
                ? null
                : onRetry,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('重试'),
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
    final media = MediaQuery.of(context);
    return MotionSwap(
      child: MediaQuery(
        key: ValueKey(conversation.id),
        data: media.copyWith(
          textScaler: _MessageScaler(media.textScaler, preferences.textScale),
        ),
        child: ListView.builder(
          primary: false,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          itemCount: count + 1,
          itemBuilder: (context, index) {
            if (index == count) {
              return MotionSwap(
                child: Column(
                  key: ValueKey(chat.generatingHere),
                  children: tail,
                ),
              );
            }
            final streaming = index == messages.length;
            return MotionSwap(
              child: _MessageCard(
                showBubble: preferences.showBubbles,
                message: streaming
                    ? ChatMessage(MessageRole.assistant, partial)
                    : messages[index],
                streaming: streaming,
                nextMessage: messages.elementAtOrNull(index + 1),
                onRetry:
                    index == messages.length - 1 &&
                        !chat.busy &&
                        chat.settings.isConfigured
                    ? onRetry
                    : null,
                onSubmit:
                    index == messages.length - 1 &&
                        !chat.busy &&
                        chat.settings.isConfigured
                    ? (block, choices) =>
                          chat.submitChoices(messages[index], block, choices)
                    : null,
              ),
            );
          },
        ),
      ),
    );
  }
}

// Apply the local preference before Android's nonlinear accessibility scaling.
class _MessageScaler extends TextScaler {
  const _MessageScaler(this.system, this.factor);

  final TextScaler system;
  final double factor;

  @override
  double scale(double fontSize) => system.scale(fontSize * factor);

  @override
  double get textScaleFactor => scale(16) / 16;

  @override
  bool operator ==(Object other) =>
      other is _MessageScaler &&
      other.system == system &&
      other.factor == factor;

  @override
  int get hashCode => Object.hash(system, factor);
}

class _Welcome extends StatelessWidget {
  const _Welcome({
    required this.configured,
    required this.showSuggestions,
    required this.onSettings,
    required this.onPrompt,
  });

  final bool configured;
  final bool showSuggestions;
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
                  if (!configured || showSuggestions)
                    const SizedBox(height: 24),
                  if (configured && showSuggestions)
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
                  else if (!configured)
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
  const _MessageCard({
    required this.showBubble,
    required this.message,
    required this.streaming,
    required this.nextMessage,
    required this.onRetry,
    required this.onSubmit,
  });

  final ChatMessage message;
  final bool showBubble;
  final ChatMessage? nextMessage;
  final bool streaming;
  final VoidCallback? onRetry;
  final void Function(int block, List<Set<int>> choices)? onSubmit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final user = message.role == MessageRole.user;
    return Semantics(
      container: true,
      label: user ? '你' : 'AI 助手',
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: user
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            if (user)
              LayoutBuilder(
                builder: (context, constraints) => Container(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * .88,
                  ),
                  padding: showBubble
                      ? const EdgeInsets.symmetric(horizontal: 16, vertical: 10)
                      : EdgeInsets.zero,
                  decoration: showBubble
                      ? BoxDecoration(
                          color: scheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(20),
                        )
                      : null,
                  child: SelectableText(
                    message.text,
                    style: TextStyle(
                      fontSize: 16,
                      height: 1.55,
                      color: showBubble
                          ? scheme.onSecondaryContainer
                          : scheme.onSurface,
                    ),
                  ),
                ),
              )
            else
              ReplyBody(
                message: message,
                streaming: streaming,
                nextMessage: nextMessage,
                onSubmit: onSubmit,
                onCopyLink: (href) => _copy(context, href, '已复制链接'),
              ),
            if (!streaming)
              IconTheme(
                data: IconThemeData(size: 18, color: scheme.onSurfaceVariant),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (message.interrupted)
                      Text(
                        '回复未完成',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    IconButton(
                      tooltip: '复制消息',
                      onPressed: () => _copy(
                        context,
                        user ? message.text : readableReply(message.text),
                        '已复制消息',
                      ),
                      icon: const Icon(Icons.content_copy_rounded),
                    ),
                    if (!user && onRetry != null)
                      IconButton(
                        tooltip: '重新生成',
                        onPressed: onRetry,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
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
