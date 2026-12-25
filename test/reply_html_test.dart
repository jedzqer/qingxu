import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;
import 'package:qingxu/features/chat/presentation/reply_html.dart';

void main() {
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
