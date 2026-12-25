// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../domain/reply_content.dart';
import 'motion_swap.dart';

class ReadingGroup extends StatelessWidget {
  const ReadingGroup({super.key, required this.block, required this.markdown});

  final GroupBlock block;
  final Widget Function(String) markdown;

  @override
  Widget build(BuildContext context) => _Surface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (block.title.isNotEmpty) _Heading(block.title),
        for (final (index, item) in block.items.indexed) ...[
          if (index > 0) const Divider(height: 28),
          ReadingComponent(block: item, markdown: markdown, grouped: true),
        ],
      ],
    ),
  );
}

class ReadingComponent extends StatelessWidget {
  const ReadingComponent({
    super.key,
    required this.block,
    required this.markdown,
    this.grouped = false,
  });

  final ReadingBlock block;
  final Widget Function(String) markdown;
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    final block = this.block;
    Widget titled(Widget child) => SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [if (block.title.isNotEmpty) _Heading(block.title), child],
      ),
    );
    final content = switch (block) {
      DetailsBlock() => _Details(
        key: ValueKey((block.title, block.content)),
        title: block.title,
        child: markdown(block.content),
      ),
      NoticeBlock() => _Notice(block: block, child: markdown(block.content)),
      StepsBlock() => titled(_Steps(block)),
      MetricsBlock() => titled(_Metrics(block)),
      ProgressBlock() => titled(_Progress(block)),
    };
    if (!grouped && (block is NoticeBlock || block is MetricsBlock)) {
      return _Surface(child: content);
    }
    return content;
  }
}

class _Surface extends StatelessWidget {
  const _Surface({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.primary.withValues(alpha: .055),
      borderRadius: BorderRadius.circular(12),
    ),
    child: child,
  );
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

class _Steps extends StatelessWidget {
  const _Steps(this.block);
  final StepsBlock block;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // A partially timed itinerary uses one continuous rail, even for stops
    // without a time. Ordinary procedures use numbered markers throughout.
    final timed = block.items.any((item) => item.time.isNotEmpty);
    final center = _titleCenter(context);
    final marker = timed ? 8.0 : center * 2;
    final rail = timed ? 13.0 : marker;
    final line = scheme.primary.withValues(alpha: .24);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, step) in block.items.indexed)
          Stack(
            children: [
              if (index < block.items.length - 1)
                Positioned(
                  left: (rail - 1) / 2,
                  width: 1,
                  top: timed ? center : marker + 3,
                  bottom: timed ? 0 : 3,
                  child: ColoredBox(color: line),
                ),
              if (timed && index > 0)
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
                    color: timed
                        ? scheme.primary
                        : scheme.primary.withValues(alpha: .085),
                    shape: BoxShape.circle,
                  ),
                  child: SizedBox.square(
                    dimension: marker,
                    child: timed
                        ? null
                        : FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '${index + 1}',
                              semanticsLabel: '第 ${index + 1} 步',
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
                  bottom: index == block.items.length - 1 ? 0 : 16,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(step.title, style: _title),
                        if (step.time.isNotEmpty)
                          Text(
                            step.time,
                            style: TextStyle(
                              color: scheme.primary,
                              fontSize: 14,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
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

class _Progress extends StatelessWidget {
  const _Progress(this.block);
  final ProgressBlock block;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, item) in block.items.indexed) ...[
          if (index > 0) const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(item.label, style: const TextStyle(fontSize: 16)),
              Text(
                '${item.percent}%',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 7),
          ExcludeSemantics(
            child: LinearProgressIndicator(
              value: item.percent / 100,
              color: scheme.primary,
              backgroundColor: scheme.primary.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(4),
              minHeight: 4,
              stopIndicatorRadius: 0,
              trackGap: 0,
            ),
          ),
        ],
      ],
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
