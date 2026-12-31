// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../sync/sync_settings_page.dart';
import '../application/chat_controller.dart';
import '../domain/chat_models.dart';
import 'motion_swap.dart';

class ConversationSidebar extends StatefulWidget {
  const ConversationSidebar({
    super.key,
    required this.chat,
    required this.onSelect,
    required this.onAction,
    required this.onSettings,
    required this.onDecision,
    required this.onDrawing,
    required this.onVoice,
    required this.dismissOnSelect,
  });

  final ChatController chat;
  final void Function(Conversation, String) onAction;
  final ValueChanged<String?> onSelect;
  final VoidCallback onSettings;
  final VoidCallback onDecision;
  final VoidCallback onDrawing;
  final VoidCallback onVoice;
  final bool dismissOnSelect;

  @override
  State<ConversationSidebar> createState() => _ConversationSidebarState();
}

class _ConversationSidebarState extends State<ConversationSidebar> {
  final _query = TextEditingController();
  bool _searching = false;
  late List<Conversation> _history;
  late List<Conversation> _results;

  @override
  void initState() {
    super.initState();
    _filter();
  }

  @override
  void didUpdateWidget(ConversationSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Streaming deltas don't change stored conversations. Avoid scanning all
    // message bodies until the search text or immutable history changes.
    if (_history != widget.chat.conversations) _filter();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _filter() {
    _history = widget.chat.conversations;
    final query = _query.text.trim().toLowerCase();
    final pinned = <Conversation>[];
    final regular = <Conversation>[];
    for (final item in _history) {
      if (query.isEmpty ||
          item.title.toLowerCase().contains(query) ||
          item.messages.any(
            (message) => message.versions.any(
              (v) =>
                  v.text.toLowerCase().contains(query) ||
                  v.attachments.any(
                    (file) => file.name.toLowerCase().contains(query),
                  ),
            ),
          )) {
        (item.pinned ? pinned : regular).add(item);
      }
    }
    // Preserve the recency order within each group, including after unpinning.
    _results = [...pinned, ...regular];
  }

  void _clear({bool close = false}) {
    _query.clear();
    setState(() {
      if (close) _searching = false;
      _filter();
    });
  }

  void _select(String? id) {
    if (_searching) _clear(close: true);
    widget.onSelect(id);
    if (widget.dismissOnSelect) Navigator.pop(context);
  }

  Widget _shortcut(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback open,
  ) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    leading: Icon(icon, size: 22),
    title: Text(title),
    subtitle: Text(subtitle),
    trailing: const Icon(Icons.chevron_right_rounded, size: 20),
    onTap: () {
      if (widget.dismissOnSelect) Navigator.pop(context);
      open();
    },
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    final newConversation = IconButton(
      tooltip: '新建对话',
      onPressed: () => _select(null),
      icon: const Icon(Icons.add_comment_outlined, size: 22),
    );
    return Material(
      color: scheme.surfaceContainerLow,
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(14, 12, 14, bottom + 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: CustomScrollView(
                  primary: false,
                  key: ValueKey(_searching),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    if (!_searching)
                      SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _Brand(canDismiss: widget.dismissOnSelect),
                            _shortcut(
                              Icons.rule_rounded,
                              '决策模型',
                              '比较选项，查看概率与评分',
                              widget.onDecision,
                            ),
                            _shortcut(
                              Icons.palette_outlined,
                              '画图模型',
                              '输入提示词，生成图片',
                              widget.onDrawing,
                            ),
                            _shortcut(
                              Icons.graphic_eq_rounded,
                              '语音对话',
                              '与 AI 实时交谈',
                              widget.onVoice,
                            ),
                          ],
                        ),
                      ),
                    PinnedHeaderSliver(
                      child: Material(
                        color: scheme.surfaceContainerLow,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 12, bottom: 6),
                          child: _searching
                              ? Row(
                                  children: [
                                    Expanded(child: _searchBox()),
                                    newConversation,
                                  ],
                                )
                              : Row(
                                  children: [
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        '本地对话',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelLarge
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ),
                                    if (widget.chat.sync case final sync?)
                                      ListenableBuilder(
                                        listenable: sync,
                                        builder: (context, _) =>
                                            !sync.config.enabled
                                            ? const SizedBox.shrink()
                                            : IconButton(
                                                tooltip: '拉取云端对话',
                                                onPressed:
                                                    widget.chat.busy ||
                                                        sync.busy
                                                    ? null
                                                    : sync.pull,
                                                icon: MotionSwap(
                                                  child: sync.busy
                                                      ? const SizedBox.square(
                                                          dimension: 18,
                                                          child:
                                                              CircularProgressIndicator(
                                                                strokeWidth: 2,
                                                              ),
                                                        )
                                                      : const Icon(
                                                          Icons
                                                              .cloud_download_outlined,
                                                          size: 21,
                                                        ),
                                                ),
                                              ),
                                      ),
                                    IconButton(
                                      tooltip: '搜索对话',
                                      onPressed: () =>
                                          setState(() => _searching = true),
                                      icon: const Icon(
                                        Icons.search_rounded,
                                        size: 21,
                                      ),
                                    ),
                                    newConversation,
                                  ],
                                ),
                        ),
                      ),
                    ),
                    if (_results.isEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            _history.isEmpty ? '还没有对话' : '没有找到匹配的对话',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      )
                    else
                      SliverList.builder(
                        itemCount: _results.length,
                        itemBuilder: (context, index) {
                          final item = _results[index];
                          final unread = widget.chat.hasUnreadReply(item);
                          final status = widget.chat.generatingId == item.id
                              ? '正在生成'
                              : '有未读回复';
                          return ListTile(
                            key: ValueKey(item.id),
                            dense: true,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            leading: Semantics(
                              label: unread ? status : null,
                              child: Badge(
                                isLabelVisible: unread,
                                backgroundColor: scheme.primary,
                                smallSize: 8,
                                child: item.pinned
                                    ? const Icon(
                                        Icons.push_pin_rounded,
                                        size: 17,
                                        semanticLabel: '已置顶',
                                      )
                                    : const Icon(
                                        Icons.chat_bubble_outline_rounded,
                                        size: 17,
                                      ),
                              ),
                            ),
                            title: ConversationTitle(
                              item.title,
                              naming: widget.chat.isNaming(item),
                            ),
                            contentPadding: const EdgeInsets.only(left: 12),
                            minLeadingWidth: 18,
                            horizontalTitleGap: 10,
                            trailing: PopupMenuButton<String>(
                              tooltip: '对话选项',
                              enabled: !widget.chat.busy,
                              onSelected: (action) {
                                if (action == 'duplicate' &&
                                    widget.dismissOnSelect) {
                                  Navigator.pop(context);
                                }
                                widget.onAction(item, action);
                              },
                              itemBuilder: (_) => [
                                const PopupMenuItem(
                                  value: 'rename',
                                  child: Text('重命名'),
                                ),
                                const PopupMenuItem(
                                  value: 'duplicate',
                                  child: Text('复制对话'),
                                ),
                                PopupMenuItem(
                                  value: 'pin',
                                  child: Text(item.pinned ? '取消置顶' : '置顶对话'),
                                ),
                                const PopupMenuDivider(),
                                const PopupMenuItem(
                                  value: 'delete',
                                  child: Text('删除对话'),
                                ),
                              ],
                            ),
                            selected: item.id == widget.chat.selectedId,
                            selectedTileColor: scheme.secondaryContainer,
                            onTap: () => _select(item.id),
                          );
                        },
                      ),
                  ],
                ),
              ),
              const Divider(),
              if (!_searching && bottom == 0)
                if (widget.chat.sync case final sync?)
                  ListenableBuilder(
                    listenable: sync,
                    builder: (context, _) => !sync.config.enabled
                        ? const SizedBox.shrink()
                        : ListTile(
                            dense: true,
                            leading: const Icon(Icons.cloud_outlined, size: 21),
                            title: Text(
                              sync.pending > 0 && !sync.busy
                                  ? '${sync.pending} 项待上传 · ${sync.status}'
                                  : sync.status,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            enabled: !widget.chat.busy,
                            onTap: () {
                              final navigator = Navigator.of(context);
                              if (widget.dismissOnSelect) navigator.pop();
                              navigator.push(
                                MaterialPageRoute<void>(
                                  builder: (_) => SyncSettingsPage(sync: sync),
                                ),
                              );
                            },
                          ),
                  ),
              ListTile(
                leading: const Icon(Icons.settings_outlined),
                title: const Text('设置'),
                enabled: !widget.chat.busy,
                onTap: () {
                  if (widget.dismissOnSelect) Navigator.pop(context);
                  widget.onSettings();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _searchBox() => TextField(
    controller: _query,
    autofocus: true,
    textInputAction: TextInputAction.search,
    onChanged: (_) => setState(_filter),
    decoration: InputDecoration(
      filled: true,
      fillColor: Theme.of(context).colorScheme.surface,
      hintText: '搜索对话或附件',
      hintStyle: Theme.of(context).textTheme.bodyMedium,
      prefixIcon: IconButton(
        tooltip: '退出搜索',
        onPressed: () => _clear(close: true),
        icon: const Icon(Icons.arrow_back_rounded, size: 20),
      ),
      suffixIcon: _query.text.isEmpty
          ? null
          : IconButton(
              tooltip: '清空搜索',
              onPressed: _clear,
              icon: const Icon(Icons.clear_rounded, size: 20),
            ),
    ),
  );
}

class _Brand extends StatelessWidget {
  const _Brand({required this.canDismiss});
  final bool canDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 8, 0, 26),
      child: Row(
        children: [
          const QingxuMark(),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '我的对话',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  greetingForHour(DateTime.now().hour),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (canDismiss)
            IconButton(
              tooltip: '关闭侧边栏',
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close_rounded),
            ),
        ],
      ),
    );
  }
}

String greetingForHour(int hour) => switch (hour) {
  < 5 => '夜深了',
  < 11 => '早上好',
  < 14 => '中午好',
  < 18 => '下午好',
  _ => '晚上好',
};

class QingxuMark extends StatelessWidget {
  const QingxuMark({super.key, this.size = 42});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png',
      width: size,
      height: size,
      excludeFromSemantics: true,
    );
  }
}

class ConversationTitle extends StatelessWidget {
  const ConversationTitle(
    this.title, {
    super.key,
    required this.naming,
    this.style,
  });
  final String title;
  final bool naming;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(
        child: Text(
          title,
          style: style,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      MotionSwap(
        size: MotionSize.icon,
        child: naming
            ? Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Tooltip(
                  message: '正在生成标题',
                  child: MediaQuery.disableAnimationsOf(context)
                      ? const Icon(Icons.pending_outlined, size: 16)
                      : const SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                ),
              )
            : const SizedBox.shrink(),
      ),
    ],
  );
}
