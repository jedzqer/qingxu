import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/data/tavily_search.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';
import 'package:qingxu/features/chat/domain/web_search.dart';

void main() {
  Future<SearchResults> run(
    void Function(HttpRequest request) respond, {
    String query = '本轮提问',
    bool includeImages = true,
    ChatCancellation? cancellation,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen(respond);
    final local = _LocalTransport(server.port);
    return HttpOverrides.runZoned(
      () => const TavilySearchClient().search(
        apiKey: 'fixture',
        query: query,
        includeImages: includeImages,
        cancellation: cancellation ?? ChatCancellation(),
      ),
      createHttpClient: (_) => local,
    );
  }

  test('固定 Tavily 端点，凭证只用于请求头，统一检索网页与图片并过滤重复和不可信地址', () async {
    final query = '山' * 399 + '🌄超出长度';
    final results = await run((request) async {
      expect(request.headers.value('authorization'), 'Bearer fixture');
      final body = jsonDecode(await utf8.decoder.bind(request).join());
      expect(body, {
        'query': '山' * 399 + '🌄',
        'search_depth': 'basic',
        'max_results': 5,
        'include_images': true,
        'include_favicon': true,
        'include_image_descriptions': true,
        'safe_search': true,
      });
      request.response.add(
        utf8.encode(
          jsonEncode({
            'results': [
              {'url': 'http://example.org'},
              {'url': 'https://127.0.0.1/'},
              {
                'url': 'https://example.org',
                'title': '山景',
                'favicon': 'https://example.org/favicon.ico',
                'content': '远山' * 800,
              },
              {'url': 'https://example.org', 'title': '重复'},
              for (var i = 1; i <= 6; i++)
                {
                  'url': 'https://example.org/$i',
                  'favicon': 'https://other.org/icon.png',
                },
            ],
            'images': [
              'file:///local.jpg',
              {'url': 'https://user@example.org/unsafe.jpg'},
              {'url': 'https://example.org/a.jpg', 'description': '雪山'},
              'https://example.org/a.jpg',
              for (var i = 1; i <= 8; i++) 'https://example.org/$i.jpg',
            ],
          }),
        ),
      );
      await request.response.close();
    }, query: query);
    expect(results.sources, hasLength(5));
    expect(results.sources.first.title, '山景');
    expect(results.sources.first.favicon, 'https://example.org/favicon.ico');
    expect(results.sources[1].favicon, isNull);
    expect(results.sources.first.content.length, 1200);
    expect(results.sources[1].title, 'example.org');
    expect(results.images, hasLength(6));
    expect(results.images.first.description, '雪山');
    expect(results.images[1].url, 'https://example.org/1.jpg');
  });

  test('关闭图片搜索时明确禁用图片和描述，忽略服务端额外返回的图片', () async {
    final results = await run((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join());
      expect(body['include_images'], isFalse);
      expect(body['include_favicon'], isFalse);
      expect(body['include_image_descriptions'], isFalse);
      request.response.write(
        jsonEncode({
          'results': [
            {'url': 'https://example.org/'},
          ],
          'images': [
            {'url': 'https://example.org/a.jpg'},
          ],
        }),
      );
      await request.response.close();
    }, includeImages: false);
    expect(results.sources.single.url, 'https://example.org/');
    expect(results.images, isEmpty);
  });

  test('拒绝重定向、错误状态、过大及损坏的响应，不展示返回内容', () async {
    for (final (status, label) in [
      (307, '307'),
      (401, '密钥'),
      (429, '频繁'),
      (432, '额度'),
      (433, '额度'),
      (200, '格式'),
      (200, '过大'),
    ]) {
      await expectLater(
        run((request) async {
          await request.drain<void>();
          final response = request.response;
          response.statusCode = status;
          if (status == 307) response.headers.set('location', '/redirect');
          response.write(
            label == '过大' ? 'x' * (2 * 1024 * 1024 + 1) : 'fixture',
          );
          await response.close();
        }),
        throwsA(
          isA<ChatException>().having(
            (e) => e.message,
            '错误提示',
            allOf(contains(label), isNot(contains('fixture'))),
          ),
        ),
      );
    }
  });

  test('搜索服务未响应时可停止请求', () async {
    final arrived = Completer<void>();
    final cancellation = ChatCancellation();
    final result = run((_) => arrived.complete(), cancellation: cancellation);
    await arrived.future.timeout(const Duration(seconds: 5));
    cancellation.stop();
    await expectLater(
      result.timeout(const Duration(seconds: 2)),
      throwsA(isA<RequestStopped>()),
    );
  });
}

// Keep the production endpoint immutable even while testing the wire format.
class _LocalTransport implements HttpClient {
  _LocalTransport(this.port);
  final int port;
  final _client = HttpClient();

  @override
  Future<HttpClientRequest> postUrl(Uri url) {
    expect(url.toString(), 'https://api.tavily.com/search');
    return _client.postUrl(Uri.http('127.0.0.1:$port', '/search'));
  }

  @override
  void close({bool force = false}) => _client.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
