import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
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
    String text = '前文[1]\n$_figure\n后文',
    bool auto = false,
    bool streaming = false,
    double scale = 1,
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
            width: 264,
            child: ReplyBody(
              key: key,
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
            ),
          ),
        ),
      ),
    ),
  );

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
