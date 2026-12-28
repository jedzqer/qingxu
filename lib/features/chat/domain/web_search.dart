import 'model_client.dart';

abstract interface class WebSearchClient {
  Future<SearchResults> search({
    required String apiKey,
    required String query,
    required ChatCancellation cancellation,
    bool includeImages = true,
  });
}

class SearchResults {
  const SearchResults({
    this.sources = const [],
    this.images = const [],
    this.requestCount = 1,
    this.failedCount = 0,
    this.imageOffset = 0,
  });

  final List<SearchSource> sources;
  final List<SearchImage> images;
  // Counts only. The provider's query text can contain private details.
  final int requestCount;
  final int failedCount;
  final int imageOffset;
  SearchImage? image(int id) =>
      id <= imageOffset ? null : images.elementAtOrNull(id - imageOffset - 1);
}

class SearchSource {
  const SearchSource({
    required this.title,
    required this.url,
    this.content = '',
    this.favicon,
  });

  final String title;
  final String url;
  // The exact excerpt sent to the model is stored separately in ModelTurn.
  final String content;
  // Only available for fresh results, never sent to the model or persisted.
  final String? favicon;
}

class SearchImage {
  const SearchImage({required this.url, this.description = ''});

  final String url;
  final String description;

  // Local images use opaque identifiers. Never interpret a reference as a path.
  static final _drawing = RegExp(r'^drawing://([a-f0-9]{32})$');
  String? get drawingId => _drawing.firstMatch(url)?[1];
  bool get isDisplayable => drawingId != null || isSafeSearchUrl(url);
}

bool isSafeSearchUrl(String url) {
  final uri = parseWebLink(url);
  return uri != null && uri.scheme == 'https' && uri.port == 443;
}

// A user may explicitly follow a web link. Background search requests have
// the stricter HTTPS-only rule above. Never delegate arbitrary URI schemes.
Uri? parseWebLink(String url) {
  if (url.length > 4096 || url.contains(RegExp(r'[\s\\\x00-\x1f\x7f]'))) {
    return null;
  }
  final uri = Uri.tryParse(url);
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.userInfo.isNotEmpty ||
      uri.port < 1 ||
      uri.port > 65535) {
    return null;
  }
  final host = uri.host;
  if (host.length > 253 ||
      !RegExp(r'^(?:[a-z0-9-]+\.)+[a-z]{2,63}$').hasMatch(host) ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal')) {
    return null;
  }
  return uri;
}
