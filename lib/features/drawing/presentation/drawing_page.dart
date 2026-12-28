import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chat/application/chat_controller.dart';
import '../../chat/domain/chat_models.dart';
import '../../chat/domain/model_client.dart';
import '../../chat/presentation/api_settings_page.dart';
import '../../chat/presentation/motion_swap.dart';
import '../drawing.dart';
import 'drawing_history_page.dart';

class DrawingPage extends StatefulWidget {
  const DrawingPage({super.key, required this.chat});

  final ChatController chat;

  @override
  State<DrawingPage> createState() => _DrawingPageState();
}

class _DrawingPageState extends State<DrawingPage> {
  final _prompt = TextEditingController();
  final _scroll = ScrollController();
  late final _focus = FocusNode(onKeyEvent: _onKey);
  ApiProfile? _selected;
  String _ratio = '1:1';
  String _quality = 'auto';
  ChatCancellation? _request;
  Drawing? _result;
  String? _error;

  bool get _busy => _request != null;
  Iterable<ApiProfile> get _models =>
      widget.chat.settings.profiles.where((p) => p.canDraw);
  ApiProfile? get _model =>
      _models
          .where(
            (p) =>
                p.name == _selected?.name &&
                p.model == _selected?.model &&
                p.baseUrl == _selected?.baseUrl,
          )
          .firstOrNull ??
      widget.chat.settings.drawingProfile ??
      _models.firstOrNull;

  @override
  void dispose() {
    _request?.stop();
    _prompt.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final composing = _prompt.value.composing;
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.enter ||
        !HardwareKeyboard.instance.isControlPressed ||
        composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    _generate();
    return KeyEventResult.handled;
  }

  Future<void> _chooseModel() async {
    _focus.unfocus();
    if (_models.isEmpty) return addDrawingModel(context, widget.chat);
    final selected = await showDialog<ApiProfile>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('选择画图模型'),
        children: [
          for (final model in _models)
            ListTile(
              title: Text(model.model),
              subtitle: Text(model.name),
              selected: model == _model,
              trailing: model == _model
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.pop(context, model),
            ),
        ],
      ),
    );
    if (mounted && selected != null) setState(() => _selected = selected);
  }

  Future<void> _history() async {
    _focus.unfocus();
    final drawing = await Navigator.of(context).push<Drawing>(
      MaterialPageRoute(
        builder: (_) => DrawingHistoryPage(
          service: widget.chat.drawing!,
          onDeleted: (id) {
            if (mounted && id == _result?.id) setState(() => _result = null);
          },
        ),
      ),
    );
    if (!mounted || drawing == null) return;
    _scroll.jumpTo(0);
    setState(() {
      _prompt.text = drawing.prompt;
      _ratio = drawing.aspectRatio;
      _quality = drawing.quality;
      _result = drawing;
      _error = null;
    });
  }

  Future<void> _generate() async {
    final prompt = _prompt.text.trim();
    final model = _model;
    final service = widget.chat.drawing;
    if (_busy || prompt.isEmpty || model == null || service == null) return;
    _focus.unfocus();
    final request = ChatCancellation();
    setState(() {
      _request = request;
      _error = null;
    });
    try {
      final drawing = await service.generate(
        model,
        prompt,
        request,
        aspectRatio: _ratio,
        quality: ApiProfile.isOpenRouterEndpoint(model.baseUrl)
            ? 'auto'
            : _quality,
      );
      if (mounted && !request.isStopped) _result = drawing;
    } on RequestStopped {
      // Keep the draft and any previously generated image.
    } catch (error) {
      if (!request.isStopped) {
        _error = switch (error) {
          ChatException(:final message) => message,
          TimeoutException() => '画图请求超时，请重试。',
          _ => '无法生成图片，请检查模型设置和网络后重试。',
        };
      }
    } finally {
      if (mounted) setState(() => _request = null);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.chat,
    builder: (context, _) {
      final model = _model;
      final service = widget.chat.drawing;
      final theme = Theme.of(context);
      final canConfigure = !_busy && !widget.chat.busy;
      return Scaffold(
        appBar: AppBar(
          title: const Text('画图模型'),
          actions: [
            IconButton(
              tooltip: '画图历史',
              onPressed: _busy || service == null ? null : _history,
              icon: const Icon(Icons.history_rounded),
            ),
            IconButton(
              tooltip: '模型设置',
              onPressed: canConfigure
                  ? () {
                      _focus.unfocus();
                      Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => ApiSettingsPage(chat: widget.chat),
                        ),
                      );
                    }
                  : null,
              icon: const Icon(Icons.settings_outlined),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: canConfigure ? _chooseModel : null,
                      icon: Icon(
                        model == null
                            ? Icons.add_rounded
                            : Icons.expand_more_rounded,
                      ),
                      iconAlignment: IconAlignment.end,
                      label: Text(
                        model?.model ?? '添加画图模型',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _prompt,
                    focusNode: _focus,
                    readOnly: _busy,
                    maxLength: 4000,
                    minLines: 4,
                    maxLines: 8,
                    decoration: const InputDecoration(
                      alignLabelWithHint: true,
                      labelText: '提示词',
                      hintText: '描述画面的主体、环境、光线和风格',
                    ),
                  ),
                  const SizedBox(height: 20),
                  _options(
                    '画面比例',
                    const {'1:1': '方形 1:1', '3:2': '横向 3:2', '2:3': '竖向 2:3'},
                    _ratio,
                    (v) => _ratio = v,
                  ),
                  if (model != null &&
                      !ApiProfile.isOpenRouterEndpoint(model.baseUrl)) ...[
                    const SizedBox(height: 12),
                    _options(
                      '画质',
                      const {
                        'auto': '自动',
                        'low': '低',
                        'medium': '中',
                        'high': '高',
                      },
                      _quality,
                      (v) => _quality = v,
                    ),
                  ],
                  const SizedBox(height: 18),
                  if (_request case final request?) ...[
                    const LinearProgressIndicator(semanticsLabel: '正在生成图片'),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: request.isStopped
                          ? null
                          : () => setState(request.stop),
                      child: Text(request.isStopped ? '正在停止…' : '停止生成'),
                    ),
                  ] else
                    ValueListenableBuilder(
                      valueListenable: _prompt,
                      builder: (_, value, _) => FilledButton.icon(
                        onPressed:
                            model != null &&
                                service != null &&
                                value.text.trim().isNotEmpty
                            ? _generate
                            : null,
                        icon: const Icon(Icons.auto_awesome_outlined),
                        label: const Text('生成图片'),
                      ),
                    ),
                  if (_error case final error?)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          error,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ),
                    ),
                  if (_result case final drawing?) ...[
                    const SizedBox(height: 20),
                    MotionSwap(
                      child: DrawingPreview(
                        key: ValueKey(drawing.id),
                        drawing: drawing,
                        service: service!,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _options(
    String label,
    Map<String, String> options,
    String current,
    ValueChanged<String> select,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 4),
      Wrap(
        spacing: 8,
        children: [
          for (final option in options.entries)
            ChoiceChip(
              label: Text(option.value),
              showCheckmark: false,
              selected: option.key == current,
              onSelected: _busy
                  ? null
                  : (_) => setState(() => select(option.key)),
            ),
        ],
      ),
    ],
  );
}
