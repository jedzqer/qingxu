import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/web_search.dart';
import 'package:qingxu/features/chat/presentation/reply_body.dart';
import 'package:qingxu/features/chat/presentation/search_results.dart';

const _source = SearchSource(title: '西湖十景', url: 'https://example.org/lake');
const _lake = SearchImage(url: 'https://images.example.org/lake.jpg');
const _bridge = SearchImage(
  url: 'https://images.example.org/bridge.jpg',
  description: '湖面的断桥',
);
const _figure = '''```qingxu
{"type":"image","id":1,"caption":"雪后的西湖","url":"https://other.example.org/image"}
```''';

void main() {
  late _Network network;
  late SearchResults results;
  late List<String> copied;
  late List<String> opened;

  setUp(() {
    final previous = HttpOverrides.current;
    HttpOverrides.global = network = _Network();
    addTearDown(() => HttpOverrides.global = previous);
    results = SearchResults(
      sources: const [_source],
      images: const [_lake, _bridge],
    );
    copied = [];
    opened = [];
  });

  Widget sample({
    Key? key,
    Object? scope,
    String text = '前文[1]\n$_figure\n后文',
    bool auto = false,
    bool streaming = false,
    double scale = 1,
    double width = 264,
    bool html = true,
  }) => MaterialApp(
    theme: ThemeData.dark(),
    home: Scaffold(
      body: MediaQuery(
        data: MediaQueryData(
          textScaler: TextScaler.linear(scale),
          disableAnimations: true,
        ),
        child: SingleChildScrollView(
          child: SizedBox(
            width: width,
            child: ReplyBody(
              key: key,
              imageCacheScope: scope,
              message: ChatMessage(
                MessageRole.assistant,
                text,
                search: results,
              ),
              streaming: streaming,
              nextMessage: null,
              onSubmit: null,
              onCopyLink: copied.add,
              onOpenLink: opened.add,
              autoLoadImages: auto,
              renderHtmlCards: html,
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('图片缓存跨回复复用，其他会话需要手动加载', (tester) async {
    final scope = Object();
    network.response = _Png();
    await tester.pumpWidget(sample(scope: scope, auto: true));
    for (var i = 0; i < 100 && find.byType(Image).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    results = SearchResults(images: const [_lake]);
    await tester.pumpWidget(sample(scope: scope, key: UniqueKey()));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    await tester.pumpWidget(sample(scope: Object(), key: UniqueKey()));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    expect(network.requests, [_lake.url]);
  });

  testWidgets('正文、列表与表格共享配图，窄屏堆叠和宽屏网格均可混排', (tester) async {
    const text = '''![西湖](image://1)

- ![西湖](image://1)

| 外观 | 名称 | 位置 |
| --- | --- | --- |
| ![桥](image://2) **断桥** | 西湖断桥 | 杭州 |''';
    for (final width in [264.0, 760.0]) {
      await tester.pumpWidget(
        sample(text: text, width: width, scale: width < 300 ? 1.6 : 1),
      );
      await tester.pumpAndSettle();
      final figures = tester.widgetList<SearchFigure>(
        find.byType(SearchFigure),
      );
      expect(figures.map((f) => f.id), [1, 1, 2]);
      expect(figures.last.layout, FigureLayout.thumbnail);
      expect(find.text('1 个来源'), findsOneWidget);
      expect(find.byType(Table), width < 300 ? findsNothing : findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    expect(network.requests, isEmpty);
    await tester.tap(find.byType(SearchFigure).last);
    await tester.pumpAndSettle();
    expect(network.requests, [_bridge.url]);
  });

  testWidgets('手机上保留三列，说明可换行，缩略图和卡片共享下载并可查看完整图片', (tester) async {
    const text = '''| 外观 | 名称 | 说明 |
| --- | --- | --- |
| ![桥](image://2) | 断桥 | 雪后游览更能看出桥的轮廓 |
```html-card
<figure><img src="image://2" alt="西湖断桥"><figcaption>桥面</figcaption></figure>
```''';
    network.response = _Png();
    await tester.pumpWidget(sample(text: text, width: 340, auto: true));
    expect(find.byType(Table), findsOneWidget);
    final figures = find.byType(SearchFigure);
    final before = tester.getRect(figures.last);
    for (var i = 0; i < 100 && find.byType(Image).evaluate().length < 2; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(network.requests, [_bridge.url]);
    expect(find.byType(Image), findsNWidgets(2));
    expect(tester.getRect(figures.last), before);
    final original = FilePickerPlatform.instance;
    addTearDown(() => FilePickerPlatform.instance = original);
    final picker = _ImagePicker();
    FilePickerPlatform.instance = picker;
    for (final figure in [figures.first, figures.last]) {
      await tester.tap(figure);
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('图片介绍'), findsOneWidget);
      expect(find.text(_bridge.description), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(_bridge.description)).dy,
        greaterThan(tester.getBottomLeft(find.byType(InteractiveViewer)).dy),
      );
      await tester.tap(find.byTooltip('保存图片'));
      await tester.pumpAndSettle();
      expect(picker.name, endsWith('.png'));
      expect(picker.mime, 'image/png');
      expect(picker.data, await _Png().single);
      expect(find.text('已保存图片'), picker.cancel ? findsNothing : findsOneWidget);
      picker.cancel = true;
      await tester.tap(find.byTooltip('复制图片链接'));
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
    }
    expect(copied, [_bridge.url, _bridge.url]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('图片卡片可单独展示，也可两列排布，关闭 HTML 恢复图库', (tester) async {
    const text = '''```html-card
<img src="image://1" width="300" height="300">
```
```html-card
<table style="width:100%"><tr><td><img src="image://1" alt="湖">西湖</td><td><img src="image://2" alt="桥">断桥</td></tr></table>
```''';
    await tester.pumpWidget(sample(text: text));
    await tester.pumpAndSettle();
    final figures = find.byType(SearchFigure);
    expect(figures, findsNWidgets(3));
    expect(tester.getSize(figures.first).width, greaterThan(180));
    expect(tester.getSize(figures.first).aspectRatio, closeTo(1, .01));
    final left = tester.getRect(figures.at(1));
    final right = tester.getRect(figures.last);
    expect(left.width, greaterThan(60));
    expect(left.size.aspectRatio, closeTo(4 / 3, .01));
    expect(left.right, lessThanOrEqualTo(right.left));
    expect(right.right, lessThanOrEqualTo(264));
    expect(find.text('1 个来源'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(sample(text: text, html: false, auto: true));
    await tester.pumpAndSettle();
    expect(figures, findsNothing);
    expect(find.text('1 个来源 · 2 张相关图片'), findsOneWidget);
    expect(network.requests, isEmpty);
  });

  testWidgets('流式正文、表格和卡片只自动请求已引用的本轮图片一次', (tester) async {
    const text = '''![湖](image://1)

| 名称 | 图 |
| --- | --- |
| 湖 | ![湖](image://1) |
```html-card
<img src="image://1" alt="湖" srcset="https://example.org/a">
```''';
    await tester.pumpWidget(sample(text: text, auto: true, streaming: true));
    await tester.pumpAndSettle();
    expect(find.byType(SearchFigure), findsNWidgets(3));
    await tester.pumpWidget(sample(text: text, auto: true));
    await tester.pumpAndSettle();
    expect(network.requests, [_lake.url]);
    expect(find.text('1 个来源 · 1 张相关图片'), findsOneWidget);
  });

  testWidgets('代码、伪造编号、直接地址和全屏页面不加载也不从图库移除', (tester) async {
    const text = '''`![湖](image://1)` ![图](image://1#x) ![图](image://1/x) ![图](image://99)

| 示意 |
| --- |
| ![外部](https://example.org/demo) |
```html-card
<div data-figure="1">说明<img src="file:///demo" alt="本地"><img src="https://example.org/demo"><img src="image://2?x"></div>
```
```html
<img src="image://2">
```''';
    await tester.pumpWidget(sample(text: text, auto: true));
    await tester.pumpAndSettle();
    expect(find.byType(SearchFigure), findsNothing);
    expect(network.requests, isEmpty);
    expect(find.text('1 个来源 · 2 张相关图片'), findsOneWidget);
  });

  testWidgets('流式和历史画图共用编号，放大显示原始提示词，未引用时在末尾展示', (tester) async {
    const id = '1234567890abcdef1234567890abcdef';
    const drawing = SearchImage(url: 'drawing://$id', description: '月夜下的白塔');
    final directory = Directory.systemTemp.createTempSync('qingxu-drawing-');
    addTearDown(() => directory.deleteSync(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => directory.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final file = File('${directory.path}/drawings/$id.img')
      ..createSync(recursive: true);
    file.writeAsBytesSync(await _Png().first);
    final scope = Object();
    results = const SearchResults(images: [_lake, drawing], imageOffset: 3);
    const text = '湖景\n\n![西湖](image://4)\n\n再创作\n\n![白塔](image://5)';
    await tester.pumpWidget(sample(text: text, streaming: true, scope: scope));
    for (var i = 0; i < 100 && find.byType(Image).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(find.byType(Image), findsOneWidget);
    await tester.pumpWidget(sample(text: text, scope: scope));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<SearchFigure>(find.byType(SearchFigure))
          .map((f) => f.id),
      [4, 5],
    );
    await tester.tap(find.byType(Image));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('提示词'), findsOneWidget);
    expect(find.text(drawing.description), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byTooltip('复制图片链接'),
      ),
      findsNothing,
    );
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    results = const SearchResults(images: [drawing], requestCount: 0);
    await tester.pumpWidget(sample(text: '画好了', scope: scope));
    expect(find.byType(SearchFigure), findsOneWidget);
    expect(find.byType(SearchReferences), findsNothing);
    expect(network.requests, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('本地画图只接受已登记的编号，拒绝模型提供的标识符和路径', (tester) async {
    const id = '1234567890abcdef1234567890abcdef';
    results = const SearchResults(
      images: [
        SearchImage(url: 'drawing://../$id'),
        SearchImage(url: 'drawing://$id/a'),
        SearchImage(url: 'drawing://$id?file=example'),
        SearchImage(url: 'drawing://$id#x'),
      ],
    );
    await tester.pumpWidget(
      sample(
        auto: true,
        text:
            '![伪造](drawing://$id) ![一](image://1) ![二](image://2) ![三](image://3) ![四](image://4)',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SearchFigure), findsNothing);
    expect(network.requests, isEmpty);
  });

  testWidgets('同一轮有多次搜索时明确显示请求次数及部分失败', (tester) async {
    results = const SearchResults(
      sources: [_source],
      requestCount: 4,
      failedCount: 1,
    );
    await tester.pumpWidget(sample(text: '资料 [1]', scale: 1.3));
    expect(find.text('检索 4 次 · 1 次未成功'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('相邻引用独立跳转，同站图标只下载一次，默认不联网', (tester) async {
    const icon = 'https://example.org/favicon.png';
    results = const SearchResults(
      sources: [
        SearchSource(
          title: '湖',
          url: 'https://example.org/lake',
          favicon: icon,
        ),
        SearchSource(
          title: '桥',
          url: 'https://example.org/bridge',
          favicon: icon,
        ),
      ],
    );
    const text = '湖和桥。[1][2]';
    await tester.pumpWidget(sample(text: text));
    final numberTop = tester.getTopLeft(find.text('[1]')).dy;
    expect(network.requests, isEmpty);
    await tester.tap(find.text('[1]'));
    await tester.tap(find.text('[2]'));
    expect(opened, results.sources.map((s) => s.url));
    network.response = _Png();
    await tester.pumpWidget(sample(text: text, auto: true));
    final icons = find.descendant(
      of: find.byType(Image),
      matching: find.byType(RawImage),
    );
    for (var i = 0; i < 100 && icons.evaluate().length < 2; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(network.requests, [icon]);
    expect(find.byType(Image), findsNWidgets(2));
    expect(tester.getSize(icons.first), const Size.square(11));
    expect(tester.getTopLeft(icons.first).dy, closeTo(numberTop, 1));
    await tester.tap(find.byType(Image).last);
    expect(opened, hasLength(3));
    expect(opened.last, results.sources.last.url);
  });

  testWidgets('引用超过三个站点或图标重定向时保留数字', (tester) async {
    results = SearchResults(
      sources: [
        for (var i = 1; i <= 4; i++)
          SearchSource(
            title: '湖',
            url: 'https://s$i.org/lake',
            favicon: 'https://s$i.org/icon.png',
          ),
      ],
    );
    await tester.pumpWidget(sample(text: '湖。[1][2][3][4]', auto: true));
    expect(network.requests, isEmpty);
    await tester.pumpWidget(sample(text: '湖。[1] `[4]`', auto: true));
    await tester.pumpAndSettle();
    expect(network.requests, ['https://s1.org/icon.png']);
    expect(network.last.followRedirects, isFalse);
    expect(find.text('[1]'), findsOneWidget);
  });

  test('有效引用连接至本轮来源，保留行内代码、普通链接和未知编号', () {
    final doc = md.Document(inlineSyntaxes: [CitationSyntax(results.sources)]);
    final nodes = doc.parseInline(
      '来源[1] [2] `[1]` [1](https://example.org/other)',
    );
    final links = nodes.whereType<md.Element>().where(
      (node) => node.tag == 'a' || node.tag == 'citation',
    );
    expect(links.map((link) => link.attributes['href']), [
      _source.url,
      'https://example.org/other',
    ]);
  });

  test('点击网页和后台图片采用各自的协议限制，拒绝凭据与本地路径', () {
    for (final link in [
      'http://example.org/page',
      'https://example.org:8443/page',
    ]) {
      expect(parseWebLink(link), Uri.parse(link));
      expect(isSafeSearchUrl(link), isFalse);
    }
    for (final link in [
      'javascript:alert(1)',
      'file:///local',
      'content://files',
      'intent://app',
      'https://user@example.org',
      'https://localhost/',
      'https://127.0.0.1/',
      'https://[::1]/',
      'https://box.local/',
      'https://box.internal/',
      'https://example.org:65536',
      '//example.org/page',
    ]) {
      expect(parseWebLink(link), isNull, reason: link);
      expect(isSafeSearchUrl(link), isFalse, reason: link);
    }
  });

  testWidgets('深色窄屏中图文交错，来源和其余配图按需展开，复制链接不加载图片', (tester) async {
    await tester.pumpWidget(sample(scale: 1.6));
    final caption = find.text('雪后的西湖');
    expect(
      tester.getTopLeft(caption).dy,
      lessThan(tester.getTopLeft(find.text('后文')).dy),
    );
    expect(find.byType(Image), findsNothing);
    await tester.tap(find.byTooltip('复制图片链接'));
    expect(copied, [_lake.url]);
    expect(find.text(_source.title), findsNothing);
    await tester.tap(find.text('1 个来源 · 1 张相关图片'));
    await tester.pumpAndSettle();
    expect(find.text(_bridge.description), findsOneWidget);
    await tester.ensureVisible(find.text(_source.title));
    await tester.tap(find.text(_source.title));
    expect(opened, [_source.url]);
    expect(copied, [_lake.url]);
    await tester.tap(find.byTooltip('复制来源链接'));
    expect(copied.last, _source.url);
    expect(network.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('自动加载只访问本轮正文插图一次，流式更新与重建不重复请求，可手动重试', (tester) async {
    await tester.pumpWidget(sample(auto: true, streaming: true));
    await tester.pumpAndSettle();
    expect(network.requests, [_lake.url]);
    expect(network.last.followRedirects, isFalse);
    expect(find.textContaining('加载失败'), findsOneWidget);
    await tester.pumpWidget(sample(auto: true));
    await tester.tap(find.byType(ExpansionTile));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(sample(auto: true));
    expect(network.requests, [_lake.url]);
    await tester.tap(find.text('雪后的西湖'));
    await tester.pumpAndSettle();
    expect(network.requests, [_lake.url, _lake.url]);
  });

  testWidgets('仅 Markdown、越界编号和非公网地址不能触发图片加载', (tester) async {
    results = SearchResults(
      images: const [SearchImage(url: 'https://127.0.0.1/hidden')],
    );
    final invalid = _figure.replaceAll(':1', ':3');
    await tester.pumpWidget(
      sample(
        auto: true,
        text: '![图](https://example.org/pic)\n$_figure\n$invalid',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('图片不可用'), findsNWidgets(2));
    expect(find.byType(Image), findsNothing);
    expect(network.requests, isEmpty);
  });

  testWidgets('加载图片预留高度，可在大图预览中缩放，重建历史不重复请求', (tester) async {
    final pending = Completer<HttpClientResponse>();
    network.response = pending.future;
    await tester.pumpWidget(sample(auto: true));
    final before = tester.getTopLeft(find.text('后文'));
    // The new version can replace the streaming card during the download.
    await tester.pumpWidget(sample(auto: true, key: const ValueKey(1)));
    pending.complete(_Png());
    // Image decoding happens on the engine's IO thread.
    for (var i = 0; i < 100 && find.byType(Image).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(tester.getTopLeft(find.text('后文')), before);
    await tester.tap(find.byType(Image));
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(sample());
    expect(network.requests, [_lake.url]);
  });
}

class _Network extends HttpOverrides {
  final requests = <String>[];
  late _Request last;
  FutureOr<HttpClientResponse> response = _Redirect();

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);
}

class _Client extends Fake implements HttpClient {
  _Client(this.network);
  final _Network network;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    network.requests.add(url.toString());
    return network.last = _Request(network.response);
  }

  @override
  void close({bool force = false}) {}
}

class _Headers extends Fake implements HttpHeaders {
  @override
  ContentType get contentType => ContentType('image', 'png');
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.response);
  final FutureOr<HttpClientResponse> response;
  @override
  bool followRedirects = true;
  @override
  final headers = _Headers();
  @override
  Future<HttpClientResponse> close() async => response;
}

class _Redirect extends Fake implements HttpClientResponse {
  @override
  int get statusCode => HttpStatus.movedPermanently;
}

class _ImagePicker extends FilePickerPlatform {
  bool cancel = false;
  String? name;
  String? mime;
  Uint8List? data;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions? darwinOptions,
    WindowsOptions? windowsOptions,
    LinuxOptions? linuxOptions,
    WebOptions? webOptions,
  }) async {
    name = fileName;
    mime = mimeType;
    data = bytes;
    return cancel ? null : Uri.file(fileName);
  }
}

class _Png extends StreamView<List<int>> implements HttpClientResponse {
  _Png()
    : super(
        Stream.value(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
          ),
        ),
      );
  @override
  final headers = _Headers();
  @override
  int get contentLength => -1;
  @override
  int get statusCode => HttpStatus.ok;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
