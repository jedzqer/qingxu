// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/presentation/reply_body.dart';

void main() {
  testWidgets('展开生成详情后可分别查看思考与工具结果', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReplyBody(
            message: ChatMessage(
              MessageRole.assistant,
              '正文',
              modelTurn: const ModelTurn('local', [
                ModelMessage(MessageRole.assistant, '', reasoning: '准备查询'),
                ModelMessage(
                  MessageRole.tool,
                  '{"result":"资料"}',
                  toolName: 'web_search',
                ),
                ModelMessage(MessageRole.assistant, '正文', reasoning: '整理资料'),
              ]),
            ),
            streaming: false,
            nextMessage: null,
            onSubmit: null,
            onCopyLink: (_) {},
            onOpenLink: (_) {},
          ),
        ),
      ),
    );
    Future<void> tap(String title) async {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }

    expect(find.text('思考 1'), findsNothing);
    await tap('查看步骤');
    expect(find.text('思考 2 次 · 工具调用 1 次'), findsOneWidget);
    expect(find.text('准备查询'), findsNothing);
    await tap('思考 1');
    expect(find.text('准备查询'), findsOneWidget);
    expect(find.text('整理资料'), findsNothing);
    await tap('工具调用 1 · 联网搜索');
    expect(find.textContaining('"资料"'), findsOneWidget);
    await tap('查看步骤');
    expect(find.text('准备查询'), findsNothing);
    expect(find.text('正文', findRichText: true), findsWidgets);
  });
}
