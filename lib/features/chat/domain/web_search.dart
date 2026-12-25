import 'model_client.dart';

abstract interface class WebSearchClient {
  Future<SearchResults> search({
    required String apiKey,
    required String query,
    required ChatCancellation cancellation,
  });
}

class SearchResults {
  const SearchResults({this.sources = const [], this.images = const []});

  final List<SearchSource> sources;
  final List<SearchImage> images;
}

class SearchSource {
  const SearchSource({
    required this.title,
    required this.url,
    this.content = '',
  });

  final String title;
  final String url;
  // Excerpts are request context only. History retains the citation metadata.
  final String content;
}

class SearchImage {
  const SearchImage({required this.url, this.description = ''});

  final String url;
  final String description;
}

bool isSafeSearchUrl(String url) {
  if (url.length > 4096 || url.contains(RegExp(r'[\s\\]'))) return false;
  final uri = Uri.tryParse(url);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.port != 443) {
    return false;
  }
  final host = uri.host;
  return host.length <= 253 &&
      RegExp(r'^(?:[a-z0-9-]+\.)+[a-z]{2,63}$').hasMatch(host) &&
      !host.endsWith('.localhost') &&
      !host.endsWith('.local') &&
      !host.endsWith('.internal');
}
