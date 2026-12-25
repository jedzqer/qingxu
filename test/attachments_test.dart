import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/presentation/attachments.dart';

void main() {
  final text = ChatAttachment(
    name: 'example.py',
    mimeType: 'application/x-python-code',
    bytes: utf8.encode('print("你好")'),
  );
  final image = ChatAttachment(
    name: '图.png',
    mimeType: 'image/png',
    bytes: base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    ),
  );

  testWidgets('窄屏历史可预览文本与图片，缺失附件只显示提示', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AttachmentList(
            attachments: [
              text,
              image,
              const ChatAttachment(name: '缺失.pdf', mimeType: 'application/pdf'),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('附件缺失'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('另存附件'), findsNothing);
    await tester.tap(find.text('example.py'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('另存附件'), findsOneWidget);
    expect(find.text('print("你好")'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('图.png'));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byTooltip('另存附件'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏输入区横向浏览附件，点移除不打开预览', (tester) async {
    final removed = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 230,
            child: AttachmentList(
              attachments: [text, image],
              onRemove: removed.add,
            ),
          ),
        ),
      ),
    );
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(-260, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('移除附件').last);
    await tester.pumpAndSettle();
    expect(removed, [1]);
    expect(find.byTooltip('另存附件'), findsNothing);
  });
}
