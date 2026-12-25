import 'dart:io';
import 'dart:typed_data';

import '../domain/model_client.dart';
import '../domain/web_search.dart';

// Each permitted fetch gets a fresh client. No redirects or shared cookies.
Future<Uint8List> loadSearchImage(
  String url,
  ChatCancellation cancellation,
) async {
  cancellation.check();
  if (!isSafeSearchUrl(url)) throw const FormatException();
  final client = HttpClient();
  cancellation.whenStopped.then((_) => client.close(force: true));
  try {
    return await _download(
      client,
      Uri.parse(url),
    ).timeout(const Duration(seconds: 15));
  } finally {
    client.close(force: true);
  }
}

Future<Uint8List> _download(HttpClient client, Uri uri) async {
  const maxBytes = 5 * 1024 * 1024;
  const types = {'image/jpeg', 'image/png', 'image/webp'};
  final request = await client.getUrl(uri);
  request.followRedirects = false;
  request.headers.set(HttpHeaders.acceptHeader, types.join(', '));
  final response = await request.close();
  if (response.statusCode != HttpStatus.ok ||
      !types.contains(response.headers.contentType?.mimeType) ||
      response.contentLength > maxBytes) {
    throw const FormatException();
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (bytes.length + chunk.length > maxBytes) throw const FormatException();
    bytes.add(chunk);
  }
  if (bytes.isEmpty) throw const FormatException();
  return bytes.takeBytes();
}
