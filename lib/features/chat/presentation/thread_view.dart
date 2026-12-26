// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../application/chat_controller.dart';
import '../domain/chat_models.dart';
import '../domain/reply_content.dart';
import 'attachments.dart';
import 'chat_clipboard.dart';
import 'conversation_sidebar.dart';
import 'motion_swap.dart';
import 'reply_body.dart';
import 'reply_browser.dart';

class ThreadView extends StatelessWidget {
  const ThreadView({
    super.key,
    required this.chat,
    required this.onSettings,
    required this.onRetry,
    required this.onBranch,
    required this.onVersion,
  });

  final ChatController chat;
  final VoidCallback onSettings;
  final VoidCallback onRetry;
  final void Function(String id, int index) onBranch;
  final void Function(String id, int index, int version) onVersion;

  @override
  Widget build(BuildContext context) {
    final conversation = chat.selected;
    final preferences = chat.settings.preferences;
    if (conversation == null) {
      return MotionSwap(
        child: _Welcome(
          configured: chat.settings.isConfigured,
          hasModels: chat.settings.profiles.any((p) => p.enabled),
          onSettings: onSettings,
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
              : chat.searching
              ? '正在联网搜索…'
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
        child: _ReplyStartScroll(
          messageCount: messages.length,
          generating: chat.generatingHere && !chat.stopping,
          count: count,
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
                key: ValueKey(streaming ? 0 : messages[index].selectedIndex),
                onBranch: chat.busy
                    ? null
                    : () => onBranch(conversation.id, index),
                onVersion: chat.busy
                    ? null
                    : (version) => onVersion(conversation.id, index, version),
                showBubble: preferences.showBubbles,
                useInAppBrowser: preferences.useInAppBrowser,
                renderHtml: preferences.renderHtml,
                autoLoadImages: chat.autoLoadImagesFor(
                  streaming ? chat.searchResults : messages[index].search,
                ),
                message: streaming
                    ? ChatMessage(
                        MessageRole.assistant,
                        partial,
                        search: chat.searchResults,
                      )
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

// The surrounding conversation key gives each thread its own scroll state.
class _ReplyStartScroll extends StatefulWidget {
  const _ReplyStartScroll({
    required this.messageCount,
    required this.generating,
    required this.count,
    required this.itemBuilder,
  });

  final int messageCount;
  final bool generating;
  final int count;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<_ReplyStartScroll> createState() => _ReplyStartScrollState();
}

class _ReplyStartScrollState extends State<_ReplyStartScroll> {
  final _controller = ScrollController();
  GlobalKey? _prompt;
  int? _promptIndex;
  double? _promptHeight;

  @override
  void initState() {
    super.initState();
    if (widget.generating && widget.messageCount == 1) _prepare();
  }

  @override
  void didUpdateWidget(_ReplyStartScroll oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A retry reuses the existing prompt. Leave its reading position alone.
    if (widget.generating &&
        !oldWidget.generating &&
        widget.messageCount > oldWidget.messageCount) {
      _prepare();
    }
  }

  void _prepare() {
    final prompt = _prompt = GlobalKey();
    _promptHeight = null;
    _promptIndex = widget.messageCount - 1;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = prompt.currentContext?.findRenderObject() as RenderBox?;
      if (!mounted || box == null || !box.hasSize) return;
      final position = _controller.position;
      final top = RenderAbstractViewport.of(box)
          .getOffsetToReveal(box, 0)
          .offset;
      final bottom = top + box.size.height;
      // Ignore a prompt far below the viewport while reading older messages.
      if (top > position.pixels + position.viewportDimension + 48 ||
          bottom - position.pixels <= position.viewportDimension * .5 ||
          position.isScrollingNotifier.value) {
        return;
      }
      final start = position.pixels;
      final visible = box.size.height.clamp(
        0.0,
        position.viewportDimension * .25,
      );
      final target = bottom - visible - 16;
      // Reserve room first so even a one-line reply can be read in place.
      setState(() => _promptHeight = box.size.height);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_controller.hasClients ||
            position.pixels != start ||
            position.isScrollingNotifier.value ||
            prompt != _prompt) {
          return;
        }
        final offset = target.clamp(start, position.maxScrollExtent);
        if (MediaQuery.disableAnimationsOf(context)) {
          _controller.jumpTo(offset);
        } else {
          _controller.animateTo(
            offset,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          );
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final replyIndex = _promptHeight == null ? null : _promptIndex! + 1;
      return ListView.builder(
        controller: _controller,
        primary: false,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        itemCount: (replyIndex ?? widget.count) + 1,
        itemBuilder: (context, index) {
          if (index == replyIndex) {
            final height = constraints.maxHeight;
            final visible = _promptHeight!.clamp(0.0, height * .25);
            return ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (height - visible - 24).clamp(0.0, height),
              ),
              child: Column(
                children: [
                  for (var i = index; i <= widget.count; i++)
                    widget.itemBuilder(context, i),
                ],
              ),
            );
          }
          final item = widget.itemBuilder(context, index);
          return index == _promptIndex
              ? KeyedSubtree(key: _prompt, child: item)
              : item;
        },
      );
    },
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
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
    required this.hasModels,
    required this.onSettings,
  });

  final bool configured;
  final bool hasModels;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: constraints.maxWidth,
              minHeight: constraints.maxHeight,
            ),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const QingxuMark(size: 64),
                  const SizedBox(height: 22),
                  Text(
                    greetingForHour(DateTime.now().hour),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (!configured) ...[
                    const SizedBox(height: 10),
                    Text(
                      '连接你喜欢的模型，开始第一段对话。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: onSettings,
                      icon: Icon(
                        hasModels
                            ? Icons.hub_outlined
                            : Icons.settings_outlined,
                      ),
                      label: Text(hasModels ? '选择对话模型' : '前往设置'),
                    ),
                  ],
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
    required this.autoLoadImages,
    required this.useInAppBrowser,
    required this.renderHtml,
    super.key,
    required this.onBranch,
    required this.onVersion,
    required this.showBubble,
    required this.message,
    required this.streaming,
    required this.nextMessage,
    required this.onRetry,
    required this.onSubmit,
  });

  final ChatMessage message;
  final bool autoLoadImages;
  final bool useInAppBrowser;
  final bool renderHtml;
  final VoidCallback? onBranch;
  final ValueChanged<int>? onVersion;
  final bool showBubble;
  final ChatMessage? nextMessage;
  final bool streaming;
  final VoidCallback? onRetry;
  final void Function(int block, List<Set<int>> choices)? onSubmit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final user = message.role == MessageRole.user;
    final current = message.selectedIndex;
    final count = message.versions.length;
    final copyOriginal = user
        ? null
        : () => copyChatText(context, message.text, '已复制原始回复');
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
            if (message.attachments.isNotEmpty)
              AttachmentList(attachments: message.attachments),
            if (message.text.isEmpty && message.attachments.isEmpty)
              Text(
                user ? '无可见消息' : '无可见回复',
                style: Theme.of(context).textTheme.bodySmall,
              )
            else if (message.text.isNotEmpty && user)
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
            else if (message.text.isNotEmpty)
              ReplyBody(
                message: message,
                autoLoadImages: autoLoadImages,
                renderHtml: renderHtml,
                streaming: streaming,
                nextMessage: nextMessage,
                onSubmit: onSubmit,
                onCopyLink: (href) => copyChatText(context, href, '已复制链接'),
                onOpenLink: (href) =>
                    openReplyLink(context, href, inApp: useInAppBrowser),
              ),
            if (!streaming && message.role == MessageRole.assistant)
              _UsageFooter(message.usage),
            if (!streaming)
              IconTheme(
                data: IconThemeData(size: 18, color: scheme.onSurfaceVariant),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (count > 1)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: '上一个版本',
                            onPressed: onVersion == null || current == 0
                                ? null
                                : () => onVersion!(current - 1),
                            icon: const Icon(Icons.chevron_left_rounded),
                          ),
                          Text(
                            '${current + 1} / $count',
                            style: Theme.of(context).textTheme.labelMedium,
                          ),
                          IconButton(
                            tooltip: '下一个版本',
                            onPressed: onVersion == null || current + 1 >= count
                                ? null
                                : () => onVersion!(current + 1),
                            icon: const Icon(Icons.chevron_right_rounded),
                          ),
                        ],
                      ),
                    if (message.interrupted && message.text.isNotEmpty)
                      Text(
                        '回复未完成',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    if (!user && message.compactedTurns > 0)
                      Tooltip(
                        message: '为适应模型的上下文长度，较早的内容可能被节选或省略。本机仍保留完整对话。',
                        child: Text(
                          '已压缩 ${message.compactedTurns} 轮上下文',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    if (message.text.isNotEmpty)
                      GestureDetector(
                        onSecondaryTap: copyOriginal,
                        child: IconButton(
                          tooltip: '复制消息',
                          onLongPress: copyOriginal,
                          onPressed: () => copyChatText(
                            context,
                            user ? message.text : readableReply(message.text),
                            '已复制消息',
                          ),
                          icon: const Icon(Icons.content_copy_rounded),
                        ),
                      ),
                    IconButton(
                      tooltip: '从这里创建分支',
                      onPressed: onBranch,
                      icon: const Icon(Icons.call_split_rounded),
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
}

class _UsageFooter extends StatelessWidget {
  const _UsageFooter(this.usage);

  final TokenUsage? usage;

  static String _compact(num? value) {
    if (value == null) return '—';
    if (value < 1000) return value.toString();
    const units = ['k', 'M', 'B'];
    var index = 0;
    var scaled = value / 1000;
    // Promote rounded values like 999,950 directly to 1M.
    while (index < units.length - 1 && (scaled * 10).round() >= 10000) {
      scaled /= 1000;
      index++;
    }
    final rounded = (scaled * 10).round() / 10;
    final digits = rounded == rounded.truncate() ? 0 : 1;
    return '${rounded.toStringAsFixed(digits)}${units[index]}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final locale = MaterialLocalizations.of(context);
    String exact(int? value) =>
        value == null ? '—' : locale.formatDecimal(value);
    final input = usage?.inputTokens;
    final cached = usage?.cachedTokens;
    final rate = input != null && input > 0 && cached != null
        ? '${(100 * cached / input).toStringAsFixed(1)}%'
        : '—';
    final output = usage?.outputTokens;
    final speed = usage?.tokensPerSecond;
    final speedLabel = speed != null && speed >= 1000
        ? _compact(speed)
        : speed?.toStringAsFixed(1) ?? '—';

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Tooltip(
        message:
            '输出 ${exact(output)} Token，输入 ${exact(input)} Token，缓存 $rate。\n'
            '汇总本条回复的所有模型请求。缓存率为缓存命中量占输入量的比例。'
            '平均输出速度包含网络和首字等待时间，不含工具执行时间。“—” 表示数据不可用。',
        child: DefaultTextStyle(
          style: theme.textTheme.bodySmall!.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            letterSpacing: 0,
          ),
          child: Wrap(
            spacing: 6,
            runSpacing: 2,
            children: [
              Text('输入 ${_compact(input)}'),
              Text('缓存 $rate'),
              Text('输出 ${_compact(output)}'),
              Text('$speedLabel tok/s'),
            ],
          ),
        ),
      ),
    );
  }
}
