import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../domain/chat_models.dart';
import 'motion_swap.dart';

class ReplyDetails extends StatelessWidget {
  const ReplyDetails(this.turn, {super.key});

  final ModelTurn turn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant.withValues(alpha: .82),
      height: 1.55,
    );
    var thoughts = 0;
    var tools = 0;
    final rows = <Widget>[];
    for (final message in turn.messages) {
      if (message.role == MessageRole.assistant) {
        final text = message.visibleReasoning;
        if (text.isEmpty) continue;
        rows.add(
          _Disclosure(
            '思考 ${++thoughts}',
            () => SelectableText(text, style: style),
          ),
        );
      } else if (message.role == MessageRole.tool) {
        final name = switch (message.toolName) {
          'web_search' => '联网搜索',
          'image_search' => '图片搜索',
          final name => name ?? '工具',
        };
        rows.add(
          _Disclosure(
            '工具调用 ${++tools} · $name',
            () => SelectableText(_result(message.text), style: style),
          ),
        );
      }
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    return _Disclosure(
      '生成详情',
      () => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('思考 $thoughts 次 · 工具调用 $tools 次', style: style),
          ...rows,
        ],
      ),
    );
  }

  // Render tool output as inert text, including any URLs and markup.
  String _result(String raw) {
    try {
      return const JsonEncoder.withIndent('  ').convert(jsonDecode(raw));
    } on FormatException {
      return raw;
    }
  }
}

class _Disclosure extends StatefulWidget {
  const _Disclosure(this.title, this.content);
  final String title;
  final Widget Function() content;

  @override
  State<_Disclosure> createState() => _DisclosureState();
}

class _DisclosureState extends State<_Disclosure> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Semantics(
        expanded: expanded,
        child: TextButton.icon(
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          onPressed: () => setState(() => expanded = !expanded),
          icon: Icon(
            expanded ? Icons.expand_more : Icons.chevron_right,
            size: 18,
          ),
          label: Text(widget.title),
        ),
      ),
      MotionSwap(
        child: expanded
            ? Padding(
                padding: const EdgeInsets.only(left: 14, bottom: 8),
                child: widget.content(),
              )
            : const SizedBox.shrink(),
      ),
    ],
  );
}
