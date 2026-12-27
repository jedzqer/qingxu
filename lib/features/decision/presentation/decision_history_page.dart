// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../domain/decision.dart';
import 'decision_widgets.dart';

class DecisionHistoryPage extends StatefulWidget {
  const DecisionHistoryPage({super.key, required this.store});

  final DecisionStore store;

  @override
  State<DecisionHistoryPage> createState() => _DecisionHistoryPageState();
}

class _DecisionHistoryPageState extends State<DecisionHistoryPage> {
  late var _records = widget.store.list();
  bool _clearing = false;

  void _reload() => setState(() => _records = widget.store.list());

  Future<void> _open(DecisionSummary summary) async {
    final record = await Navigator.of(context).push<DecisionRecord>(
      MaterialPageRoute(
        builder: (_) =>
            _DecisionDetailPage(store: widget.store, id: summary.id),
      ),
    );
    if (!mounted) return;
    if (record != null) {
      Navigator.pop(context, record);
    } else {
      _reload();
    }
  }

  Future<void> _clear() async {
    if (!await _confirm(context, '清空决策历史？', '全部历史记录和其中的图片都会被删除。', '清空') ||
        !mounted) {
      return;
    }
    setState(() => _clearing = true);
    try {
      await widget.store.clear();
      if (mounted) _reload();
    } catch (_) {
      if (mounted) _notice(context, '无法清空全部历史，请重试。');
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<DecisionSummary>>(
    future: _records,
    builder: (context, snapshot) {
      final entries = snapshot.data ?? const [];
      final loading = snapshot.connectionState != ConnectionState.done;
      return PopScope(
        canPop: !_clearing,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('决策历史'),
            actions: [
              if (!loading && entries.isNotEmpty)
                TextButton(
                  onPressed: _clearing ? null : _clear,
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  child: Text(_clearing ? '正在清空…' : '清空历史'),
                ),
            ],
          ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: switch ((loading, snapshot.hasError, entries.isEmpty)) {
                  (true, _, _) => const CircularProgressIndicator(
                    semanticsLabel: '正在读取决策历史',
                  ),
                  (_, true, _) => TextButton.icon(
                    onPressed: _reload,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('无法读取决策历史，点击重试'),
                  ),
                  (_, _, true) => const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '暂无决策历史。完成一次决策后，记录会显示在这里。',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  _ => ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    itemCount: entries.length,
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      return Card.outlined(
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          title: Text(
                            entry.question.trim(),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            _metadata(context, entry, includePhotoCount: true),
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: _clearing ? null : () => _open(entry),
                        ),
                      );
                    },
                  ),
                },
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _DecisionDetailPage extends StatefulWidget {
  const _DecisionDetailPage({required this.store, required this.id});

  final DecisionStore store;
  final int id;

  @override
  State<_DecisionDetailPage> createState() => _DecisionDetailPageState();
}

class _DecisionDetailPageState extends State<_DecisionDetailPage> {
  late var _record = widget.store.read(widget.id);
  bool _deleting = false;

  Future<void> _delete() async {
    if (!await _confirm(context, '删除这次决策？', '这条记录和其中的图片都会被删除。', '删除') ||
        !mounted) {
      return;
    }
    setState(() => _deleting = true);
    try {
      await widget.store.delete(widget.id);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _deleting = false);
      _notice(context, '无法删除这条记录，请重试。');
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_deleting,
    child: Scaffold(
      appBar: AppBar(title: const Text('决策详情')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: FutureBuilder<DecisionRecord?>(
              future: _record,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const CircularProgressIndicator(
                    semanticsLabel: '正在读取决策记录',
                  );
                }
                if (snapshot.hasError) {
                  return TextButton(
                    onPressed: () =>
                        setState(() => _record = widget.store.read(widget.id)),
                    child: const Text('无法读取决策记录，点击重试'),
                  );
                }
                final record = snapshot.data;
                return record == null
                    ? const Text('这条决策记录已不存在。')
                    : _details(record);
              },
            ),
          ),
        ),
      ),
    ),
  );

  Widget _details(DecisionRecord record) {
    final draft = record.draft;
    final theme = Theme.of(context);
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 8),
      child: Text(text, style: theme.textTheme.titleMedium),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      children: [
        Text(draft.question.trim(), style: theme.textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text(
          _metadata(context, record.summary),
          style: theme.textTheme.bodySmall,
        ),
        heading('决策结果'),
        DecisionResults(draft, record.outcome),
        if (draft.situation.trim().isNotEmpty) ...[
          heading('情景'),
          SelectableText(draft.situation),
        ],
        if (draft.photos.isNotEmpty) ...[
          heading('图片'),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final photo in draft.photos)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: DecisionPhotoPreview(photo, size: 176),
                  ),
              ],
            ),
          ),
        ],
        if (draft.mode != DecisionMode.yesno) ...[
          heading(draft.mode == DecisionMode.score ? '评分等级（从低到高）' : '选项'),
          for (final item in draft.namedItems)
            Card.outlined(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(item.label, style: theme.textTheme.titleSmall),
                    if (item.when.trim().isNotEmpty)
                      Text(
                        '${switch (draft.mode) {
                          DecisionMode.multi => '适用条件',
                          DecisionMode.score => '等级说明',
                          _ => '选择理由',
                        }}：${item.when}',
                      ),
                    if (draft.mode == DecisionMode.multi &&
                        item.whenNot.trim().isNotEmpty)
                      Text('不适用条件：${item.whenNot}'),
                  ],
                ),
              ),
            ),
        ],
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _deleting ? null : () => Navigator.pop(context, record),
          child: const Text('恢复到编辑页'),
        ),
        TextButton(
          onPressed: _deleting ? null : _delete,
          style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
          child: Text(_deleting ? '正在删除…' : '删除这条记录'),
        ),
      ],
    );
  }
}

String _metadata(
  BuildContext context,
  DecisionSummary entry, {
  bool includePhotoCount = false,
}) {
  final localizations = MaterialLocalizations.of(context);
  return [
    entry.mode.label,
    '${localizations.formatCompactDate(entry.createdAt)} ${TimeOfDay.fromDateTime(entry.createdAt).format(context)}',
    if (includePhotoCount && entry.photoCount > 0) '${entry.photoCount} 张图片',
  ].join(' · ');
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String message,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

void _notice(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
