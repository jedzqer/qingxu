import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:qingxu/features/chat/domain/reply_content.dart';
import 'package:qingxu/features/chat/presentation/reply_html.dart';

void main() {
  testWidgets('透明 HTML 卡片有边框时不再套外框，纯文本保留默认卡片', (tester) async {
    for (final source in [
      '<div style="padding:12px;border:1px solid red">内容</div>',
      '<section><div style="border-style:solid">内容</div></section>',
      '<p>内容</p>',
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReplyHtml(block: HtmlBlock(source, page: false)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(Card),
        source.startsWith('<p>') ? findsOneWidget : findsNothing,
      );
    }
  });

  testWidgets('内嵌卡片背景铺满宽度，只保留 HTML 指定的内边距', (tester) async {
    for (final property in [
      'background-color',
      'background',
      'border:1px solid red;border-radius:4px;background',
    ]) {
      final bordered = property.startsWith('border:');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RepaintBoundary(
              key: const Key('card'),
              child: SizedBox(
                width: 320,
                child: ReplyHtml(
                  block: HtmlBlock(
                    '\n<div style="padding:12px; $property: #e0f2fe;color:#164e63">'
                    '<strong>指标</strong><p>示例内容</p></div>\n',
                    page: false,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Card), findsNothing);
      final card = tester.getRect(find.byType(ReplyHtml));
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('card')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        final pixels = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        final w = image.width, h = image.height;
        image.dispose();
        for (final x in [1, w - 2]) {
          for (final y in [1, h - 2]) {
            final pixel = pixels!.getUint32(4 * (y * w + x));
            if (bordered) {
              expect(pixel >> 24, greaterThan(200));
              expect(pixel & 255, greaterThan(150));
            } else {
              expect(pixel, 0);
            }
          }
        }
        if (bordered) return;
        for (final (x, y) in [
          (0, h ~/ 2),
          (w - 1, h ~/ 2),
          (w ~/ 2, 0),
          (w ~/ 2, h - 2),
        ]) {
          expect(pixels!.getUint32(4 * (y * w + x)), 0xe0f2feff);
        }
      });
      final title = tester.getTopLeft(find.text('指标', findRichText: true));
      expect(
        title - card.topLeft,
        bordered ? const Offset(13, 13) : const Offset(12, 12),
      );
    }
  });

  test('页面保留 CSS 动画并遵循减少动画偏好', () {
    final doc = html.parse(
      '<div class="dot"></div><style>@keyframes move{to{transform:translateX(100px)}}</style>',
    );
    final page = buildOfflineHtml(
      doc.clone(true),
      page: true,
      reduceMotion: true,
    );
    expect(page, contains('@keyframes move'));
    expect(page, contains('class="dot"'));
    expect(page, contains('animation:none!important'));
    expect(page, isNot(contains('@media')));
  });
  test('离线 HTML 过滤主动内容、图片和导航', () {
    for (final page in [false, true]) {
      final doc = html.parse('''<meta http-equiv="refresh" content="0;url=https://example.org"><script>bad()</script><style>p{color:red}</style>
 <p onclick="bad()">正文<img src="file:///demo"><a href="https://example.org">链接</a><iframe src="https://example.org"></iframe></p>
 <div style="background:url(https://example.org)">说明</div>''');
      final output = buildOfflineHtml(doc, page: page);
      expect(output, contains('正文'));
      expect(output, isNot(contains('bad()')));
      expect(output, isNot(contains('file:')));
      expect(output, isNot(contains('href=')));
      expect(output, isNot(contains('iframe')));
      expect(output, isNot(contains('refresh')));
      if (page) {
        expect(output, contains("default-src 'none'"));
        expect(output, contains('p{color:red}'));
      } else {
        expect(output, isNot(contains('https:')));
      }
    }
  });
}
