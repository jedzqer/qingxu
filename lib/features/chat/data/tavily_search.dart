import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../domain/model_client.dart';
import '../domain/web_search.dart';

class TavilySearchClient implements WebSearchClient {
  const TavilySearchClient();

  static final _endpoint = Uri.https('api.tavily.com', '/search');
  static const _maxSources = 5;
  static const _maxImages = 6;

  @override
  Future<SearchResults> search({
    required String apiKey,
    required String query,
    required ChatCancellation cancellation,
    bool includeImages = true,
  }) async {
    cancellation.check();
    if (apiKey.trim().isEmpty || apiKey.contains(RegExp(r'[\r\n]'))) {
      throw const ChatException('请在设置中检查 Tavily 密钥。');
    }
    final client = HttpClient();
    try {
      return await Future.any([
        _request(client, apiKey.trim(), _clip(query, 400), includeImages),
        cancellation.whenStopped.then<Never>(
          (_) => throw const RequestStopped(),
        ),
      ]).timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const ChatException('联网搜索超时，请稍后重试。');
    } on IOException {
      throw const ChatException('无法连接 Tavily，请检查网络或关闭联网搜索。');
    } on FormatException {
      throw const ChatException('Tavily 返回的搜索结果格式异常。');
    } on ArgumentError {
      throw const ChatException('请在设置中检查 Tavily 密钥。');
    } finally {
      client.close(force: true);
    }
  }

  Future<SearchResults> _request(
    HttpClient client,
    String key,
    String query,
    bool includeImages,
  ) async {
    final request = await client.postUrl(_endpoint);
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
    request.add(
      utf8.encode(
        jsonEncode({
          'query': query,
          'search_depth': 'basic',
          'max_results': _maxSources,
          'include_images': includeImages,
          'include_favicon': includeImages,
          'include_image_descriptions': includeImages,
          'safe_search': true,
        }),
      ),
    );
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      // Never display an upstream error body. It can echo the query or key.
      throw ChatException(switch (response.statusCode) {
        401 || 403 => 'Tavily 未授权，请在设置中检查搜索密钥。',
        402 || 432 || 433 => 'Tavily 搜索额度已用完，可关闭联网搜索后重试。',
        429 => 'Tavily 搜索过于频繁，请稍后重试。',
        _ => '联网搜索失败（HTTP ${response.statusCode}），请稍后重试。',
      });
    }
    var bytes = 0;
    final body = await response
        .map((chunk) {
          bytes += chunk.length;
          if (bytes > 2 * 1024 * 1024) {
            throw const ChatException('搜索结果过大，请精简提问。');
          }
          return chunk;
        })
        .transform(utf8.decoder)
        .join();
    return _decode(jsonDecode(body), includeImages);
  }

  SearchResults _decode(Object? data, bool includeImages) {
    if (data is! Map || data['results'] is! List) throw const FormatException();
    final sources = <SearchSource>[];
    final images = <SearchImage>[];
    final seen = <String>{};
    for (final item in data['results'] as List) {
      if (item is! Map) continue;
      final url = item['url'];
      if (url is! String || !isSafeSearchUrl(url) || !seen.add(url)) continue;
      final title = _clip(item['title'], 160);
      final favicon = item['favicon'];
      sources.add(
        SearchSource(
          title: title.isEmpty ? Uri.parse(url).host : title,
          url: url,
          content: _clip(item['content'], 1200),
          favicon:
              includeImages &&
                  favicon is String &&
                  isSafeSearchUrl(favicon) &&
                  Uri.parse(favicon).host == Uri.parse(url).host
              ? favicon
              : null,
        ),
      );
      if (sources.length == _maxSources) break;
    }
    // Top-level images match the query. Per-page image lists may also
    // include unrelated artwork, logos and advertising.
    final candidates = data['images'];
    if (includeImages && candidates is List) {
      for (final item in candidates) {
        final url = item is Map ? item['url'] : item;
        if (url is! String || !isSafeSearchUrl(url) || !seen.add(url)) continue;
        images.add(
          SearchImage(
            url: url,
            description: item is Map ? _clip(item['description'], 240) : '',
          ),
        );
        if (images.length == _maxImages) break;
      }
    }
    return SearchResults(sources: sources, images: images);
  }
}

String _clip(Object? value, int limit) {
  if (value is! String) return '';
  final text = value.trim();
  return text.length <= limit
      ? text
      : String.fromCharCodes(text.runes.take(limit));
}
