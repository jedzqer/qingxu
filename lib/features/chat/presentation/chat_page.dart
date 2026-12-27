import 'dart:async';

import 'package:flutter/gestures.dart';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../decision/presentation/decision_page.dart';
import '../application/chat_controller.dart';
import '../application/attachment_policy.dart';
import '../domain/chat_models.dart';
import '../domain/model_client.dart';
import 'api_settings_page.dart';
import 'attachments.dart';
import 'conversation_sidebar.dart';
import 'import_history_dialog.dart';
import 'motion_swap.dart';
import 'search_settings.dart';
import 'settings_page.dart';
import 'thinking_icon.dart';
import 'thread_view.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({
    super.key,
    required this.chat,
    this.pickBackup,
    this.scaffoldKey,
  });
  final GlobalKey<ScaffoldState>? scaffoldKey;

  final ChatController chat;
  final BackupPicker? pickBackup;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  late final _focus = FocusNode(onKeyEvent: _handleKey);
  final _drafts = <String?, String>{};
  final _files = <String?, List<ChatAttachment>>{};
  bool _sidebarOpen = true;
  final _localKey = GlobalKey<ScaffoldState>();
  GlobalKey<ScaffoldState> get _scaffoldKey => widget.scaffoldKey ?? _localKey;
  final _bodyKey = GlobalKey();
  bool get _drawerOpen => _scaffoldKey.currentState?.isDrawerOpen ?? false;
  double _dragDistance = 0;
  bool _picking = false;

  List<ChatAttachment> get _attachments => _files[_chat.selectedId] ?? const [];

  ChatController get _chat => widget.chat;

  late StreamSubscription<Map<String, String>> _branches;
  @override
  void initState() {
    super.initState();
    _branches = _chat.branchChanges.listen(_followBranches);
  }

  @override
  void didUpdateWidget(ChatPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chat != _chat) {
      unawaited(_branches.cancel());
      _branches = _chat.branchChanges.listen(_followBranches);
    }
  }

  void _followBranches(Map<String, String> redirects) {
    void moveDrafts<T>(Map<String?, T> values) {
      final old = {...values};
      values.clear();
      for (final entry in old.entries) {
        values[redirects[entry.key] ?? entry.key] = entry.value;
      }
    }

    moveDrafts(_drafts);
    moveDrafts(_files);
  }

  void _select(String? id) {
    if (id == _chat.selectedId) return;
    _drafts[_chat.selectedId] = _input.text;
    _input.text = _drafts[id] ?? '';
    _chat.select(id);
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.enter) {
      return KeyEventResult.ignored;
    }
    final value = _input.value;
    final keys = HardwareKeyboard.instance;
    if (keys.isAltPressed ||
        keys.isMetaPressed ||
        value.composing.isValid && !value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final enterToSend = _chat.settings.preferences.enterToSend;
    if (keys.isShiftPressed) {
      if (!enterToSend || keys.isControlPressed || !value.selection.isValid) {
        return KeyEventResult.ignored;
      }
      _input.value = value
          .replaced(value.selection, '\n')
          .copyWith(
            selection: TextSelection.collapsed(
              offset: value.selection.start + 1,
            ),
          );
    } else if (keys.isControlPressed || enterToSend) {
      _send();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _send() {
    if (_chat.busy ||
        _picking ||
        _input.text.trim().isEmpty && _attachments.isEmpty) {
      return;
    }
    if (!_chat.settings.isConfigured) {
      _chooseOrConfigure();
      return;
    }
    try {
      validateAttachments(_attachments, settings: _chat.settings);
    } on ChatException catch (error) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error.message)));
      return;
    }
    final previousId = _chat.selectedId;
    if (_chat.send(_input.text, attachments: _attachments)) {
      _drafts.remove(previousId);
      _files.remove(previousId);
      _input.clear();
    }
  }

  Future<void> _editThinking() async {
    final settings = _chat.settings;
    final levels = settings.thinkingLevels;
    var enabled = settings.useThinking;
    var index = levels.indexOf(settings.preferredLevel ?? ThinkingEffort.none);
    final capabilities = await showDialog<ModelCapabilities>(
      barrierDismissible: false,
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => AlertDialog(
          scrollable: true,
          title: const Text('思考设置'),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启用思考'),
                  value: enabled,
                  onChanged: (v) => refresh(() => enabled = v),
                ),
                if (levels.isNotEmpty && enabled) ...[
                  Text('思考级别 · ${levels[index].title}（${levels[index].label}）'),
                  if (levels.length > 1) ...[
                    Slider(
                      value: index.toDouble(),
                      max: levels.length - 1.0,
                      divisions: levels.length - 1,
                      label: levels[index].title,
                      onChanged: (v) => refresh(() => index = v.round()),
                    ),
                    Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        for (var i = 0; i < levels.length; i++)
                          TextButton(
                            onPressed: () => refresh(() => index = i),
                            child: Text(levels[i].title),
                          ),
                      ],
                    ),
                  ],
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                context,
                settings.capabilities.copyWith(
                  thinkingEnabled: enabled,
                  effort: index < 0 ? null : levels[index],
                ),
              ),
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || capabilities == null || settings != _chat.settings) return;
    final saved = await _chat.saveSettings(
      settings.copyWith(
        capabilities: capabilities,
        profiles: [
          for (final p in settings.profiles)
            if (p.model == settings.model &&
                p.format == settings.format &&
                p.baseUrl == settings.baseUrl &&
                p.apiKey == settings.apiKey)
              p.copyWith(capabilities: capabilities)
            else
              p,
        ],
      ),
    );
    if (mounted && !saved) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('未能保存思考设置，请重试。')));
    }
  }

  Future<void> _toggleSearch() async {
    final settings = _chat.settings;
    if (!settings.hasSearchKey) {
      await showSearchSettings(context, _chat);
      return;
    }
    if (settings.searchEnabled && !await confirmDisableSearch(context, _chat)) {
      return;
    }
    if (!mounted) return;
    final saved = await _chat.saveSearchSettings(
      apiKey: settings.tavilyApiKey,
      enabled: !settings.searchEnabled,
    );
    if (!mounted || saved) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('未能保存联网搜索设置，请重试。')));
  }

  Future<void> _pick() async {
    final id = _chat.selectedId;
    setState(() => _picking = true);
    try {
      final added = await pickAttachments(context, existing: _attachments);
      if (mounted && added.isNotEmpty && id == _chat.selectedId) {
        _files[id] = [..._attachments, ...added];
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _retry() async {
    final item = _chat.selected;
    if (item == null || item.messages.isEmpty || _chat.busy) return;
    final messages = item.messages;
    final prompt = messages.last.role == MessageRole.user
        ? messages.last
        : messages.reversed.elementAtOrNull(1);
    if (prompt == null ||
        prompt.role != MessageRole.user ||
        prompt.attachments.isEmpty) {
      _chat.retry();
      return;
    }
    String? error;
    try {
      validateAttachments(prompt.attachments, settings: _chat.settings);
    } on ChatException catch (e) {
      error = e.message;
    }
    final include = await showDialog<bool>(
      useRootNavigator: false,
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重新发送附件？'),
        scrollable: true,
        content: Text(
          error ??
              '将把上次提问的 ${prompt.attachments.length} 个附件发送给当前模型 ${_chat.settings.model}。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          if (prompt.text.trim().isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('仅发送文字'),
            ),
          if (error == null)
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('连同附件发送'),
            ),
        ],
      ),
    );
    if (mounted && include != null && item == _chat.selected) {
      _chat.retry(includeAttachments: include);
    }
  }

  Future<void> _duplicate(String id, {int? through}) async {
    final copy = await _chat.duplicate(id, through: through);
    if (!mounted) return;
    if (copy == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('无法保存新对话。')));
    } else if (_chat.selectedId == id) {
      _select(copy);
    }
  }

  void _chooseOrConfigure() {
    if (_chat.settings.hasChatModels) {
      showModelPicker(context, _chat);
    } else {
      _openSettings();
    }
  }

  void _openSettings() {
    if (_chat.busy) return;
    FocusScope.of(context).unfocus();
    final page = SettingsPage(chat: _chat, pickBackup: widget.pickBackup);
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  void _openDecision() {
    FocusScope.of(context).unfocus();
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => DecisionPage(chat: _chat)));
  }

  Future<void> _rename(Conversation conversation) async {
    var title = conversation.title;
    final name = await showDialog<String>(
      barrierDismissible: false,
      useRootNavigator: false,
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: const Text('重命名对话'),
          content: TextFormField(
            autofocus: true,
            initialValue: conversation.title,
            decoration: const InputDecoration(labelText: '对话标题'),
            maxLength: 60,
            onChanged: (value) => update(() => title = value.trim()),
            onFieldSubmitted: (_) {
              if (title.isNotEmpty) Navigator.pop(context, title);
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: title.isEmpty
                  ? null
                  : () => Navigator.pop(context, title),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || name == null || name == conversation.title) return;
    if (!_chat.conversations.contains(conversation)) return _changedElsewhere();
    await _saveEdit(_chat.rename(conversation.id, name));
  }

  Future<void> _saveEdit(Future<bool> result) async {
    if (await result || !mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('未能保存对话更改。')));
  }

  void _changedElsewhere() {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('对话已更新，请重新确认操作。')));
  }

  Future<void> _delete(Conversation conversation) async {
    final approved = await showDialog<bool>(
      useRootNavigator: false,
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除对话？'),
        content: Text(
          _chat.sync?.config.enabled == true
              ? '「${conversation.title}」会从这台设备删除。上传后，其他设备拉取时也会同步删除。旧内容仍可能保留在同步日志和快照中。'
              : '「${conversation.title}」会从这台设备删除。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;
    if (!_chat.conversations.contains(conversation)) return _changedElsewhere();
    final wasSelected = _chat.selectedId == conversation.id;
    final deleted = await _chat.delete(conversation.id);
    if (!mounted) return;
    if (deleted) {
      _drafts.remove(conversation.id);
      _files.remove(conversation.id);
      if (wasSelected && _chat.selectedId == null) {
        _input.text = _drafts[null] ?? '';
      }
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('未能删除对话。')));
    }
  }

  @override
  void dispose() {
    unawaited(_branches.cancel());
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _chat,
      builder: (context, _) {
        if (_chat.loadFailed && !_chat.loading) {
          return Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(_chat.loadError!, textAlign: TextAlign.center),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _chat.load, child: const Text('重试')),
                ],
              ),
            ),
          );
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 800;
            final sidebar = _chat.loading
                ? const SizedBox.shrink()
                : ConversationSidebar(
                    chat: _chat,
                    onSelect: _select,
                    onSettings: _openSettings,
                    onDecision: _openDecision,
                    onAction: (conversation, action) {
                      switch (action) {
                        case 'rename':
                          _rename(conversation);
                        case 'duplicate':
                          _duplicate(conversation.id);
                        case 'pin':
                          _saveEdit(_chat.togglePin(conversation.id));
                        case 'delete':
                          _delete(conversation);
                      }
                    },
                    dismissOnSelect: !wide,
                  );
            final page = _scaffold(wide: wide, sidebar: sidebar);
            return Row(
              children: [
                if (wide)
                  TweenAnimationBuilder<double>(
                    tween: Tween(end: _sidebarOpen ? 1 : 0),
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    builder: (context, factor, child) => Offstage(
                      offstage: factor == 0,
                      child: ClipRect(
                        child: Align(
                          alignment: Alignment.centerRight,
                          widthFactor: factor,
                          child: child,
                        ),
                      ),
                    ),
                    child: SizedBox(width: 288, child: sidebar),
                  ),
                Expanded(child: page),
              ],
            );
          },
        );
      },
    );
  }

  Widget _scaffold({required bool wide, required Widget sidebar}) {
    final conversation = _chat.selected;
    final loading = _chat.loading;
    final configured = _chat.settings.isConfigured;
    return PopScope<void>(
      canPop: wide || !_drawerOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !wide && _drawerOpen) {
          _scaffoldKey.currentState?.closeDrawer();
        }
      },
      child: Scaffold(
        // Reset the overlay on layout changes while preserving the chat body.
        key: wide ? null : _scaffoldKey,
        onDrawerChanged: (_) => setState(() {}),
        drawer: wide || loading
            ? null
            : Drawer(
                width: MediaQuery.sizeOf(context).width - 24,
                child: sidebar,
              ),
        appBar: AppBar(
          leadingWidth: 100,
          leading: Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Row(
              children: [
                if (wide)
                  IconButton(
                    tooltip: _sidebarOpen ? '收起侧边栏' : '展开侧边栏',
                    onPressed: loading
                        ? null
                        : () => setState(() => _sidebarOpen = !_sidebarOpen),
                    icon: Icon(
                      _sidebarOpen
                          ? Icons.menu_open_rounded
                          : Icons.menu_rounded,
                    ),
                  )
                else
                  Builder(
                    builder: (context) => IconButton(
                      tooltip: '打开侧边栏',
                      onPressed: loading
                          ? null
                          : Scaffold.of(context).openDrawer,
                      icon: const Icon(Icons.menu_rounded),
                    ),
                  ),
                IconButton(
                  tooltip: '新对话',
                  onPressed: loading ? null : () => _select(null),
                  icon: const Icon(Icons.add_comment_outlined, size: 22),
                ),
              ],
            ),
          ),
          titleSpacing: 4,
          title: Text(
            conversation?.title ?? '新对话',
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontSize: 17, fontWeight: FontWeight.w600),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            Tooltip(
              message: '选择对话模型',
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: wide ? 210 : MediaQuery.sizeOf(context).width * .43,
                ),
                child: TextButton.icon(
                  onPressed: _chat.busy
                      ? null
                      : () => showModelPicker(context, _chat),
                  iconAlignment: IconAlignment.end,
                  icon: const Icon(Icons.expand_more_rounded, size: 18),
                  label: Text(
                    loading
                        ? '正在加载…'
                        : configured
                        ? _chat.settings.model
                        : '选择模型',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          key: _bodyKey,
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                children: [
                  Expanded(
                    child: loading
                        ? const SizedBox.shrink()
                        : GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            supportedDevices: const {PointerDeviceKind.touch},
                            dragStartBehavior: DragStartBehavior.down,
                            onHorizontalDragStart: wide
                                ? null
                                : (_) => _dragDistance = 0,
                            onHorizontalDragUpdate: wide
                                ? null
                                : (details) {
                                    _dragDistance += details.delta.dx;
                                    if (_dragDistance >= 56 && !_drawerOpen) {
                                      _scaffoldKey.currentState?.openDrawer();
                                    }
                                  },
                            child: ThreadView(
                              chat: _chat,
                              onSettings: _chooseOrConfigure,
                              onBranch: (id, index) =>
                                  _duplicate(id, through: index),
                              onVersion: (id, index, version) => _saveEdit(
                                _chat.selectVersion(id, index, version),
                              ),
                              onRetry: _retry,
                            ),
                          ),
                  ),
                  _composer(wide),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _composerTools(bool wide) {
    final hidden = !wide && MediaQuery.viewInsetsOf(context).bottom > 0;
    Widget button(Widget child) =>
        wide ? child : SizedBox(width: 36, child: child);
    return Padding(
      padding: EdgeInsets.only(bottom: 3, right: wide ? 0 : 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(
            IconButton(
              tooltip: '添加附件',
              onPressed: _chat.loading || _picking ? null : _pick,
              icon: const Icon(Icons.add_rounded),
            ),
          ),
          TweenAnimationBuilder<double>(
            tween: Tween(end: hidden ? 0 : 1),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            builder: (context, factor, child) => factor == 0
                ? const SizedBox.shrink()
                : ClipRect(
                    child: Align(
                      widthFactor: factor,
                      alignment: Alignment.centerRight,
                      child: Opacity(opacity: factor, child: child),
                    ),
                  ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                button(
                  _SearchButton(
                    settings: _chat.settings,
                    onPressed: _chat.busy || _picking ? null : _toggleSearch,
                    onSettings: _chat.loading
                        ? null
                        : () => showSearchSettings(context, _chat),
                  ),
                ),
                if (wide) const SizedBox(width: 4),
                if (_chat.settings.capabilities.reasoning)
                  button(
                    IconButton(
                      tooltip: '思考设置',
                      isSelected: _chat.settings.useThinking,
                      icon: ThinkingIcon(enabled: _chat.settings.useThinking),
                      onPressed: _chat.busy || _picking ? null : _editThinking,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _composer(bool wide) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enterToSend = _chat.settings.preferences.enterToSend;
    return Padding(
      padding: EdgeInsets.fromLTRB(wide ? 20 : 14, 8, wide ? 20 : 14, 12),
      child: Column(
        children: [
          if (_attachments.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 112),
              child: SingleChildScrollView(
                child: AttachmentList(
                  attachments: _attachments,
                  onRemove: (index) =>
                      setState(() => _attachments.removeAt(index)),
                ),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              color: theme.brightness == Brightness.dark
                  ? scheme.surfaceContainer
                  : Colors.white,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: .55),
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x090C2219),
                  blurRadius: 14,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(5, 2, 5, 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _composerTools(wide),
                  Expanded(
                    child: TextField(
                      controller: _input,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 6,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      decoration: const InputDecoration(
                        hintText: '输入消息',
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: ValueListenableBuilder(
                      valueListenable: _input,
                      builder: (context, value, _) => MotionSwap(
                        child: _chat.generating
                            ? IconButton.filledTonal(
                                key: const ValueKey('stop'),
                                onPressed: _chat.stopping ? null : _chat.stop,
                                tooltip: '停止生成',
                                icon: const Icon(Icons.stop_rounded),
                              )
                            : IconButton.filled(
                                onPressed:
                                    _chat.busy ||
                                        _picking ||
                                        value.text.trim().isEmpty &&
                                            _attachments.isEmpty
                                    ? null
                                    : _send,
                                tooltip: !wide
                                    ? '发送'
                                    : enterToSend
                                    ? '发送（Enter）'
                                    : '发送（Ctrl + Enter）',
                                icon: const Icon(Icons.arrow_upward_rounded),
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (wide || _chat.generating && !_chat.generatingHere)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _chat.generating && !_chat.generatingHere
                    ? '另一段对话正在生成'
                    : enterToSend
                    ? 'Enter 发送 · Shift + Enter 换行'
                    : 'Ctrl + Enter 发送 · Enter 换行',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SearchButton extends StatelessWidget {
  const _SearchButton({
    required this.settings,
    required this.onPressed,
    required this.onSettings,
  });

  final ApiSettings settings;
  final VoidCallback? onPressed;
  final VoidCallback? onSettings;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = settings.hasSearchKey && settings.searchEnabled;
    final color = active ? scheme.primary : scheme.onSurfaceVariant;
    final action = active ? '关闭联网搜索' : '开启联网搜索';
    return IconButton(
      tooltip: !settings.hasSearchKey
          ? '配置联网搜索'
          : settings.isOffline
          ? '$action（离线模型不联网）'
          : action,
      isSelected: settings.hasSearchKey ? active : null,
      onPressed: onPressed,
      onLongPress: onSettings,
      style: IconButton.styleFrom(
        foregroundColor: color,
        disabledForegroundColor: color.withValues(alpha: .6),
        backgroundColor: active
            ? color.withValues(alpha: .10)
            : Colors.transparent,
        disabledBackgroundColor: active
            ? color.withValues(alpha: .06)
            : Colors.transparent,
        animationDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 160),
      ),
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(
            Icons.language_rounded,
            size: 21,
            semanticLabel: !settings.canSearch
                ? null
                : settings.canSearchImages
                ? '已开启网页和图片搜索'
                : '仅搜索网页',
          ),
          if (settings.canSearchImages)
            Positioned(
              right: -5,
              bottom: -4,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Icon(Icons.image_rounded, size: 14),
              ),
            ),
        ],
      ),
    );
  }
}
