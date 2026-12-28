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
  List<ToolDefinition> tools,
) {
  final system = history
      .where((m) => m.role == MessageRole.system)
      .map((m) => m.text)
      .join('\n\n');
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
      ..._blockOptions(settings, tools),
      'contents': _blockHistory(settings.format, history),
      if (thinking || temperature != null || output != null)
        'generationConfig': {
          'maxOutputTokens': ?output,
          'temperature': ?temperature,
          if (thinking)
            'thinkingConfig': {
              'includeThoughts': true,
              if (settings.thinkingLevel != null ||
                  settings.model.contains('gemini-3'))
                'thinkingLevel':
                    settings.thinkingLevel?.value.toUpperCase() ?? 'HIGH'
              else
                'thinkingBudget': 1024,
            },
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
      if (thinking || settings.requestEffort != null)
        'reasoning': {
          'effort': ?settings.requestEffort,
          if (thinking) 'summary': 'auto',
        },
    },
    if (system.isNotEmpty) (anthropic ? 'system' : 'instructions'): system,
    if (temperature != null)
      'temperature': anthropic ? temperature.clamp(0, 1) : temperature,
    if (anthropic) ...{
      ..._blockOptions(settings, tools),
      'messages': _blockHistory(settings.format, history),
    } else ...{
      ..._responseOptions(settings, tools),
      'input': _responseHistory(history),
    },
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
