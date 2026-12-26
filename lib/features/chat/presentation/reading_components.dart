// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../domain/reply_content.dart';
import 'motion_swap.dart';

class ReadingSection extends StatelessWidget {
  const ReadingSection({
    super.key,
    required this.blocks,
    required this.markdown,
    this.liveMarkdown,
  });

  final List<ReadingBlock> blocks;
  final Widget Function(String) markdown;
  final Widget Function(String)? liveMarkdown;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final framed =
        blocks.length > 1 ||
        blocks.first is NoticeBlock ||
        blocks.first is MetricsBlock;
    // Keep the inset and widget tree stable as the next item streams in.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: framed ? scheme.primary.withValues(alpha: .055) : null,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, block) in blocks.indexed) ...[
              if (index > 0) Divider(height: 28, color: scheme.outlineVariant),
              _component(index, block),
            ],
          ],
        ),
      ),
    );
  }

  Widget _component(int index, ReadingBlock block) {
    Widget titled(Widget child) => SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [if (block.title.isNotEmpty) _Heading(block.title), child],
      ),
    );
    return switch (block) {
      DetailsBlock() => _Details(
        key: ValueKey((index, block.title, block.content)),
        title: block.title,
        child: markdown(block.content),
      ),
      NoticeBlock() => _Notice(
        block: block,
        child: index == blocks.length - 1 && liveMarkdown != null
            ? liveMarkdown!(block.content)
            : markdown(block.content),
      ),
      MetricsBlock() => titled(_Metrics(block)),
    };
  }
}

const _title = TextStyle(
  fontSize: 17,
  height: 1.45,
  fontWeight: FontWeight.w600,
);

double _titleCenter(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(_title.fontSize!) *
    _title.height! /
    2;

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(
      text,
      style: _title.copyWith(fontSize: 18, fontWeight: FontWeight.w700),
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.block, required this.child});
  final NoticeBlock block;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final (icon, label) = switch (block.level) {
      'tip' => (Icons.tips_and_updates_outlined, '建议'),
      'caution' => (Icons.report_outlined, '注意风险'),
      'important' => (Icons.lightbulb_outline_rounded, '重要提示'),
      'warning' => (Icons.warning_amber_rounded, '警告'),
      'success' => (Icons.check_circle_outline_rounded, '成功'),
      'error' => (Icons.error_outline_rounded, '错误'),
      'summary' => (Icons.notes_rounded, '总结'),
      _ => (Icons.info_outline_rounded, '提示'),
    };
    final hasTitle = block.title.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(
                top: (_titleCenter(context) - 10).clamp(0, 40),
              ),
              child: Icon(
                icon,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
                semanticLabel: label,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: hasTitle
                  ? SelectableText(block.title, style: _title)
                  : child,
            ),
          ],
        ),
        if (hasTitle) ...[const SizedBox(height: 6), child],
      ],
    );
  }
}

typedef _Step = ({
  String? number,
  String time,
  String title,
  String description,
});

// Only explicit plain-text fences opt into this layout. Ordinary Markdown
// lists retain their nesting, links and inline formatting.
class ReadingSteps extends StatelessWidget {
  const ReadingSteps._(this._items);
  final List<_Step> _items;

  static final _prefix = RegExp(
    r'^(?:(\d{1,3})(?:\.(?!\d)|[、)）．])\s*|([①-⑳])\s*|[-•]\s+|((?:[01]?\d|2[0-3])[:：][0-5]\d)\s+)(\S.*)$',
  );
  static final _partial = RegExp(
    r'^(?:\d{1,3}(?:[.、)）．]|[:：]\d{0,2})?|[①-⑳•-])$',
  );

  static ReadingSteps? fromText(String text, {required bool live}) {
    final lines = text.trimRight().split('\n');
    final items = <_Step>[];
    for (final (i, raw) in lines.indexed) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final match = _prefix.firstMatch(line);
      if (match == null) {
        if (live && i == lines.length - 1 && _partial.hasMatch(line)) break;
        if (items.isEmpty || raw == raw.trimLeft()) return null;
        final last = items.removeLast();
        items.add((
          number: last.number,
          time: last.time,
          title: last.title,
          description: [
            if (last.description.isNotEmpty) last.description,
            line,
          ].join('\n'),
        ));
        continue;
      }
      final circled = match[2];
      final number = circled == null
          ? match[1]
          : (circled.codeUnitAt(0) - '①'.codeUnitAt(0) + 1).toString();
      final time = match[3] ?? '';
      if (items.isNotEmpty &&
          ((items.first.number == null) != (number == null) ||
              items.first.time.isEmpty != time.isEmpty)) {
        return null;
      }
      items.add((
        number: number,
        time: time,
        title: match[4]!,
        description: '',
      ));
    }
    return items.length >= 2 ? ReadingSteps._(items) : null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = _items;
    final dotted = items.first.number == null;
    final center = _titleCenter(context);
    final marker = dotted ? 8.0 : center * 2;
    final rail = dotted ? 13.0 : marker;
    final line = scheme.primary.withValues(alpha: .24);
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, step) in items.indexed)
            Stack(
              children: [
                if (index < items.length - 1)
                  Positioned(
                    left: (rail - 1) / 2,
                    width: 1,
                    top: dotted ? center : marker + 3,
                    bottom: dotted ? 0 : 3,
                    child: ColoredBox(color: line),
                  ),
                if (dotted && index > 0)
                  Positioned(
                    left: (rail - 1) / 2,
                    top: 0,
                    height: center,
                    width: 1,
                    child: ColoredBox(color: line),
                  ),
                Positioned(
                  left: (rail - marker) / 2,
                  top: center - marker / 2,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: dotted
                          ? scheme.primary
                          : scheme.primary.withValues(alpha: .085),
                      shape: BoxShape.circle,
                    ),
                    child: SizedBox.square(
                      dimension: marker,
                      child: dotted
                          ? null
                          : FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                step.number!,
                                semanticsLabel: '第 ${step.number} 步',
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.only(
                    left: rail + 12,
                    bottom: index == items.length - 1 ? 0 : 16,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.start,
                        children: [
                          if (step.time.isNotEmpty)
                            Text(
                              step.time,
                              style: TextStyle(
                                color: scheme.primary,
                                fontSize: 16,
                                height: 1.45,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          Text(step.title, style: _title),
                        ],
                      ),
                      if (step.description.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          step.description,
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 16,
                            height: 1.55,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _Metrics extends StatelessWidget {
  const _Metrics(this.block);
  final MetricsBlock block;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = theme.textTheme.bodyMedium!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final number = theme.textTheme.titleLarge!.copyWith(
      color: theme.colorScheme.onSurface,
      fontWeight: FontWeight.w600,
      height: 1.3,
    );
    final values = [
      for (final item in block.items)
        TextSpan(
          text: item.value,
          style: number,
          children: [
            if (item.unit.isNotEmpty)
              TextSpan(text: ' ${item.unit}', style: label),
          ],
        ),
    ];
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    var minWidth = 88.0;
    for (final (index, item) in block.items.indexed) {
      for (final span in [
        TextSpan(text: item.label, style: label),
        values[index],
      ]) {
        painter.text = span;
        painter.layout();
        if (painter.width > minWidth) minWidth = painter.width.ceilToDouble();
      }
    }
    painter.dispose();
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 14.0;
        final count = block.items.length;
        final maxColumns = count == 4 ? 2 : count.clamp(1, 3);
        final columns = ((constraints.maxWidth + gap) / (minWidth + gap))
            .floor()
            .clamp(1, maxColumns);
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final (index, item) in block.items.indexed)
                  SizedBox(
                    width: width,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.label, style: label),
                        const SizedBox(height: 3),
                        Text.rich(values[index]),
                      ],
                    ),
                  ),
              ],
            ),
            if (block.caption.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(block.caption, style: label),
            ],
          ],
        );
      },
    );
  }
}

class _Details extends StatefulWidget {
  const _Details({super.key, required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  State<_Details> createState() => _DetailsState();
}

class _DetailsState extends State<_Details> with AutomaticKeepAliveClientMixin {
  bool _expanded = false;

  @override
  bool get wantKeepAlive => _expanded;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final color = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _expanded,
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              setState(() => _expanded = !_expanded);
              updateKeepAlive();
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Icon(
                    _expanded
                        ? Icons.expand_more_rounded
                        : Icons.chevron_right_rounded,
                    color: color,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: TextStyle(fontSize: 16, color: color),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        MotionSwap(child: _expanded ? widget.child : const SizedBox.shrink()),
      ],
    );
  }
}
