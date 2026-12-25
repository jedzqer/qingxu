part of 'openai_chat_client.dart';

final _geminiModelId = RegExp(r'^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*$');
final _geminiSuffix = RegExp(
  r'/models(?:/[^/]+:(?:streamGenerateContent|generateContent))?$',
);

Uri _endpoint(String base, ApiSettings settings) {
  Uri append(String suffix) =>
      Uri.parse(base.endsWith(suffix) ? base : '$base$suffix');
  switch (settings.format) {
    case ApiFormat.chatCompletions:
      return append('/chat/completions');
    case ApiFormat.responses:
      return append('/responses');
    case ApiFormat.anthropic:
      return append('/messages');
    case ApiFormat.gemini:
      final model = settings.model.replaceFirst(RegExp(r'^models/'), '');
      if (!_geminiModelId.hasMatch(model)) {
        throw const ChatException('请填写有效的 Gemini 模型 ID。');
      }
      final root = base.replaceFirst(_geminiSuffix, '');
      return Uri.parse('$root/models/$model:streamGenerateContent?alt=sse');
  }
}

void _setHeaders(HttpHeaders headers, ApiSettings settings) {
  final key = settings.apiKey;
  switch (settings.format) {
    case ApiFormat.chatCompletions || ApiFormat.responses:
      if (key.isNotEmpty) {
        headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      }
    case ApiFormat.anthropic:
      headers.set('anthropic-version', '2023-06-01');
      if (key.isNotEmpty) headers.set('x-api-key', key);
    case ApiFormat.gemini:
      if (key.isNotEmpty) headers.set('x-goog-api-key', key);
  }
}

Map<String, Object?> _textRequest(
  ApiSettings settings,
  List<ModelMessage> history,
) {
  final system = history
      .where((m) => m.role == MessageRole.system)
      .map((m) => m.text)
      .join('\n\n');
  final dialogue = history.where(
    (m) => m.role == MessageRole.user || m.role == MessageRole.assistant,
  );
  final thinking = settings.useThinking;
  final output = settings.capabilities.maxOutputTokens;
  final temperature = thinking ? null : settings.preferences.temperature;
  if (settings.format == ApiFormat.gemini) {
    return {
      if (system.isNotEmpty)
        'systemInstruction': {
          'parts': [
            {'text': system},
          ],
        },
      'contents': [
        for (final message in dialogue)
          {
            'role': message.role == MessageRole.user ? 'user' : 'model',
            'parts': _content(message, settings.format),
          },
      ],
      if (thinking || temperature != null || output != null)
        'generationConfig': {
          'maxOutputTokens': ?output,
          'temperature': ?temperature,
          if (thinking)
            'thinkingConfig':
                settings.thinkingLevel != null ||
                    settings.model.contains('gemini-3')
                ? {
                    'thinkingLevel':
                        settings.thinkingLevel?.value.toUpperCase() ?? 'HIGH',
                  }
                : {'thinkingBudget': 1024},
        },
    };
  }
  final anthropic = settings.format == ApiFormat.anthropic;
  return {
    'model': settings.model,
    'stream': true,
    if (anthropic) ...{
      'max_tokens': (output ?? 4096).clamp(1, 4096),
      if (thinking)
        'thinking':
            settings.thinkingLevel != null ||
                RegExp(r'claude-(opus|sonnet)-4[.-][6-9]')
                    .hasMatch(settings.model)
            ? {'type': 'adaptive'}
            : {'type': 'enabled', 'budget_tokens': 1024},
      if (settings.thinkingLevel case final level?)
        'output_config': {'effort': level.value},
    } else ...{
      'store': false,
      'max_output_tokens': ?output,
      if (settings.requestEffort case final effort?)
        'reasoning': {'effort': effort},
    },
    if (system.isNotEmpty) (anthropic ? 'system' : 'instructions'): system,
    if (temperature != null)
      'temperature': anthropic ? temperature.clamp(0, 1) : temperature,
    (anthropic ? 'messages' : 'input'): [
      for (final message in dialogue)
        {
          'role': message.role.name,
          'content': _content(message, settings.format),
        },
    ],
  };
}

Object _content(ModelMessage message, ApiFormat format) {
  if (message.attachments.isEmpty && format != ApiFormat.gemini) {
    return message.text;
  }
  return [
    if (message.text.isNotEmpty)
      {
        if (format != ApiFormat.gemini)
          'type': format == ApiFormat.responses ? 'input_text' : 'text',
        'text': message.text,
      },
    for (final file in message.attachments) _binaryPart(file, format),
  ];
}

Map<String, Object> _binaryPart(ChatAttachment file, ApiFormat format) {
  final data = base64Encode(file.bytes!);
  String dataUrl() => 'data:${file.mimeType};base64,$data';
  switch (format) {
    case ApiFormat.chatCompletions:
      if (file.isImage) {
        return {
          'type': 'image_url',
          'image_url': {'url': dataUrl()},
        };
      }
      return {
        'type': 'file',
        'file': {'filename': file.name, 'file_data': dataUrl()},
      };
    case ApiFormat.responses:
      if (file.isImage) return {'type': 'input_image', 'image_url': dataUrl()};
      return {
        'type': 'input_file',
        'filename': file.name,
        'file_data': dataUrl(),
      };
    case ApiFormat.anthropic:
      return {
        'type': file.isImage ? 'image' : 'document',
        'source': {'type': 'base64', 'media_type': file.mimeType, 'data': data},
      };
    case ApiFormat.gemini:
      return {
        'inlineData': {'mimeType': file.mimeType, 'data': data},
      };
  }
}

extension _TextProtocols on _ReplyBuilder {
  void _responses(Map<String, dynamic> data, bool streamed) {
    if (streamed) {
      switch (data['type']) {
        case 'response.output_text.delta' || 'response.refusal.delta':
          _emit(data['delta']);
        case 'response.completed':
          // Some gateways only send a final snapshot. Never replay streamed text.
          final full = data['response'];
          if (_text.isEmpty && full is Map<String, dynamic>) {
            _responses(full, false);
          }
          finishReason = 'stop';
        case 'response.incomplete' || 'response.failed' || 'error':
          throw const ChatException('模型未能完成回复，请检查输出长度或重试。');
      }
      return;
    }
    if (data['status'] != null && data['status'] != 'completed') {
      throw const ChatException('模型未能完成回复，请检查输出长度或重试。');
    }
    final output = data['output'];
    if (output is! List) throw const FormatException();
    for (final item in output) {
      if (item case {'type': 'message', 'content': List parts}) {
        for (final part in parts) {
          switch (part) {
            case {'type': 'output_text', 'text': String text}:
              _emit(text);
            case {'type': 'refusal', 'refusal': String text}:
              _emit(text);
          }
        }
      }
    }
  }

  void _anthropic(Map<String, dynamic> data, bool streamed) {
    if (!streamed) {
      final parts = data['content'];
      if (parts is! List) throw const FormatException();
      for (final part in parts) {
        if (part case {'type': 'text', 'text': String text}) _emit(text);
      }
      _checkAnthropicStop(data['stop_reason']);
      return;
    }
    switch (data['type']) {
      case 'content_block_start':
        if (data['content_block'] case {'type': 'text', 'text': String text}) {
          _emit(text);
        }
      case 'content_block_delta':
        if (data['delta'] case {'type': 'text_delta', 'text': String text}) {
          _emit(text);
        }
      case 'message_delta':
        if (data['delta'] case {'stop_reason': final reason}) {
          _checkAnthropicStop(reason);
        }
      case 'message_stop':
        finishReason = 'stop';
      case 'error':
        throw const ChatException('API 在生成过程中报告错误。');
    }
  }

  void _checkAnthropicStop(Object? reason) {
    if (reason == 'max_tokens' || reason == 'model_context_window_exceeded') {
      throw const ChatException('回复已达到模型的输出长度上限。');
    }
    if (reason == 'tool_use' || reason == 'pause_turn') {
      throw const ChatException('模型请求了当前协议未启用的工具。');
    }
  }

  void _gemini(Map<String, dynamic> data) {
    if (data['promptFeedback'] case {'blockReason': String _}) {
      throw const ChatException('请求被服务商的内容过滤拦截。');
    }
    final candidates = data['candidates'];
    if (candidates == null || candidates is List && candidates.isEmpty) return;
    if (candidates is! List || candidates.first is! Map) {
      throw const FormatException();
    }
    final candidate = candidates.first as Map;
    if (candidate['content'] case {'parts': List parts}) {
      for (final part in parts) {
        if (part case {'text': String text} when part['thought'] != true) {
          _emit(text);
        }
      }
    }
    switch (candidate['finishReason']) {
      case null || 'FINISH_REASON_UNSPECIFIED':
        break;
      case 'STOP':
        finishReason = 'stop';
      case 'MAX_TOKENS':
        finishReason = 'length';
      default:
        throw const ChatException('模型未能完成回复，请检查内容或重试。');
    }
  }
}
