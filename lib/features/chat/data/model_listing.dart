part of 'openai_chat_client.dart';

/// Lists advertised models without sending any conversation data. The caller
/// must validate edited credentials against the saved provider before calling.
Future<Map<String, ModelCapabilities>> fetchProviderModels(
  ApiSettings settings,
  ChatCancellation cancellation,
) async {
  cancellation.check();
  final base = settings.baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
  if (!ApiSettings.isValidBaseUrl(base) ||
      RegExp(r'[^!-~]').hasMatch(settings.apiKey)) {
    throw const ChatException('API 地址或密钥格式无效。');
  }
  final uri = Uri.parse(base);
  final suffix = switch (settings.format) {
    ApiFormat.chatCompletions ||
    ApiFormat.responses => RegExp(r'/(?:chat/completions|responses|models)$'),
    ApiFormat.anthropic => RegExp(r'/(?:messages|models)$'),
    ApiFormat.gemini => _geminiSuffix,
  };
  final root = uri.replace(path: uri.path.replaceFirst(suffix, ''));
  if (root.toString() == ApiSettings.demoUrl) {
    return const {
      'mock': ModelCapabilities(),
      'mock-vision': ModelCapabilities(vision: true),
      'mock-reasoning': ModelCapabilities(reasoning: true),
    };
  }
  return _fetchModelList(
    root.replace(path: '${root.path}/models'),
    settings,
    cancellation,
  );
}

Future<Map<String, ModelCapabilities>> fetchOpenRouterDecisionModels(
  ChatCancellation cancellation,
) => _fetchModelList(
  Uri.https('openrouter.ai', '/api/v1/models', {
    'output_modalities': 'decisions',
  }),
  const ApiSettings(),
  cancellation,
  decisions: true,
);

Future<Map<String, ModelCapabilities>> fetchOpenRouterVoiceModels(
  ApiSettings settings,
  ChatCancellation cancellation,
) {
  if (!ApiProfile.isOpenRouterEndpoint(settings.baseUrl) ||
      settings.apiKey.isEmpty) {
    throw const ChatException('请填写 OpenRouter 地址与密钥。');
  }
  return _fetchModelList(
    Uri.https('openrouter.ai', '/api/alpha/realtime/models'),
    ApiSettings(apiKey: settings.apiKey),
    cancellation,
    voice: true,
  );
}

bool supportsRealtimeVoice(Map row) {
  bool contains(String key, String field, String value) {
    final entries = row[key];
    return entries is List &&
        entries.whereType<Map>().any((entry) => entry[field] == value);
  }

  return contains('input_modalities', 'type', 'audio') &&
      contains('output_modalities', 'type', 'audio') &&
      contains('endpoints', 'event_schema', 'openai_realtime');
}

Future<Map<String, ModelCapabilities>> _fetchModelList(
  Uri endpoint,
  ApiSettings settings,
  ChatCancellation cancellation, {
  bool decisions = false,
  bool voice = false,
}) async {
  cancellation.check();
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    return await Future.any([
      _listPages(
        client,
        endpoint,
        settings,
        cancellation,
        decisions: decisions,
        voice: voice,
      ),
      cancellation.whenStopped.then<Never>((_) => throw const RequestStopped()),
    ]).timeout(const Duration(seconds: 30));
  } on RequestStopped {
    rethrow;
  } on ChatException {
    rethrow;
  } on TimeoutException {
    throw const ChatException('获取模型列表超时，请稍后重试。');
  } on IOException {
    cancellation.check();
    throw const ChatException('无法连接供应商，请检查服务地址和网络。');
  } catch (_) {
    // JSON/HTTP parser errors can contain the response body or headers.
    throw const ChatException('无法读取模型列表，请检查协议和服务地址。');
  } finally {
    client.close(force: true);
  }
}

Future<Map<String, ModelCapabilities>> _listPages(
  HttpClient client,
  Uri endpoint,
  ApiSettings settings,
  ChatCancellation cancellation, {
  required bool decisions,
  required bool voice,
}) async {
  const tooLarge = ChatException('模型列表过大，请手动填写模型 ID。');
  final gemini = settings.format == ApiFormat.gemini;
  final models = <String, ModelCapabilities>{};
  final seen = <String>{};
  var bytes = 0;
  String? cursor;
  for (var page = 0; page < 20; page++) {
    cancellation.check();
    // Only the cursor may change, never the origin, path or credentials.
    final query = <String, String>{
      ...endpoint.queryParameters,
      if (gemini) 'pageSize': '100',
      if (settings.format == ApiFormat.anthropic) 'limit': '100',
      (gemini ? 'pageToken' : 'after'): ?cursor,
    };
    final request = await client.getUrl(
      query.isEmpty ? endpoint : endpoint.replace(queryParameters: query),
    );
    cancellation.check();
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    _setHeaders(request.headers, settings);
    final response = await request.close();
    final status = response.statusCode;
    if (status != 200) {
      throw ChatException(switch (status) {
        401 || 403 => '供应商拒绝访问，请检查 API 密钥和模型列表权限。',
        404 || 405 => '未找到模型列表接口，请检查地址或手动填写模型 ID。',
        429 => '请求过于频繁，请稍后重试。',
        >= 300 && < 400 => '获取模型列表时遇到重定向，请填写最终的服务地址。',
        _ => '获取模型列表失败（HTTP $status），请稍后重试。',
      });
    }
    final body = await response
        .map((chunk) {
          cancellation.check();
          bytes += chunk.length;
          if (bytes > 8 * 1024 * 1024) throw tooLarge;
          return chunk;
        })
        .transform(utf8.decoder)
        .join();
    cancellation.check();
    final payload = jsonDecode(body);
    if (payload is! Map || payload['error'] != null) {
      throw const FormatException();
    }
    final rows = payload[gemini ? 'models' : 'data'];
    if (rows is! List || rows.length > 10000) throw const FormatException();
    for (final row in rows.whereType<Map>()) {
      if (voice && !supportsRealtimeVoice(row)) continue;
      final raw = row[gemini ? 'name' : 'id'];
      if (raw is! String ||
          raw.length > 512 ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(raw)) {
        continue;
      }
      var id = raw.trim();
      if (gemini) {
        id = id.replaceFirst(RegExp(r'^models/'), '');
        final methods = row['supportedGenerationMethods'];
        if (!_geminiModelId.hasMatch(id) ||
            methods is List &&
                !methods.any(
                  (m) => m == 'generateContent' || m == 'streamGenerateContent',
                )) {
          continue;
        }
      }
      final key = settings.apiKey;
      if (id.isEmpty || id == key || key.length >= 8 && id.contains(key)) {
        continue;
      }
      if (decisions) {
        final architecture = row['architecture'];
        final outputs = architecture is Map
            ? architecture['output_modalities']
            : null;
        if (outputs is List && !outputs.contains('decisions')) continue;
      }
      models.putIfAbsent(
        id,
        () => _listedCapabilities(row, decisions: decisions),
      );
      if (models.length > 2000) throw tooLarge;
    }
    final next = payload[gemini ? 'nextPageToken' : 'last_id'];
    if (gemini && (next == null || next == '')) return models;
    if (!gemini && payload['has_more'] != true) return models;
    if (next is! String ||
        next.isEmpty ||
        next.length > 4096 ||
        !seen.add(next)) {
      throw const ChatException('供应商返回的分页信息无效，请重试或手动填写模型 ID。');
    }
    cursor = next;
  }
  throw tooLarge;
}

ModelCapabilities _listedCapabilities(Map row, {required bool decisions}) {
  final capabilities = row['capabilities'];
  final parameters = row['supported_parameters'];
  final architecture = row['architecture'];
  final route = row['top_provider'];
  final inputs =
      row['input_modalities'] ??
      row['inputModalities'] ??
      (architecture is Map ? architecture['input_modalities'] : null);
  bool supports(String key) {
    final flag = capabilities is Map ? capabilities[key] : null;
    return flag == true ||
        flag is Map && flag['supported'] == true ||
        capabilities is List && capabilities.contains(key) ||
        parameters is List && parameters.contains(key) ||
        row['supports_$key'] == true;
  }

  return ModelCapabilities(
    contextLength:
        ModelCapabilities.tokenLimit(row['context_length']) ??
        ModelCapabilities.tokenLimit(row['context_window']),
    maxInputTokens:
        ModelCapabilities.tokenLimit(row['inputTokenLimit']) ??
        ModelCapabilities.tokenLimit(row['max_input_tokens']),
    maxOutputTokens:
        ModelCapabilities.tokenLimit(row['outputTokenLimit']) ??
        ModelCapabilities.tokenLimit(row['max_output_tokens']) ??
        ModelCapabilities.tokenLimit(row['max_tokens']) ??
        ModelCapabilities.tokenLimit(
          route is Map ? route['max_completion_tokens'] : null,
        ),
    vision:
        supports('vision') ||
        supports('image_input') ||
        inputs is List && inputs.any((m) => m == 'image' || m == 'IMAGE'),
    decisionImageInput: decisions && inputs is List
        ? inputs.contains('image')
        : null,
    reasoning:
        supports('reasoning') ||
        supports('reasoning_effort') ||
        supports('thinking') ||
        row['thinking'] == true,
  );
}
