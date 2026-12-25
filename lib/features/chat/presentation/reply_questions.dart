// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../domain/reply_content.dart';

class ReplyQuestions extends StatefulWidget {
  const ReplyQuestions({
    super.key,
    required this.block,
    required this.onSubmit,
    required this.submitted,
    required this.closed,
  });

  final QuestionBlock block;
  final ValueChanged<List<Set<int>>>? onSubmit;
  final List<List<int>>? submitted;
  final bool closed;

  @override
  State<ReplyQuestions> createState() => _ReplyQuestionsState();
}

class _ReplyQuestionsState extends State<ReplyQuestions>
    with AutomaticKeepAliveClientMixin {
  late final _draft = List.generate(
    widget.block.questions.length,
    (_) => <int>{},
  );
  bool get _hasChoices => _draft.any((row) => row.isNotEmpty);

  @override
  bool get wantKeepAlive => !widget.closed && _hasChoices;

  @override
  void didUpdateWidget(ReplyQuestions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.closed != oldWidget.closed) updateKeepAlive();
  }

  void _toggle(int group, int index) {
    final choices = _draft[group];
    setState(() {
      if (!choices.remove(index)) {
        if (!widget.block.questions[group].multiple) choices.clear();
        choices.add(index);
      }
    });
    updateKeepAlive();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final scheme = Theme.of(context).colorScheme;
    final form = widget.block.questions;
    final submit = widget.onSubmit;
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .75)),
        borderRadius: BorderRadius.circular(18),
      ),
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, question) in form.indexed) ...[
            if (i > 0) const Divider(height: 30),
            Text(
              question.title,
              style: TextStyle(
                fontSize: 17,
                height: 1.55,
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
            if (question.multiple)
              Text(
                '可多选',
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: scheme.primary),
              ),
            const SizedBox(height: 6),
            for (final (j, option) in question.options.indexed)
              _option(
                context,
                option,
                group: i,
                index: j,
                multiple: question.multiple,
              ),
          ],
          const SizedBox(height: 10),
          if (!widget.closed)
            FilledButton(
              onPressed: submit != null && _hasChoices
                  ? () => submit(_draft)
                  : null,
              child: const Text('提交选择'),
            ),
          Text(
            widget.closed
                ? (widget.submitted == null ? '未提交' : '已提交')
                : '可只选一部分，也可以直接发消息',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant, height: 1.6),
          ),
        ],
      ),
    );
  }

  Widget _option(
    BuildContext context,
    String label, {
    required int group,
    required int index,
    required bool multiple,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final selected = widget.closed
        ? widget.submitted?.elementAtOrNull(group)?.contains(index) ?? false
        : _draft[group].contains(index);
    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: !multiple,
      enabled: !widget.closed,
      child: InkWell(
        onTap: widget.closed ? null : () => _toggle(group, index),
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Icon(
                multiple
                    ? (selected
                          ? Icons.check_box_rounded
                          : Icons.check_box_outline_blank_rounded)
                    : (selected
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_off_rounded),
                size: 21,
                color: selected ? scheme.primary : scheme.outline,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    label,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: 16,
                      height: 1.5,
                    ),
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
