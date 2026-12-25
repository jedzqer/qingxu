// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/chat_controller.dart';
import '../domain/chat_models.dart';
import 'api_settings_page.dart';
import 'conversation_sidebar.dart';
import 'import_history_dialog.dart';
import 'motion_swap.dart';
import 'settings_page.dart';
import 'thread_view.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.chat, this.pickBackup});

  final ChatController chat;
  final BackupPicker? pickBackup;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  late final _focus = FocusNode(onKeyEvent: _handleKey);
  final _drafts = <String?, String>{};

  ChatController get _chat => widget.chat;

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
    if (_chat.busy || _input.text.trim().isEmpty) return;
    if (!_chat.settings.isConfigured) {
      _openModelSettings();
      return;
    }
    final previousId = _chat.selectedId;
    if (_chat.send(_input.text)) {
      _drafts.remove(previousId);
      _input.clear();
    }
  }

  void _openModelSettings() => _open(ApiSettingsPage(chat: _chat));

  void _open(Widget page) {
    if (_chat.busy) return;
    FocusScope.of(context).unfocus();
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  Future<void> _rename(Conversation conversation) async {
    var title = conversation.title;
    final name = await showDialog<String>(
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
    await _saveEdit(_chat.rename(conversation.id, name));
  }

  Future<void> _saveEdit(Future<bool> result) async {
    if (await result || !mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('未能保存对话更改。')));
  }

  Future<void> _delete(Conversation conversation) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除对话？'),
        content: Text('「${conversation.title}」会从这台设备删除。'),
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
    final wasSelected = _chat.selectedId == conversation.id;
    final deleted = await _chat.delete(conversation.id);
    if (!mounted) return;
    if (deleted) {
      _drafts.remove(conversation.id);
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
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _chat,
      builder: (context, _) {
        if (_chat.loading) {
          return const Scaffold(
            body: Center(
              child: CircularProgressIndicator(semanticsLabel: '正在读取本地数据'),
            ),
          );
        }
        if (_chat.loadFailed) {
          return Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('未能读取本地数据。'),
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
            final sidebar = ConversationSidebar(
              chat: _chat,
              onSelect: _select,
              onSettings: () => _open(
                SettingsPage(chat: _chat, pickBackup: widget.pickBackup),
              ),
              dismissOnSelect: !wide,
            );
            final page = _scaffold(wide: wide, sidebar: sidebar);
            if (!wide) return page;
            return Scaffold(
              body: Row(
                children: [
                  SizedBox(width: 264, child: sidebar),
                  const VerticalDivider(width: 1, thickness: 1),
                  Expanded(child: page),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _scaffold({required bool wide, required Widget sidebar}) {
    final conversation = _chat.selected;
    final configured = _chat.settings.isConfigured;
    return Scaffold(
      drawer: wide ? null : Drawer(child: sidebar),
      appBar: AppBar(
        automaticallyImplyLeading: !wide,
        title: Text(
          conversation?.title ?? (wide ? '新对话' : '轻叙'),
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontSize: 17, fontWeight: FontWeight.w600),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (wide && configured)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 188),
              child: TextButton.icon(
                onPressed: _chat.busy ? null : _openModelSettings,
                icon: const Icon(Icons.circle, size: 8),
                label: Text(
                  _chat.settings.model,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          if (!wide || !configured)
            IconButton(
              tooltip: '模型设置',
              onPressed: _chat.busy ? null : _openModelSettings,
              icon: const Icon(Icons.tune_rounded),
            ),
          if (conversation != null)
            PopupMenuButton<String>(
              tooltip: '对话选项',
              enabled: !_chat.busy,
              onSelected: (action) {
                switch (action) {
                  case 'rename':
                    _rename(conversation);
                  case 'pin':
                    _saveEdit(_chat.togglePin(conversation.id));
                  case 'delete':
                    _delete(conversation);
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'rename', child: Text('重命名')),
                PopupMenuItem(
                  value: 'pin',
                  child: Text(conversation.pinned ? '取消置顶' : '置顶对话'),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(value: 'delete', child: Text('删除对话')),
              ],
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                Expanded(
                  child: ThreadView(
                    chat: _chat,
                    onSettings: _openModelSettings,
                    onPrompt: (prompt) {
                      _input.value = TextEditingValue(
                        text: prompt,
                        selection: TextSelection.collapsed(
                          offset: prompt.length,
                        ),
                      );
                      _focus.requestFocus();
                    },
                    onRetry: _chat.retry,
                  ),
                ),
                _composer(wide),
              ],
            ),
          ),
        ),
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
              padding: const EdgeInsets.fromLTRB(20, 2, 5, 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 6,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      decoration: const InputDecoration(
                        hintText: '给轻叙发消息',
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
                                    _chat.busy || value.text.trim().isEmpty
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
