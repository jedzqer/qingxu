// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../application/chat_controller.dart';
import '../domain/chat_models.dart';
import '../domain/reply_content.dart';
import '../domain/web_search.dart';
import 'attachments.dart';
import 'chat_clipboard.dart';
import 'conversation_sidebar.dart';
import 'motion_swap.dart';
import 'reply_body.dart';
import 'reply_browser.dart';

// Lives alongside the draft while the conversation is off screen.
class ThreadReading {
  double? offset;
  bool startAtBottom = false;
}

class ThreadView extends StatelessWidget {
  const ThreadView({
    super.key,
    required this.chat,
    required this.reading,
    required this.onSettings,
    required this.onRetry,
    required this.onBranch,
    required this.onVersion,
  });

  final ChatController chat;
  final ThreadReading reading;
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
        size: MotionSize.page,
        child: _Welcome(
          configured: chat.settings.isConfigured,
          hasModels: chat.settings.hasChatModels,
          onSettings: onSettings,
        ),
      );
    }

    final messages = conversation.messages;
    final images = ConversationImages(messages);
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
    final turn = chat.partialTurn;
    final count = messages.length + (partial.isEmpty && turn == null ? 0 : 1);
    final media = MediaQuery.of(context);
    return MotionSwap(
      size: MotionSize.page,
      child: MediaQuery(
        key: ValueKey(conversation.id),
        data: media.copyWith(
          textScaler: _MessageScaler(media.textScaler, preferences.textScale),
        ),
        child: _ReplyStartScroll(
          reading: reading,
          messages: messages,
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
                renderHtmlCards: preferences.renderHtmlCards,
                autoLoadImages: chat.autoLoadImagesFor(
                  streaming ? chat.searchResults : messages[index].search,
                ),
                imageCacheScope: chat.imageCacheScope(conversation.id),
                previousImage: (id) => images.before(index, id),
                message: streaming
                    ? ChatMessage(
                        MessageRole.assistant,
                        partial,
                        modelTurn: turn,
                        extras: chat.replyExtras,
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
    required this.reading,
    required this.messages,
    required this.generating,
    required this.count,
    required this.itemBuilder,
  });

  final ThreadReading reading;
  final List<ChatMessage> messages;
  int get messageCount => messages.length;
  final bool generating;
  final int count;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<_ReplyStartScroll> createState() => _ReplyStartScrollState();
}

class _ReplyStartScrollState extends State<_ReplyStartScroll> {
  late final _controller = ScrollController(
    initialScrollOffset: widget.reading.offset ?? 0,
    keepScrollOffset: false,
  )..addListener(_remember);
  final _showBottom = ValueNotifier(false);

  void _remember() {
    final p = _controller.position;
    widget.reading.offset = p.pixels.clamp(0, p.maxScrollExtent);
    if (p.extentAfter <= 48 ||
        p.userScrollDirection == ScrollDirection.forward) {
      _showBottom.value = false;
    } else if (p.userScrollDirection == ScrollDirection.reverse) {
      _showBottom.value = true;
    }
  }

  void _bottom() {
    if (!mounted || !_controller.hasClients) return;
    final p = _controller.position;
    if (p.extentAfter < 1) return;
    final target = p.maxScrollExtent;
    final measured = _heights.containsKey(
      _promptHeight == null ? widget.count : _promptIndex! + 1,
    );
    _controller.jumpTo(target);
    if (measured) return;
    // Lazy rows can increase the estimate once laid out. Stop immediately
    // if the reader moves, or once the final row has been measured.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _controller.hasClients &&
          p.pixels == target &&
          !p.isScrollingNotifier.value) {
        _bottom();
      }
    });
  }

  GlobalKey? _prompt;
  int? _promptIndex;
  double? _promptHeight;
  final _heights = <int, double>{};
  Object? _layout;

  @override
  void initState() {
    super.initState();
    if (widget.reading.startAtBottom) {
      widget.reading.startAtBottom = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _bottom());
    } else if (widget.reading.offset == null &&
        widget.generating &&
        widget.messageCount == 1) {
      _prepare();
    }
  }

  @override
  void didUpdateWidget(_ReplyStartScroll oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.messages != oldWidget.messages) {
      _heights.removeWhere(
        (i, _) =>
            i >= widget.messageCount ||
            i >= oldWidget.messageCount ||
            widget.messages[i] != oldWidget.messages[i],
      );
    }
    if (!widget.generating) {
      _prompt = null;
      _promptIndex = null;
      _promptHeight = null;
    }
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
      if (!mounted || prompt != _prompt || box == null || !box.hasSize) return;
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
      final layout = (
        constraints.biggest,
        MediaQuery.textScalerOf(context),
        replyIndex,
      );
      if (_layout != layout) {
        _heights.clear();
        _layout = layout;
      }
      final end = replyIndex ?? widget.count;
      final height = constraints.maxHeight;
      final reserved = replyIndex == null
          ? 0.0
          : (height - _promptHeight!.clamp(0.0, height * .25) - 24).clamp(
              0.0,
              height,
            );
      final list = ListView.custom(
        controller: _controller,
        primary: false,
        physics: const ClampingScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        childrenDelegate: _ThreadDelegate(
          _heights,
          widget.messages,
          end,
          reserved,
          (context, index) {
            return _Measure(
              (height) => _heights[index] = height,
              child: Builder(
                builder: (context) {
                  if (index == replyIndex) {
                    return ConstrainedBox(
                      constraints: BoxConstraints(minHeight: reserved),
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
              ),
            );
          },
        ),
      );
      final behavior = ScrollConfiguration.of(context);
      final content = behavior.getPlatform(context) != TargetPlatform.windows
          ? list
          : _ThreadBar(
              controller: _controller,
              thumbColor: Theme.of(context).colorScheme.onSurface
                  .withValues(alpha: .42),
              child: ScrollConfiguration(
                behavior: behavior.copyWith(scrollbars: false),
                child: list,
              ),
            );
      return Stack(
        fit: StackFit.expand,
        children: [
          NotificationListener<ScrollMetricsNotification>(
            onNotification: (event) {
              if (event.depth == 0) _remember();
              return false;
            },
            child: content,
          ),
          Positioned(
            bottom: 8,
            right: 16,
            child: Center(
              child: ValueListenableBuilder(
                valueListenable: _showBottom,
                builder: (context, visible, _) => MotionSwap(
                  size: MotionSize.icon,
                  child: visible
                      ? IconButton.filledTonal(
                          tooltip: '回到底部',
                          onPressed: _bottom,
                          icon: const Icon(Icons.vertical_align_bottom_rounded),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );

  @override
  void dispose() {
    _controller.dispose();
    _showBottom.dispose();
    super.dispose();
  }
}

class _ThreadDelegate extends SliverChildBuilderDelegate {
  _ThreadDelegate(
    this.heights,
    this.messages,
    this.end,
    this.reserved,
    IndexedWidgetBuilder builder,
  ) : super(builder, childCount: end + 1);
  final Map<int, double> heights;
  final List<ChatMessage> messages;
  final int end;
  final double reserved;

  @override
  double estimateMaxScrollOffset(
    int firstIndex,
    int lastIndex,
    double leadingScrollOffset,
    double trailingScrollOffset,
  ) {
    // Keep the measured prefix. The final status row is usually empty.
    var total = trailingScrollOffset;
    for (var i = lastIndex + 1; i <= end; i++) {
      if (i == end) return total + (heights[i] ?? reserved);
      total +=
          heights[i] ??
          (i < messages.length
              ? 64 + 22 * (messages[i].text.length / 40).ceilToDouble()
              : 0.0);
    }
    return total;
  }
}

class _Measure extends SingleChildRenderObjectWidget {
  const _Measure(this.report, {required super.child});
  final ValueChanged<double> report;
  @override
  _MeasureBox createRenderObject(BuildContext context) => _MeasureBox(report);
  @override
  void updateRenderObject(BuildContext context, _MeasureBox renderObject) {
    renderObject.report = report;
  }
}

class _MeasureBox extends RenderProxyBox {
  _MeasureBox(this.report);
  ValueChanged<double> report;
  @override
  void performLayout() {
    super.performLayout();
    report(size.height);
  }
}

class _ThreadBar extends RawScrollbar {
  const _ThreadBar({
    required super.controller,
    required super.thumbColor,
    required super.child,
  }) : super(radius: const Radius.circular(8), thickness: 8, interactive: true);
  @override
  RawScrollbarState<_ThreadBar> createState() => _ThreadBarState();
}

class _ThreadBarState extends RawScrollbarState<_ThreadBar> {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
  )..addListener(_paint);
  double _from = 0;
  double _to = 0;
  bool _dragging = false;
  double get _extent =>
      _from + (_to - _from) * Curves.easeOut.transform(_motion.value);
  void _paint() {
    final controller = widget.controller!;
    if (!controller.hasClients) return;
    final p = controller.position;
    scrollbarPainter.update(
      p.copyWith(maxScrollExtent: _extent < p.pixels ? p.pixels : _extent),
      p.axisDirection,
    );
  }

  bool _update(ScrollMetricsNotification n) {
    if (n.depth != 0) return false;
    final next = n.metrics.maxScrollExtent;
    if (_to == next) return false;
    _from = _extent;
    _to = next;
    if (_dragging ||
        MediaQuery.disableAnimationsOf(context) ||
        next <= 0 ||
        _from <= 0) {
      _motion.stop();
      _from = next;
    } else {
      _motion.forward(from: 0);
    }
    return false;
  }

  @override
  void handleThumbPressStart(Offset localPosition) {
    _dragging = true;
    _motion.stop();
    _from = _to;
    super.handleThumbPressStart(localPosition);
  }

  @override
  void handleThumbPressEnd(Offset localPosition, Velocity velocity) {
    _dragging = false;
    super.handleThumbPressEnd(localPosition, velocity);
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: _update,
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.depth == 0 && _motion.isAnimating) _paint();
            return false;
          },
          child: super.build(context),
        ),
      );
  @override
  void dispose() {
    _motion.dispose();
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
    required this.renderHtmlCards,
    required this.imageCacheScope,
    required this.previousImage,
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
  final bool renderHtmlCards;
  final Object imageCacheScope;
  final SearchResults? Function(int) previousImage;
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
    final showTurn = streaming && message.modelTurn != null;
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
            if (message.text.isEmpty &&
                message.attachments.isEmpty &&
                !showTurn)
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
            else if (message.text.isNotEmpty || showTurn)
              ReplyBody(
                message: message,
                autoLoadImages: autoLoadImages,
                renderHtmlCards: renderHtmlCards,
                imageCacheScope: imageCacheScope,
                previousImage: previousImage,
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
