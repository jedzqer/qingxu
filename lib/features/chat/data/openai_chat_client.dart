import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../domain/chat_models.dart';
import '../domain/model_client.dart';
import '../domain/model_providers.dart';
import 'reading_sample.dart';

part 'model_listing.dart';
part 'text_protocols.dart';
part 'native_blocks.dart';
part 'response_items.dart';
part 'token_usage.dart';

class OpenAiChatClient implements ModelClient {
  const OpenAiChatClient();

  static const _idleTimeout = Duration(seconds: 120);
  static const _responseLimit = 4 * 1024 * 1024;

  @override
  Future<ModelReply> complete({
    required ApiSettings settings,
    required List<ModelMessage> messages,
    required List<ToolDefinition> tools,
    required ChatCancellation cancellation,
    required void Function(String delta) onText,
  }) async {
    cancellation.check();
    if (!settings.capabilities.vision &&
        messages.any((m) => m.attachments.isNotEmpty)) {
      throw const ChatException('当前模型未启用视觉能力，无法发送图片或 PDF。');
    }
    final base = settings.baseUrl.replaceFirst(RegExp(r'/+$'), '');
    if (base == ApiSettings.demoUrl ||
        base == '${ApiSettings.demoUrl}/chat/completions') {
      return _demo(cancellation, onText, messages.lastOrNull?.text);
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    unawaited(cancellation.whenStopped.then((_) => client.close(force: true)));
    try {
      final endpoint = _endpoint(base, settings);
      final payload = settings.format == ApiFormat.chatCompletions
          ? {
              'model': settings.model,
              'stream': true,
              'stream_options': {'include_usage': true},
              (endpoint.host == 'api.openai.com'
                      ? 'max_completion_tokens'
                      : 'max_tokens'):
                  ?settings.capabilities.maxOutputTokens,
              if (settings.isDeepSeek && settings.capabilities.reasoning)
                'thinking': {
                  'type': settings.useThinking ? 'enabled' : 'disabled',
                },
              'reasoning_effort': ?settings.requestEffort,
              if (!settings.useThinking)
                'temperature': ?settings.preferences.temperature,
              'messages': messages.map(_encodeMessage).toList(),
              if (tools.isNotEmpty)
                'tools': [
                  for (final tool in tools)
                    {
                      'type': 'function',
                      'function': {
                        'name': tool.name,
                        'description': tool.description,
                        'parameters': tool.parameters,
                      },
                    },
                ],
            }
          : _textRequest(settings, messages, tools);
      final key = messages.firstOrNull?.promptCacheKey;
      switch (settings.format) {
        case ApiFormat.chatCompletions:
          // Other vendor presets share the chat schema but may reject
          // OpenAI-specific routing parameters.
          if (key != null &&
              !settings.isDeepSeek &&
              (endpoint.host == 'api.openai.com' ||
                  ProviderPreset.forEndpoint(base) == null)) {
            payload['prompt_cache_key'] = key;
          }
        case ApiFormat.responses:
          if (key != null) payload['prompt_cache_key'] = key;
        case ApiFormat.anthropic:
          if (key != null || endpoint.host == 'api.anthropic.com') {
            payload['cache_control'] = {'type': 'ephemeral'};
          }
        case ApiFormat.gemini:
          break;
      }
      late HttpClientResponse response;
      while (true) {
        cancellation.check();
        final request = await client.postUrl(endpoint).timeout(_idleTimeout);
        request.followRedirects = false;
        request.headers.contentType = ContentType.json;
        request.headers.set(
          HttpHeaders.acceptHeader,
          'text/event-stream, application/json',
        );
        _setHeaders(request.headers, settings);
        request.add(utf8.encode(jsonEncode(payload)));
        response = await request.close().timeout(_idleTimeout);
        if (response.statusCode >= 200 && response.statusCode < 300) break;
        if (const {400, 413, 422}.contains(response.statusCode)) {
          final rejected = await _rejectedOption(response);
          // Retry only explicit unsupported optional fields, at most once
          // per field, before any response text or tool execution.
          if (rejected != null && payload.remove(rejected) != null) continue;
        }
        if (const {400, 413, 415, 422}.contains(response.statusCode) &&
            messages.any((message) => message.attachments.isNotEmpty)) {
          throw ChatException(
            '请求被拒绝（HTTP ${response.statusCode}）。请检查模型是否支持图片或 PDF，以及文件大小。',
          );
        }
        throw ChatException(_statusMessage(response.statusCode));
      }
      var bytes = 0;
      final body = response
          .timeout(_idleTimeout)
          .map((chunk) {
            cancellation.check();
            bytes += chunk.length;
            if (bytes > _responseLimit) throw const ChatException('回复超过大小上限。');
            return chunk;
          })
          .transform(utf8.decoder);

      final reply = _ReplyBuilder(onText, settings.format);
      final mimeType = response.headers.contentType?.mimeType;
      if (mimeType == 'application/json' ||
          (mimeType?.endsWith('+json') ?? false)) {
        reply.add(await body.join(), streamed: false);
      } else {
        var done = false;
        await for (final event in _events(body)) {
          if (event.trim() == '[DONE]') {
            done = settings.format == ApiFormat.chatCompletions;
            break;
          }
          reply.add(event, streamed: true);
          if (settings.format != ApiFormat.chatCompletions &&
              settings.format != ApiFormat.gemini &&
              reply.finishReason != null) {
            break;
          }
        }
        cancellation.check();
        if (!done && reply.finishReason == null) {
          throw const ChatException('回复连接意外中断，请重试。');
        }
      }
      cancellation.check();
      return reply.build();
    } on TimeoutException {
      cancellation.check();
      throw const ChatException('请求超时，请检查网络后重试。');
    } on IOException {
      cancellation.check();
      throw const ChatException('无法连接到 API，请检查地址和网络。');
    } on FormatException {
      throw const ChatException('API 返回格式不兼容，请检查协议和服务地址。');
    } on ArgumentError {
      throw const ChatException('API 地址或密钥格式无效。');
    } finally {
      client.close(force: true);
    }
  }

  // Inspect only bounded structured errors. Never expose an error body,
  // which can echo private messages. Do not retry arbitrary 4xx responses.
  Future<String?> _rejectedOption(HttpClientResponse response) async {
    try {
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 5))) {
        if (bytes.length + chunk.length > 16384) return null;
        bytes.add(chunk);
      }
      final body = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (body is! Map || body['error'] is! Map) return null;
      final error = body['error'] as Map;
      final message = error['message'];
      if (error['code'] == 'context_length_exceeded' ||
          message is String &&
              RegExp(
                r'maximum context length|context window exceeded|prompt is too long|input token count .* exceeds',
                caseSensitive: false,
              ).hasMatch(message)) {
        throw const ContextOverflow();
      }
      if (response.statusCode == 413) return null;
      final unsupported =
          const {
            'unsupported_parameter',
            'unknown_parameter',
          }.contains(error['code']) ||
          message is String &&
              RegExp(
                r'not supported|unsupported|unknown parameter|unrecognized|not permitted|unexpected keyword|does not support',
                caseSensitive: false,
              ).hasMatch(message);
      if (!unsupported) return null;
      if (error['param'] == 'tools' ||
          message is String &&
              RegExp(
                r'\b(tools?|tool_calls?|function_calling)\b',
                caseSensitive: false,
              ).hasMatch(message)) {
        throw const ChatException('当前模型或服务不支持工具调用，请切换模型或服务。');
      }
      for (final key in [
        'stream_options',
        'prompt_cache_key',
        'cache_control',
      ]) {
        if (error['param'] == key ||
            message is String && message.contains(key)) {
          return key;
        }
      }
      return null;
    } on FormatException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  Stream<String> _events(Stream<String> body) async* {
    final data = <String>[];
    await for (final line in body.transform(const LineSplitter())) {
      if (line.isEmpty && data.isNotEmpty) {
        yield data.join('\n');
        data.clear();
      } else if (line.startsWith('data:')) {
        final value = line.substring(5);
        data.add(value.startsWith(' ') ? value.substring(1) : value);
      }
    }
    if (data.isNotEmpty) yield data.join('\n');
  }

  Map<String, Object?> _encodeMessage(ModelMessage message) => {
    'role': message.role.name,
    'content': message.toolCalls.isNotEmpty && message.text.isEmpty
        ? null
        : _content(message, ApiFormat.chatCompletions),
    if (message.toolCallId != null) 'tool_call_id': message.toolCallId,
    if (message.reasoning != null) 'reasoning_content': message.reasoning,
    if (message.toolCalls.isNotEmpty)
      'tool_calls': [
        for (final call in message.toolCalls)
          {
            'id': call.id,
            'type': 'function',
            'function': {'name': call.name, 'arguments': call.arguments},
          },
      ],
  };

  String _statusMessage(int status) => switch (status) {
    400 || 422 => 'API 拒绝了请求（HTTP $status）。请检查模型名称和请求参数。',
    401 || 403 => 'API 未授权（HTTP $status）。请检查 API Key 和模型权限。',
    404 => '未找到接口或模型（HTTP 404）。请检查 API 地址及模型名称。',
    429 => 'API 请求受限（HTTP 429）。请检查额度或稍后重试。',
    >= 300 && < 400 => 'API 要求重定向（HTTP $status）。请填写最终的 API 地址。',
    _ => 'API 请求失败（HTTP $status）。',
  };
}

class _ReplyBuilder {
  _ReplyBuilder(this._onText, this.format);

  final ApiFormat format;
  final void Function(String) _onText;
  final _text = StringBuffer();
  final _reasoning = StringBuffer();
  bool _hasReasoning = false;
  final _summaryDeltas = <int, StringBuffer>{};
  final _calls = <int, _ToolCallParts>{};
  final _native = <Map<String, dynamic>>[];
  final _nativeCalls = <ToolCall>[];
  final _claudeBlocks = _ClaudeBlocks();
  final _responseItems = <int, Map<String, dynamic>>{};
  final _usage = _UsageReader();
  String? finishReason;

  void _emit(Object? text) {
    if (text is String && text.isNotEmpty) {
      _text.write(text);
      _onText(text);
    }
  }

  void add(String json, {required bool streamed}) {
    final data = jsonDecode(json);
    if (data is! Map<String, dynamic>) throw const FormatException();
    if (data['error'] != null) throw const ChatException('API 在生成过程中报告错误。');
    _usage.add(format, data);
    switch (format) {
      case ApiFormat.responses:
        return _responses(data, streamed);
      case ApiFormat.anthropic:
        return _anthropic(data, streamed);
      case ApiFormat.gemini:
        return _gemini(data);
      case ApiFormat.chatCompletions:
        break;
    }
    final choices = data['choices'];
    if (choices == null && data['usage'] is Map) return;
    if (choices is! List) throw const FormatException();
    if (choices.isEmpty) return; // Some endpoints include a usage-only chunk.
    final choice = choices.first;
    if (choice is! Map<String, dynamic>) throw const FormatException();
    final reason = choice['finish_reason'];
    if (reason is String) finishReason = reason;
    final message = choice[streamed ? 'delta' : 'message'];
    if (message == null && finishReason != null) return;
    if (message is! Map<String, dynamic>) throw const FormatException();

    _emit(message['content'] ?? message['refusal']);
    final reasoning = message['reasoning_content'] ?? message['reasoning'];
    if (reasoning is String) {
      _hasReasoning = true;
      _reasoning.write(reasoning);
    }

    final calls = message['tool_calls'];
    if (calls == null) return;
    if (calls is! List) throw const FormatException();
    for (var position = 0; position < calls.length; position++) {
      final entry = calls[position];
      if (entry is! Map<String, dynamic>) throw const FormatException();
      final index = entry['index'] ?? position;
      if (index is! int || index < 0 || index >= 8) {
        throw const ChatException('工具调用过多或返回格式不兼容。');
      }
      final type = entry['type'];
      if (type != null && type != 'function') {
        throw const ChatException('API 返回了不支持的工具类型。');
      }
      final parts = _calls.putIfAbsent(index, _ToolCallParts.new);
      final id = entry['id'];
      if (id is String && id.isNotEmpty) parts.id = id;
      final function = entry['function'];
      if (function is! Map<String, dynamic>) continue;
      final name = function['name'];
      if (name is String) parts.name.write(name);
      final arguments = function['arguments'];
      if (arguments is String) parts.arguments.write(arguments);
    }
  }

  ModelReply build() {
    final ordered = _calls.keys.toList()..sort();
    final calls = [
      ..._nativeCalls,
      for (final index in ordered) _calls[index]!.build(),
    ];
    if (calls.map((call) => call.id).toSet().length != calls.length) {
      throw const ChatException('API 返回了重复的工具调用编号。');
    }
    if (finishReason == 'content_filter') {
      throw const ChatException('回复被服务商的内容过滤拦截。');
    }
    if (finishReason == 'length') {
      throw const ChatException('回复已达到模型的输出长度上限。');
    }
    if (finishReason == 'tool_calls' && calls.isEmpty) {
      throw const ChatException('API 没有返回完整的工具调用。');
    }
    if (_text.isEmpty && calls.isEmpty) {
      throw const ChatException('模型没有返回可显示的回复。');
    }
    return ModelReply(
      _text.toString(),
      calls,
      usage: _usage.result,
      native: List.unmodifiable(_native),
      reasoning: _hasReasoning || _reasoning.isNotEmpty
          ? _reasoning.toString()
          : null,
    );
  }
}

class _ToolCallParts {
  String? id;
  final name = StringBuffer();
  final arguments = StringBuffer();

  ToolCall build() {
    final callId = id;
    if (callId == null || name.isEmpty) {
      throw const ChatException('API 没有返回完整的工具调用。');
    }
    return ToolCall(callId, name.toString(), arguments.toString());
  }
}

Future<ModelReply> _demo(
  ChatCancellation cancellation,
  void Function(String) onText,
  String? prompt,
) async {
  final sample = switch (prompt?.split('\n\n[消息时间：').first) {
    '阅读示例' => readingSample,
    '流程示例' => processSample,
    _ => null,
  };
  if (sample != null) {
    for (var start = 0; start < sample.length; start += 8) {
      await Future<void>.delayed(const Duration(milliseconds: 55));
      cancellation.check();
      onText(sample.substring(start, (start + 8).clamp(0, sample.length)));
    }
    return ModelReply(sample, const []);
  }
  const phrases = [
    '薄荷色的钟摆把星期三折成纸船，窗台上的雨滴开始练习倒数。',
    '第七颗纽扣打开一扇小门，里面住着三公里长的午后。',
    '橘子推着月亮经过车站，广播里传来一阵透明的脚步声。',
    '半杯星光换了两张车票，目的地是一朵还没睡醒的云。',
  ];
  final reply = StringBuffer();
  for (var i = 0; i < 24; i++) {
    final text =
        (i > 0 && i % 3 == 0 ? '\n\n' : '') + phrases[i % phrases.length];
    for (final char in text.split('')) {
      await Future<void>.delayed(const Duration(milliseconds: 32));
      cancellation.check();
      reply.write(char);
      onText(char);
    }
  }
  return ModelReply(reply.toString(), const []);
}
