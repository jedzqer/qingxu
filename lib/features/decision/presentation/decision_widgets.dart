// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../chat/domain/chat_models.dart';
import '../domain/decision.dart';

class DecisionResults extends StatelessWidget {
  const DecisionResults(this.draft, this.outcome, {super.key});

  final DecisionDraft draft;
  final DecisionOutcome outcome;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final results = outcome.results;
    final max = results.fold<double>(
      0,
      (max, item) => item.probability > max ? item.probability : max,
    );
    final dark = theme.brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (outcome.score case final score?)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Text(
              '评分 ${score.toStringAsFixed(2)} / ${draft.labels.length - 1}',
              style: theme.textTheme.titleLarge,
            ),
          ),
        for (final result in results)
          _result(theme, result, switch (draft.mode) {
            DecisionMode.multi => result.probability > .5,
            DecisionMode.score => false,
            _ => result.probability == max,
          }, dark),
      ],
    );
  }

  Widget _result(
    ThemeData theme,
    DecisionResult result,
    bool dominant,
    bool dark,
  ) {
    final probability = result.probability;
    final color = HSLColor.fromAHSL(
      1,
      dominant ? 142 : 0,
      .65,
      dark ? .72 - probability * .12 : .43 - probability * .16,
    ).toColor();
    final percentage = '${(probability * 100).toStringAsFixed(1)}%';
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Semantics(
        label: '${result.label}，$percentage${dominant ? '，推荐' : ''}',
        excludeSemantics: true,
        child: Column(
          children: [
            Row(
              children: [
                Expanded(child: Text(result.label)),
                const SizedBox(width: 12),
                Text(
                  percentage,
                  style: TextStyle(color: color, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: probability,
              color: color,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
              minHeight: 10,
              borderRadius: BorderRadius.circular(8),
            ),
          ],
        ),
      ),
    );
  }
}

class DecisionPhotoPreview extends StatelessWidget {
  const DecisionPhotoPreview(this.photo, {super.key, required this.size});

  final ChatAttachment photo;
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(10),
    child: Image.memory(
      photo.bytes!,
      width: size,
      height: size,
      cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
      fit: size <= 72 ? BoxFit.cover : BoxFit.contain,
      semanticLabel: '情景图片：${photo.name}',
      errorBuilder: (context, _, _) => SizedBox.square(
        dimension: size,
        child: const Icon(Icons.broken_image_outlined, semanticLabel: '无法读取图片'),
      ),
    ),
  );
}
