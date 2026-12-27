import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../chat/application/chat_controller.dart';
import '../../chat/domain/chat_models.dart';
import '../../chat/domain/model_client.dart';
import '../../chat/presentation/api_settings_page.dart';
import '../../chat/presentation/attachments.dart';
import '../data/local_decision_store.dart';
import '../data/openrouter_decision_client.dart';
import '../domain/decision.dart';
import 'decision_details.dart';
import 'decision_history_page.dart';
import 'decision_widgets.dart';

class DecisionPage extends StatefulWidget {
  const DecisionPage({
    super.key,
    required this.chat,
    this.store = const LocalDecisionStore(),
    this.client = const OpenRouterDecisionClient(),
  });

  final ChatController chat;
  final DecisionStore store;
  final DecisionClient client;

  @override
  State<DecisionPage> createState() => _DecisionPageState();
}

class _DecisionPageState extends State<DecisionPage> {
  final _scroll = ScrollController();
  DecisionDraft _draft = const DecisionDraft();
  DecisionOutcome? _outcome;
  String? _error;
  bool _optionsOpen = true;
  bool _sending = false;
  bool _picking = false;
  int _editorVersion = 0;
  ApiProfile? _selected;

  Iterable<ApiProfile> get _models =>
      widget.chat.settings.profiles.where((model) => model.canDecide);
  ApiProfile? get _model =>
      _models.where((model) {
        final selected = _selected;
        return selected != null &&
            model.name == selected.name &&
            model.baseUrl == selected.baseUrl &&
            model.model == selected.model &&
            model.apiKey == selected.apiKey;
      }).firstOrNull ??
      _models.firstOrNull;

  bool get _locked => _sending || _picking;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _edit(DecisionDraft draft) => setState(() {
    _draft = draft;
    _outcome = null;
  });

  void _changeMode(DecisionMode mode) {
    if (_locked || mode == _draft.mode) return;
    setState(() {
      _draft = _draft.copyWith(mode: mode);
      _optionsOpen = true;
      _outcome = null;
    });
  }

  Future<void> _photos() async {
    if (_locked || _model?.capabilities.decisionImageInput == false) return;
    setState(() => _picking = true);
    try {
      final added = await pickAttachments(
        context,
        existing: _draft.photos,
        imagesOnly: true,
        limit: maxDecisionPhotos,
      );
      if (mounted && added.isNotEmpty) {
        _edit(_draft.copyWith(photos: [..._draft.photos, ...added]));
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _openSettings() async {
    FocusScope.of(context).unfocus();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => ApiSettingsPage(chat: widget.chat)),
    );
  }

  Future<void> _chooseModel() async {
    final models = _models.toList();
    FocusScope.of(context).unfocus();
    if (models.isEmpty) return addDecisionModel(context, widget.chat);
    final current = _model;
    final selected = await showDialog<ApiProfile>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('选择决策模型'),
        children: [
          for (final model in models)
            ListTile(
              title: Text(model.model),
              subtitle: Text(
                '${model.name} · ${decisionImageInputLabel(model.capabilities.decisionImageInput)}',
              ),
              selected: model == current,
              trailing: model == current
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () => Navigator.pop(context, model),
            ),
        ],
      ),
    );
    if (mounted && selected != null) setState(() => _selected = selected);
  }

  Future<void> _send() async {
    if (_locked) return;
    final profile = _model;
    if (profile == null) return _openSettings();
    FocusScope.of(context).unfocus();
    final draft = _draft;
    setState(() {
      _error = null;
      _sending = true;
    });
    try {
      final outcome = await widget.client.decide(draft, profile);
      if (mounted) {
        setState(() {
          _outcome = outcome;
          _optionsOpen = false;
        });
      }
      try {
        await widget.store.save(draft, outcome);
      } catch (_) {
        if (mounted) setState(() => _error = '决策已完成，但未能保存到历史记录。');
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _outcome = null;
        _error = switch (error) {
          ChatException(:final message) => message,
          TimeoutException() => 'OpenRouter 决策请求超时，请重试。',
          _ => '无法连接 OpenRouter，请检查网络后重试。',
        };
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _openHistory() async {
    FocusScope.of(context).unfocus();
    final record = await Navigator.of(context).push<DecisionRecord>(
      MaterialPageRoute(
        builder: (_) => DecisionHistoryPage(store: widget.store),
      ),
    );
    if (!mounted || record == null) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _editorVersion++;
      _draft = record.draft;
      _outcome = record.outcome;
      _optionsOpen = true;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.chat,
    builder: (context, _) {
      final theme = Theme.of(context);
      final labels = _draft.labels;
      final score = _draft.mode == DecisionMode.score;
      final model = _model;
      final acceptsImages = model?.capabilities.decisionImageInput != false;
      final duplicates =
          _draft.mode != DecisionMode.yesno &&
          labels.toSet().length != labels.length;
      final canSend =
          !_locked &&
          _draft.question.trim().isNotEmpty &&
          labels.length >= 2 &&
          !duplicates &&
          (acceptsImages || _draft.photos.isEmpty);
      return Scaffold(
        appBar: AppBar(
          title: const Text('决策模型'),
          actions: [
            IconButton(
              tooltip: '决策历史',
              onPressed: _locked ? null : _openHistory,
              icon: const Icon(Icons.history_rounded),
            ),
            IconButton(
              tooltip: '模型设置',
              onPressed: _locked || widget.chat.busy ? null : _openSettings,
              icon: const Icon(Icons.settings_outlined),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                key: ValueKey(_editorVersion),
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _locked || widget.chat.busy
                          ? null
                          : _chooseModel,
                      icon: Icon(
                        model == null
                            ? Icons.add_rounded
                            : Icons.expand_more_rounded,
                      ),
                      iconAlignment: IconAlignment.end,
                      label: Text(
                        model?.model ?? '添加决策模型',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  _field(
                    label: '情景',
                    hint: '描述你当前的情况（可选）',
                    value: _draft.situation,
                    lines: 3,
                    onChanged: (value) =>
                        _edit(_draft.copyWith(situation: value)),
                  ),
                  const SizedBox(height: 10),
                  _photoRow(acceptsImages),
                  if (!acceptsImages)
                    Text(
                      _draft.photos.isEmpty
                          ? '此模型不支持图片输入。'
                          : '此模型不支持图片输入。请切换模型或移除图片后发送。',
                      style: theme.textTheme.bodySmall,
                    ),
                  const SizedBox(height: 18),
                  _field(
                    label: '问题',
                    hint: '你想问什么？',
                    value: _draft.question,
                    lines: 3,
                    onChanged: (value) =>
                        _edit(_draft.copyWith(question: value)),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Text('模式', style: theme.textTheme.titleSmall),
                      IconButton(
                        tooltip: '决策模式说明',
                        onPressed: () => showDecisionModeHelp(context),
                        icon: const Icon(Icons.help_outline_rounded, size: 20),
                      ),
                    ],
                  ),
                  _modePicker(),
                  const SizedBox(height: 8),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(score ? '评分等级（从低到高）' : '选项'),
                    subtitle: score && _optionsOpen
                        ? const Text('按列表顺序从 0 分开始计分，跳过空白等级。')
                        : _optionsOpen
                        ? null
                        : Text(
                            labels.join(' / '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                    trailing: Icon(
                      _optionsOpen
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                    ),
                    onTap: _locked
                        ? null
                        : () => setState(() => _optionsOpen = !_optionsOpen),
                  ),
                  if (_optionsOpen) _options(),
                  if (duplicates)
                    Text(
                      score ? '评分等级不能重复。' : '选项不能重复。',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: canSend ? _send : null,
                    child: _sending
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              semanticsLabel: '正在决策',
                            ),
                          )
                        : const Text('发送'),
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
                  if (_outcome case final outcome?) ...[
                    const SizedBox(height: 20),
                    Text('决策结果', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    DecisionResults(_draft, outcome),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _modePicker() => LayoutBuilder(
    builder: (context, constraints) => GestureDetector(
      onHorizontalDragUpdate: _locked
          ? null
          : (details) {
              final modes = DecisionMode.values;
              final index =
                  (details.localPosition.dx /
                          constraints.maxWidth *
                          modes.length)
                      .floor();
              _changeMode(modes[index.clamp(0, modes.length - 1)]);
            },
      child: SegmentedButton<DecisionMode>(
        expandedInsets: EdgeInsets.zero,
        showSelectedIcon: false,
        segments: [
          for (final mode in DecisionMode.values)
            ButtonSegment(value: mode, label: Text(mode.label)),
        ],
        selected: {_draft.mode},
        onSelectionChanged: _locked
            ? null
            : (selection) => _changeMode(selection.single),
      ),
    ),
  );

  Widget _photoRow(bool acceptsImages) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final (index, photo) in _draft.photos.indexed)
        Stack(
          alignment: Alignment.topRight,
          children: [
            DecisionPhotoPreview(photo, size: 72),
            IconButton.filledTonal(
              tooltip: '移除图片 ${index + 1}',
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              onPressed: _locked
                  ? null
                  : () => _edit(
                      _draft.copyWith(
                        photos: [..._draft.photos]..removeAt(index),
                      ),
                    ),
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      if (_draft.photos.length < maxDecisionPhotos)
        OutlinedButton.icon(
          onPressed: _locked || !acceptsImages ? null : _photos,
          icon: const Icon(Icons.add_photo_alternate_outlined),
          label: Text('加图片（${_draft.photos.length}/$maxDecisionPhotos）'),
        ),
    ],
  );

  Widget _options() {
    if (_draft.mode == DecisionMode.yesno) {
      return Row(
        key: const ValueKey(DecisionMode.yesno),
        children: [
          Expanded(
            child: _field(
              label: '肯定选项',
              hint: 'yes',
              value: _draft.yes,
              onChanged: (value) => _edit(_draft.copyWith(yes: value)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              label: '否定选项',
              hint: 'no',
              value: _draft.no,
              onChanged: (value) => _edit(_draft.copyWith(no: value)),
            ),
          ),
        ],
      );
    }
    final items = _draft.items;
    final multi = _draft.mode == DecisionMode.multi;
    final score = _draft.mode == DecisionMode.score;
    final itemLabel = score ? '等级' : '选项';
    final scores = score
        ? {
            for (final (points, item) in _draft.namedItems.indexed)
              item.id: points,
          }
        : const <int, int>{};
    final lastNamedIndex = items.lastIndexWhere(
      (item) => scores.containsKey(item.id),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, item) in items.indexed)
          Card.outlined(
            key: ValueKey(item.id),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (score) ...[
                    Text(switch (scores[item.id]) {
                      final points? => '$points 分',
                      null when index > lastNamedIndex =>
                        '${scores.length + index - lastNamedIndex - 1} 分',
                      null => '未计分',
                    }, style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 6),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: _field(
                          label: '$itemLabel ${index + 1} 名称',
                          value: item.label,
                          onChanged: (value) => _editItem(index, (
                            id: item.id,
                            label: value,
                            when: item.when,
                            whenNot: item.whenNot,
                          )),
                        ),
                      ),
                      if (score && index > 0)
                        IconButton(
                          tooltip: '上移$itemLabel ${index + 1}',
                          onPressed: _locked
                              ? null
                              : () {
                                  final reordered = [...items]
                                    ..removeAt(index)
                                    ..insert(index - 1, item);
                                  _edit(_draft.copyWith(items: reordered));
                                },
                          icon: const Icon(Icons.arrow_upward_rounded),
                        ),
                      if (items.length > 2)
                        IconButton(
                          tooltip: '移除$itemLabel ${index + 1}',
                          onPressed: _locked
                              ? null
                              : () => _edit(
                                  _draft.copyWith(
                                    items: [...items]..removeAt(index),
                                  ),
                                ),
                          icon: const Icon(Icons.remove_circle_outline_rounded),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _field(
                    label: switch (_draft.mode) {
                      DecisionMode.multi => '适用条件（可选）',
                      DecisionMode.score => '等级说明（可选）',
                      _ => '选择理由（可选）',
                    },
                    value: item.when,
                    onChanged: (value) => _editItem(index, (
                      id: item.id,
                      label: item.label,
                      when: value,
                      whenNot: item.whenNot,
                    )),
                  ),
                  if (multi) ...[
                    const SizedBox(height: 8),
                    _field(
                      label: '不适用条件（可选）',
                      value: item.whenNot,
                      onChanged: (value) => _editItem(index, (
                        id: item.id,
                        label: item.label,
                        when: item.when,
                        whenNot: value,
                      )),
                    ),
                  ],
                ],
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _locked
                ? null
                : () => _edit(
                    _draft.copyWith(
                      items: [
                        ...items,
                        (
                          id:
                              items.fold<int>(
                                0,
                                (highest, item) => math.max(highest, item.id),
                              ) +
                              1,
                          label: '',
                          when: '',
                          whenNot: '',
                        ),
                      ],
                    ),
                  ),
            icon: const Icon(Icons.add_rounded),
            label: Text('添加$itemLabel'),
          ),
        ),
      ],
    );
  }

  void _editItem(int index, DecisionOption item) =>
      _edit(_draft.copyWith(items: [..._draft.items]..[index] = item));

  Widget _field({
    required String label,
    required String value,
    required ValueChanged<String> onChanged,
    String? hint,
    int lines = 1,
  }) => TextFormField(
    initialValue: value,
    enabled: !_locked,
    minLines: lines,
    maxLines: lines == 1 ? 1 : 6,
    decoration: InputDecoration(labelText: label, hintText: hint),
    onChanged: onChanged,
  );
}
