// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../chat/presentation/reply_browser.dart';
import '../domain/decision.dart';

String decisionImageInputLabel(bool? imageInput) => switch (imageInput) {
  true => '支持图片输入',
  false => '不支持图片输入',
  null => '图片输入能力未知',
};

Future<void> showDecisionModeHelp(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('决策模式说明'),
    scrollable: true,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final mode in DecisionMode.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(mode.label, style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(switch (mode) {
                  DecisionMode.yesno => '判断一个条件是否成立，并给出「是」和「否」的概率。',
                  DecisionMode.choice =>
                    '从互斥的选项中选出最符合情景的一项，并给出各项概率，例如判断一条消息属于哪个类别。',
                  DecisionMode.multi =>
                    '分别判断每个选项是否适用，并给出各项独立的概率。可以有多项同时适用，也可以都不适用。',
                  DecisionMode.score =>
                    '把等级从低到高排列，例如「低、中、高」。最低一级为 0 分，每升一级加 1 分，模型按各等级的概率加权得出评分。',
                }),
              ],
            ),
          ),
        Wrap(
          spacing: 8,
          children: [
            TextButton(
              onPressed: () => openReplyLink(
                context,
                'https://openrouter.ai/docs/guides/community/jev',
                inApp: false,
              ),
              child: const Text('OpenRouter 决策指南'),
            ),
            TextButton(
              onPressed: () => openReplyLink(
                context,
                'https://openrouter.ai/docs/cookbook/evaluate-and-optimize/jev-classification',
                inApp: false,
              ),
              child: const Text('OpenRouter 多标签示例'),
            ),
          ],
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
    ],
  ),
);
