import 'dart:async';

import 'package:flutter/gestures.dart';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../decision/presentation/decision_page.dart';
import '../../drawing/presentation/drawing_page.dart';
import '../../settings_controls.dart';
import '../application/chat_controller.dart';
import '../application/attachment_policy.dart';
import '../domain/chat_models.dart';
import '../domain/model_client.dart';
import 'api_settings_page.dart';
import 'attachments.dart';
import 'conversation_files.dart';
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

class _Draft {
  _Draft(FocusOnKeyEventCallback handler)
    : focus = FocusNode(onKeyEvent: handler) {
    focus.addListener(() {
      if (!focus.hasFocus) keyboardDismissed = false;
    });
  }
  final reading = ThreadReading();
  bool keyboardDismissed = false;
  final input = TextEditingController();
  final FocusNode focus;
  final attachments = <ChatAttachment>[];
  bool picking = false;

  void dispose() {
    focus.dispose();
    input.dispose();
  }
}

class _ChatPageState extends State<ChatPage> {
  final _drafts = <String?, _Draft>{};
  _Draft get _draft =>
      _drafts.putIfAbsent(_chat.selectedId, () => _Draft(_handleKey));
  TextEditingController get _input => _draft.input;
  FocusNode get _focus => _draft.focus;
  Timer? _stopGuard;
  bool _sidebarOpen = true;
  final _localKey = GlobalKey<ScaffoldState>();
  GlobalKey<ScaffoldState> get _scaffoldKey => widget.scaffoldKey ?? _localKey;
  final _bodyKey = GlobalKey();
  bool get _drawerOpen => _scaffoldKey.currentState?.isDrawerOpen ?? false;
  double _dragDistance = 0;
  bool _fromEdge = false;
  bool get _picking => _draft.picking;
  List<ChatAttachment> get _attachments => _draft.attachments;

  ChatController get _chat => widget.chat;

  bool _keyboardVisible = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Theme.of(context).platform != TargetPlatform.android) return;
    final visible = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (visible == _keyboardVisible) return;
    _keyboardVisible = visible;
    // Android Back can hide the IME without changing the input focus.
    final draft = _drafts[_chat.selectedId];
    if (draft != null) {
      draft.keyboardDismissed = !visible && draft.focus.hasFocus;
    }
  }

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
      _clearDrafts();
      unawaited(_branches.cancel());
      _branches = _chat.branchChanges.listen(_followBranches);
    }
  }

  void _followBranches(Map<String, String> redirects) {
    final old = {..._drafts};
    _drafts.clear();
    for (final entry in old.entries) {
      _drafts[redirects[entry.key] ?? entry.key] = entry.value;
    }
  }

  void _select(String? id) {
    if (id == _chat.selectedId) return;
    _focus.unfocus();
    _chat.select(id);
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (node != _focus ||
        event is! KeyDownEvent ||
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
    final draft = _draft;
    if (_chat.send(draft.input.text, attachments: [...draft.attachments])) {
      // The first send assigns a conversation ID. Keep the keyboard attached.
      if (_drafts[null] == draft) {
        _drafts.remove(null);
        _drafts[_chat.selectedId] = draft;
      }
      draft.input.clear();
      draft.attachments.clear();
      _stopGuard?.cancel();
      _stopGuard = Timer(const Duration(milliseconds: 300), () {
        setState(() => _stopGuard = null);
      });
    }
  }

  Future<void> _editThinking() async {
    final settings = _chat.settings;
    final levels = settings.thinkingLevels;
    var enabled = settings.useThinking;
    final initialIndex = levels.indexOf(
      settings.preferredLevel ?? ThinkingEffort.none,
    );
    var index = initialIndex;
    void save(BuildContext context) => Navigator.pop(
      context,
      settings.capabilities.copyWith(
        thinkingEnabled: enabled,
        effort: index < 0 ? null : levels[index],
      ),
    );
    final capabilities = await showDialog<ModelCapabilities>(
      useRootNavigator: false,
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => UnsavedChangesScope(
          dirty: enabled != settings.useThinking || index != initialIndex,
          title: '保存思考设置？',
          onSave: () => save(context),
          child: AlertDialog(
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
                    Text(
                      '思考级别 · ${levels[index].title}（${levels[index].label}）',
                    ),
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
                onPressed: () => Navigator.maybePop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => save(context),
                child: const Text('确定'),
              ),
            ],
          ),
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
    final draft = _draft;
    setState(() => draft.picking = true);
    try {
      final added = await pickAttachments(context, existing: draft.attachments);
      draft.attachments.addAll(added);
    } finally {
      if (mounted) setState(() => draft.picking = false);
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
      _draft.reading.startAtBottom = through != null;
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

  void _openWorkspace(Widget page) {
    FocusScope.of(context).unfocus();
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  Future<void> _rename(Conversation conversation) async {
    var title = conversation.title;
    final field = GlobalKey<FormFieldState<String>>();
    void save(BuildContext context) {
      if (field.currentState!.validate()) Navigator.pop(context, title);
    }

    final name = await showDialog<String>(
      useRootNavigator: false,
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => UnsavedChangesScope(
          dirty: title != conversation.title,
          autofocus: false,
          title: '保存对话标题？',
          message: '标题尚未保存，放弃后将保留原来的标题。',
          onSave: () => save(context),
          child: AlertDialog(
            scrollable: true,
            title: const Text('重命名对话'),
            content: TextFormField(
              key: field,
              autofocus: true,
              initialValue: conversation.title,
              decoration: const InputDecoration(labelText: '对话标题'),
              maxLength: 60,
              onChanged: (value) => update(() => title = value.trim()),
              validator: (_) => title.isEmpty ? '请输入对话标题' : null,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              onFieldSubmitted: (_) => save(context),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.maybePop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: title.isEmpty ? null : () => save(context),
                child: const Text('保存'),
              ),
            ],
          ),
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
    final deleted = await _chat.delete(conversation.id);
    if (!mounted) return;
    if (deleted) {
      _drafts.remove(conversation.id)?.dispose();
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('未能删除对话。')));
    }
  }

  void _clearDrafts() {
    _stopGuard?.cancel();
    _stopGuard = null;
    for (final draft in _drafts.values) {
      draft.dispose();
    }
    _drafts.clear();
  }

  @override
  void dispose() {
    unawaited(_branches.cancel());
    _clearDrafts();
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
                ? ColoredBox(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    child: const SizedBox.expand(),
                  )
                : ConversationSidebar(
                    chat: _chat,
                    onSelect: _select,
                    onSettings: _openSettings,
                    onDecision: () => _openWorkspace(DecisionPage(chat: _chat)),
                    onDrawing: () => _openWorkspace(DrawingPage(chat: _chat)),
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
                    child: ExcludeFocus(
                      excluding: !_sidebarOpen,
                      child: IgnorePointer(
                        ignoring: !_sidebarOpen,
                        child: SizedBox(width: 288, child: sidebar),
                      ),
                    ),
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
    final files = ConversationFiles.available(
      conversation,
      _chat.searchResults,
    );
    void openFiles() {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ConversationFiles(chat: _chat, id: conversation!.id),
        ),
      );
    }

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
            if (files)
              IconButton(
                tooltip: '对话文件',
                icon: const Icon(Icons.folder_open_rounded),
                onPressed: openFiles,
              ),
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
              child: LayoutBuilder(
                builder: (context, bounds) => Column(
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
                                  : (details) {
                                      _dragDistance = 0;
                                      _fromEdge =
                                          details.globalPosition.dx < 32;
                                    },
                              onHorizontalDragUpdate: wide
                                  ? null
                                  : (details) {
                                      _dragDistance += details.delta.dx;
                                      if (_dragDistance >= 56 && !_drawerOpen) {
                                        _dragDistance = double.negativeInfinity;
                                        if (files && !_fromEdge) {
                                          openFiles();
                                        } else {
                                          _scaffoldKey.currentState
                                              ?.openDrawer();
                                        }
                                      }
                                    },
                              child: ThreadView(
                                reading: _draft.reading,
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
                    _composer(wide, bounds.maxHeight),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _composerTools(bool wide) {
    final settings = _chat.settings;
    final pick = _chat.loading || _picking ? null : _pick;
    final blocked = _chat.busy || _picking;
    final search = blocked ? null : _toggleSearch;
    final configure = blocked ? null : () => showSearchSettings(context, _chat);
    final thinking = blocked || !settings.capabilities.reasoning
        ? null
        : _editThinking;
    Widget button(Widget child) =>
        wide ? child : SizedBox(width: 36, child: child);
    return ListenableBuilder(
      listenable: _focus,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(
            _SearchButton(
              settings: settings,
              onPressed: search,
              onSettings: configure,
            ),
          ),
          if (wide) const SizedBox(width: 4),
          button(
            IconButton(
              tooltip: settings.capabilities.reasoning
                  ? '思考设置'
                  : '深度思考 · 当前模型不支持',
              isSelected: settings.useThinking,
              icon: ThinkingIcon(enabled: settings.useThinking),
              onPressed: thinking,
            ),
          ),
        ],
      ),
      // Collapse on initial focus, before the keyboard starts moving.
      builder: (context, shortcuts) {
        // Desktop menus temporarily take primary focus for Tab and Esc.
        final compact =
            !_draft.keyboardDismissed &&
            (_focus.hasFocus || _focus.enclosingScope?.focusedChild == _focus);
        return Padding(
          padding: EdgeInsets.only(bottom: 3, right: wide ? 0 : 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              button(
                TextFieldTapRegion(
                  child: Builder(
                    builder: (anchor) => IconButton(
                      tooltip: compact ? '工具菜单' : '添加附件',
                      onPressed: !compact
                          ? pick
                          : () => _showTools(
                              anchor,
                              settings: settings,
                              pick: pick,
                              search: search,
                              configure: configure,
                              thinking: thinking,
                            ),
                      icon: MotionSwap(
                        size: MotionSize.icon,
                        child: Icon(
                          compact
                              ? Icons.add_rounded
                              : Icons.attach_file_rounded,
                          key: ValueKey(compact),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              TweenAnimationBuilder<double>(
                tween: Tween(end: compact ? 0 : 1),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                builder: (context, factor, child) => factor == 0
                    ? const SizedBox.shrink()
                    : ClipRect(
                        child: Align(
                          widthFactor: factor,
                          alignment: Alignment.centerLeft,
                          child: Opacity(opacity: factor, child: child),
                        ),
                      ),
                child: ExcludeFocus(
                  excluding: compact,
                  child: IgnorePointer(ignoring: compact, child: shortcuts),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _sendButton(bool wide, bool enterToSend) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder(
      valueListenable: _input,
      builder: (context, value, _) {
        final stop = _chat.generatingHere;
        final guarded = stop && _stopGuard != null;
        final canSend =
            !_chat.busy &&
            !_picking &&
            (value.text.trim().isNotEmpty || _attachments.isNotEmpty);
        return IconButton.filled(
          tooltip: stop
              ? '停止生成'
              : !wide
              ? '发送'
              : enterToSend
              ? '发送（Enter）'
              : '发送（Ctrl + Enter）',
          onPressed: stop
              ? (_chat.stopping || guarded ? null : _chat.stop)
              : (canSend ? _send : null),
          style: IconButton.styleFrom(
            animationDuration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 150),
            backgroundColor: stop ? scheme.secondaryContainer : null,
            foregroundColor: stop ? scheme.onSecondaryContainer : null,
            disabledBackgroundColor: guarded ? scheme.secondaryContainer : null,
            disabledForegroundColor: guarded
                ? scheme.onSecondaryContainer
                : null,
          ),
          icon: MotionSwap(
            size: MotionSize.icon,
            child: Icon(
              stop ? Icons.stop_rounded : Icons.arrow_upward_rounded,
              key: ValueKey(stop),
            ),
          ),
        );
      },
    );
  }

  Widget _composer(bool wide, double height) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enterToSend = _chat.settings.preferences.enterToSend;
    final backgroundId = _chat.generatingHere ? null : _chat.generatingId;
    final compact = height < 250;
    // Leave some conversation visible above the IME. TextField scrolls its
    // own contents once this budget is reached, including at large font sizes.
    final filesHeight = _attachments.isEmpty
        ? 0.0
        : (height * .24).clamp(42.0, 112.0);
    final lineHeight =
        MediaQuery.textScalerOf(context)
            .scale(theme.textTheme.bodyLarge?.fontSize ?? 16) *
        1.5;
    final available =
        height * .70 - filesHeight - (backgroundId == null ? 0 : 48);
    // A single-line TextField filters newlines out of an existing draft.
    final lines = ((available - 32) / lineHeight).floor().clamp(2, 6);
    return ConstrainedBox(
      key: ObjectKey(_draft),
      constraints: BoxConstraints(maxHeight: height),
      child: SingleChildScrollView(
        primary: false,
        reverse: true,
        child: Padding(
          padding: EdgeInsets.fromLTRB(wide ? 20 : 14, 8, wide ? 20 : 14, 12),
          child: Column(
            children: [
              if (_attachments.isNotEmpty)
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: filesHeight),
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
                          maxLines: lines,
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
                        child: _sendButton(wide, enterToSend),
                      ),
                    ],
                  ),
                ),
              ),
              if (backgroundId != null)
                TextButton.icon(
                  onPressed: () => _select(backgroundId),
                  icon: const Icon(Icons.arrow_back_rounded, size: 16),
                  label: const Text('另一段对话正在生成，点击前往'),
                )
              else if (wide && !compact)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    enterToSend
                        ? 'Enter 发送 · Shift + Enter 换行'
                        : 'Ctrl + Enter 发送 · Enter 换行',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

const _searchHint = '右键或长按打开设置';

String _searchStatus(ApiSettings settings) {
  if (!settings.hasSearchKey) return '配置 Tavily 后使用';
  if (settings.isOffline) return '离线模型不联网';
  if (!settings.searchEnabled) return '已关闭，点按开启';
  return settings.imageSearchEnabled ? '已开启网页和图片搜索' : '仅搜索网页';
}

String _thinkingStatus(ApiSettings settings) {
  if (!settings.capabilities.reasoning) return '当前模型不支持';
  if (!settings.useThinking) return '已关闭，点按设置';
  final level = settings.thinkingLevel;
  return level == null ? '已开启' : '已开启 · ${level.label}';
}

Future<void> _showTools(
  BuildContext anchor, {
  required ApiSettings settings,
  required VoidCallback? pick,
  required VoidCallback? search,
  required VoidCallback? configure,
  required VoidCallback? thinking,
}) async {
  final button = anchor.findRenderObject()! as RenderBox;
  final position = button.localToGlobal(Offset.zero);
  final screen = MediaQuery.of(Navigator.of(anchor).context);
  final bottomGap =
      screen.size.height - screen.viewInsets.bottom - position.dy + 8;
  final windows = Theme.of(anchor).platform == TargetPlatform.windows;
  final action = await showDialog<VoidCallback>(
    context: anchor,
    useRootNavigator: false,
    // Preserve the Android IME. Windows needs focus for keyboard navigation.
    requestFocus: windows,
    useSafeArea: false,
    barrierColor: Colors.transparent,
    animationStyle: MediaQuery.disableAnimationsOf(anchor)
        ? AnimationStyle.noAnimation
        : const AnimationStyle(duration: Duration(milliseconds: 140)),
    builder: (context) {
      const menuWidth = 280.0;
      final screenWidth = MediaQuery.sizeOf(context).width;
      final left = (screenWidth - menuWidth - 8).clamp(8.0, position.dx);
      VoidCallback? choose(VoidCallback? action) =>
          action == null ? null : () => Navigator.pop(context, action);
      final openSettings = choose(configure);
      return Dialog(
        alignment: Alignment.bottomLeft,
        insetAnimationDuration: Duration.zero,
        insetPadding: EdgeInsets.fromLTRB(
          left,
          MediaQuery.paddingOf(context).top + 8,
          8,
          bottomGap,
        ),
        constraints: const BoxConstraints(maxWidth: menuWidth),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        clipBehavior: Clip.antiAlias,
        elevation: 6,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.attach_file_rounded),
                title: const Text('添加附件'),
                subtitle: const Text('图片、PDF、文本或代码'),
                enabled: pick != null,
                onTap: choose(pick),
              ),
              GestureDetector(
                onSecondaryTap: windows ? openSettings : null,
                child: ListTile(
                  leading: const Icon(Icons.language_rounded),
                  title: const Text('联网搜索'),
                  subtitle: Text(_searchStatus(settings)),
                  selected: settings.hasSearchKey && settings.searchEnabled,
                  enabled: search != null,
                  onTap: choose(search),
                  onLongPress: openSettings,
                  trailing: IconButton(
                    tooltip: windows ? '联网搜索设置 · $_searchHint' : '联网搜索设置',
                    icon: const Icon(Icons.settings_outlined, size: 20),
                    onPressed: openSettings,
                  ),
                ),
              ),
              ListTile(
                leading: ThinkingIcon(enabled: settings.useThinking),
                title: const Text('深度思考'),
                subtitle: Text(_thinkingStatus(settings)),
                selected: settings.useThinking,
                enabled: thinking != null,
                onTap: choose(thinking),
              ),
            ],
          ),
        ),
      );
    },
  );
  if (anchor.mounted) action?.call();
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
    final windows = Theme.of(context).platform == TargetPlatform.windows;
    final label = !settings.hasSearchKey
        ? '配置联网搜索'
        : settings.isOffline
        ? '$action（离线模型不联网）'
        : action;
    return GestureDetector(
      onSecondaryTap: windows ? onSettings : null,
      child: IconButton(
        tooltip: windows ? '$label · $_searchHint' : label,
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
      ),
    );
  }
}
