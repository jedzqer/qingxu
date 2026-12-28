import 'dart:io';
import 'dart:typed_data';

import '../domain/model_client.dart';
import '../domain/web_search.dart';

// Each permitted fetch gets a fresh client. No redirects or shared cookies.
Future<Uint8List> loadSearchImage(
  String url,
  ChatCancellation cancellation, {
  bool favicon = false,
  int maxImageBytes = 5 * 1024 * 1024,
}) async {
  cancellation.check();
  if (!isSafeSearchUrl(url)) throw const FormatException();
  final client = HttpClient();
  cancellation.whenStopped.then((_) => client.close(force: true));
  try {
    return await _download(
      client,
      Uri.parse(url),
      favicon,
      maxImageBytes,
    ).timeout(Duration(seconds: favicon ? 5 : 15));
  } finally {
    client.close(force: true);
  }
}

Future<Uint8List> _download(
  HttpClient client,
  Uri uri,
  bool favicon,
  int maxImageBytes,
) async {
  final maxBytes = favicon ? 128 * 1024 : maxImageBytes;
  final types = {
    'image/jpeg',
    'image/png',
    'image/webp',
    if (favicon) ...['image/x-icon', 'image/vnd.microsoft.icon'],
  };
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
