import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../chat/data/search_image_loader.dart';
import '../chat/domain/chat_models.dart';
import '../chat/domain/model_client.dart';

const drawingSizes = {
  '1:1': '1024x1024',
  '3:2': '1536x1024',
  '2:3': '1024x1536',
};

Map<String, Object> drawingPayload(
  ApiProfile profile,
  String prompt,
  String ratio,
  String quality,
) => {
  'model': profile.model,
  if (ApiProfile.isOpenRouterEndpoint(profile.baseUrl)) ...{
    'messages': [
      {'role': 'user', 'content': prompt},
    ],
    'modalities': ['image', if (profile.model.contains('gemini')) 'text'],
    'image_config': {'aspect_ratio': ratio},
    'stream': false,
  } else ...{
    'prompt': prompt,
    'size': drawingSizes[ratio]!,
    if (quality != 'auto') 'quality': quality,
  },
};

Future<Uint8List> requestDrawing(
  ApiProfile profile,
  String prompt,
  String ratio,
  String quality,
  ChatCancellation cancellation,
) async {
  final client = HttpClient();
  cancellation.whenStopped.then((_) => client.close(force: true));
  try {
    final path = ApiProfile.isOpenRouterEndpoint(profile.baseUrl)
        ? 'chat/completions'
        : 'images/generations';
    final base = profile.baseUrl.replaceFirst(
      RegExp(r'/(chat/completions|responses|images/generations)/*$|/+$'),
      '',
    );
    final body = drawingPayload(profile, prompt, ratio, quality);
    final result = await _post(
      client,
      Uri.parse('$base/$path'),
      profile.apiKey,
      body,
    ).timeout(const Duration(minutes: 4));
    cancellation.check();
    return await decodeDrawing(result, cancellation);
  } on ChatException {
    cancellation.check();
    rethrow;
  } on TimeoutException {
    cancellation.check();
    throw const ChatException('画图请求超时，请稍后重试。');
  } on FormatException {
    cancellation.check();
    throw const ChatException('未收到可用图片，请检查模型和接口格式。');
  } catch (_) {
    cancellation.check();
    throw const ChatException('无法获取图片，请检查网络和画图服务。');
  } finally {
    client.close(force: true);
  }
}

Future<Object?> _post(
  HttpClient client,
  Uri uri,
  String key,
  Map<String, Object> body,
) async {
  final request = await client.postUrl(uri);
  request.followRedirects = false;
  request.headers.contentType = ContentType.json;
  if (key.isNotEmpty) {
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
  }
  request.add(utf8.encode(jsonEncode(body)));
  final response = await request.close();
  final status = response.statusCode;
  if (status < 200 || status >= 300) {
    throw ChatException('画图请求失败（HTTP $status），请检查模型、密钥和画图参数。');
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (bytes.length + chunk.length > 32 * 1024 * 1024) {
      throw const ChatException('图片响应过大，请减小图片尺寸。');
    }
    bytes.add(chunk);
  }
  return jsonDecode(utf8.decode(bytes.takeBytes()));
}

Future<Uint8List> decodeDrawing(
  Object? result,
  ChatCancellation cancellation,
) async {
  cancellation.check();
  final String url;
  switch (result) {
    case {'data': [{'b64_json': String encoded}, ...]}:
      return base64Decode(encoded);
    case {'data': [{'url': String value}, ...]}:
    case {
      'choices': [
        {'message': {'images': [{'image_url': {'url': String value}}, ...]}},
        ...,
      ],
    }:
      url = value;
    default:
      throw const FormatException();
  }
  final prefix = RegExp(r'^data:image/(png|jpeg|webp);base64,').firstMatch(url);
  if (prefix != null) return base64Decode(url.substring(prefix.end));
  // Download signed URLs immediately, with a separate credential-free client.
  return loadSearchImage(url, cancellation, maxImageBytes: 24 * 1024 * 1024);
}
