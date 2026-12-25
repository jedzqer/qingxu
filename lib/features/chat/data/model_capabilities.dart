import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../domain/chat_models.dart';
import '../domain/model_client.dart';
import '../domain/model_providers.dart';

typedef _Catalog = Map<String, Map<String, ModelCapabilities>>;

// Cache only the compact, public subset, never a provider configuration.
_Catalog? _cache;
final _age = Stopwatch();

Future<Map<String, ModelCapabilities>> fetchModelCapabilities(
  String providerId,
  ChatCancellation cancellation,
) async {
  cancellation.check();
  if (_cache == null || _age.elapsed >= const Duration(hours: 6)) {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final catalog = await Future.any([
        _download(client, cancellation),
        cancellation.whenStopped.then<Never>(
          (_) => throw const RequestStopped(),
        ),
      ]).timeout(const Duration(seconds: 30));
      cancellation.check();
      _cache = catalog;
      _age
        ..reset()
        ..start();
    } on RequestStopped {
      rethrow;
    } on TimeoutException {
      throw const ChatException('下载模型能力目录超时，请稍后重试。');
    } catch (_) {
      cancellation.check();
      throw const ChatException('暂时无法读取 models.dev 目录，可手动设置模型能力。');
    } finally {
      client.close(force: true);
    }
  }
  return _cache![providerId] ?? const {};
}

Future<_Catalog> _download(
  HttpClient client,
  ChatCancellation cancellation,
) async {
  final request = await client.getUrl(Uri.https('models.dev', '/api.json'));
  cancellation.check();
  request.followRedirects = false;
  request.headers.set(HttpHeaders.acceptHeader, 'application/json');
  final response = await request.close();
  if (response.statusCode != HttpStatus.ok) throw const FormatException();
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    cancellation.check();
    if (bytes.length + chunk.length > 24 * 1024 * 1024) {
      throw const FormatException();
    }
    bytes.add(chunk);
  }
  cancellation.check();
  final body = bytes.takeBytes();
  return Isolate.run(() => parseModelCatalog(jsonDecode(utf8.decode(body))));
}

/// Match provider and model identifiers verbatim. Discard all remote URLs,
/// prices, prose and other metadata we cannot apply to local model settings.
Map<String, Map<String, ModelCapabilities>> parseModelCatalog(Object? payload) {
  if (payload is! Map) throw const FormatException();
  final catalog = <String, Map<String, ModelCapabilities>>{};
  for (final preset in ProviderPreset.all) {
    final provider = payload[preset.id];
    if (provider is! Map || provider['id'] != preset.id) continue;
    final rows = provider['models'];
    if (rows is! Map) continue;
    final models = <String, ModelCapabilities>{};
    for (final entry in rows.entries) {
      final id = entry.key;
      final row = entry.value;
      if (id is! String ||
          id.isEmpty ||
          id.length > 512 ||
          row is! Map ||
          row['id'] != id) {
        continue;
      }
      final modalities = row['modalities'];
      final inputs = modalities is Map ? modalities['input'] : null;
      final limit = row['limit'];
      int? tokens(String key) =>
          ModelCapabilities.tokenLimit(limit is Map ? limit[key] : null);
      models[id] = ModelCapabilities(
        vision: inputs is List && inputs.contains('image'),
        reasoning: row['reasoning'] == true,
        tools: row['tool_call'] == true,
        contextLength: tokens('context'),
        maxInputTokens: tokens('input'),
        maxOutputTokens: tokens('output'),
      );
    }
    if (models.isNotEmpty) catalog[preset.id] = Map.unmodifiable(models);
  }
  if (catalog.isEmpty) throw const FormatException();
  return catalog;
}
