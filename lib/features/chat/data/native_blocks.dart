part of 'openai_chat_client.dart';

Map<String, Object?> _blockOptions(
  ApiSettings settings,
  List<ToolDefinition> tools,
) {
  final enabled = settings.canUseTools && tools.isNotEmpty;
  if (settings.format == ApiFormat.anthropic) {
    return {
      // Automatic 5-minute breakpoints follow the last eligible block. Some
      // compatible gateways reject this Messages API extension.
      if (Uri.tryParse(settings.baseUrl)?.host == 'api.anthropic.com')
        'cache_control': {'type': 'ephemeral'},
      if (enabled)
        'tools': [
          for (final tool in tools)
            {
              'name': tool.name,
              'description': tool.description,
              'input_schema': tool.parameters,
            },
        ],
    };
  }
  // GenerateContent uses implicit caching. Keep the JSON Schema unchanged,
  // including constraints outside Gemini's OpenAPI Schema subset.
  return {
    if (enabled)
      'tools': [
        {
          'functionDeclarations': [
            for (final tool in tools)
              {
                'name': tool.name,
                'description': tool.description,
                'parametersJsonSchema': tool.parameters,
              },
          ],
        },
      ],
  };
}

List<Object> _blockHistory(ApiFormat format, List<ModelMessage> history) {
  final anthropic = format == ApiFormat.anthropic;
  final key = anthropic ? 'content' : 'parts';
  final messages = <Object>[];
  List<Object>? results;
  var geminiIds = <String>{};
  for (final message in history) {
    if (message.role == MessageRole.system) continue;
    if (message.role == MessageRole.tool) {
      // All parallel calls are answered in order in a single user message.
      if (results == null) {
        results = [];
        messages.add({'role': 'user', key: results});
      }
      if (anthropic) {
        results.add({
          'type': 'tool_result',
          'tool_use_id': message.toolCallId,
          'content': message.text,
        });
      } else {
        final output = jsonDecode(message.text);
        results.add({
          'functionResponse': {
            // Older models omit IDs. Never transmit a local placeholder.
            if (geminiIds.contains(message.toolCallId))
              'id': message.toolCallId,
            'name': message.toolName,
            'response': output is Map ? output : {'output': output},
          },
        });
      }
      continue;
    }
    results = null;
    final assistant = message.role == MessageRole.assistant;
    if (!anthropic && assistant) {
      geminiIds = {
        for (final part in message.native)
          if (part case {'functionCall': {'id': String id}}) id,
      };
    }
    messages.add({
      'role': assistant && !anthropic ? 'model' : message.role.name,
      key: assistant && message.native.isNotEmpty
          ? message.native
          : _content(message, format),
    });
  }
  return messages;
}

// Claude sends a block's signature separately from the thinking deltas and
// splits tool JSON at arbitrary offsets. Decode only once at block end.
class _ClaudeBlocks {
  Map<String, dynamic>? block;
  final text = StringBuffer();
  final signature = StringBuffer();
  final arguments = StringBuffer();

  Map<String, dynamic> finish() {
    final value = block;
    if (value == null) throw const FormatException();
    if (text.isNotEmpty) {
      final key = value['type'] == 'thinking' ? 'thinking' : 'text';
      final initial = value[key] ?? '';
      if (initial is! String) throw const FormatException();
      value[key] = initial + text.toString();
    }
    if (signature.isNotEmpty) value['signature'] = signature.toString();
    if (arguments.isNotEmpty) value['input'] = jsonDecode(arguments.toString());
    text.clear();
    signature.clear();
    arguments.clear();
    block = null;
    return value;
  }
}

extension _NativeBlocks on _ReplyBuilder {
  void _appendClaude(Map<String, dynamic> block) {
    if (block['type'] == 'tool_use') {
      if (block case {'id': String id, 'name': String name, 'input': Map input}
          when id.isNotEmpty && name.isNotEmpty) {
        _nativeCalls.add(ToolCall(id, name, jsonEncode(input)));
      } else {
        throw const FormatException();
      }
    }
    _native.add(block);
  }

  void _anthropic(Map<String, dynamic> data, bool streamed) {
    if (!streamed) {
      final parts = data['content'];
      if (parts is! List) throw const FormatException();
      for (final part in parts) {
        if (part is! Map<String, dynamic>) throw const FormatException();
        if (part['type'] == 'text') _emit(part['text']);
        _appendClaude(part);
      }
      _checkAnthropicStop(data['stop_reason']);
      return;
    }
    final pending = _claudeBlocks;
    switch (data['type']) {
      case 'content_block_start':
        final block = data['content_block'];
        if (block is! Map<String, dynamic> || pending.block != null) {
          throw const FormatException();
        }
        pending.block = block;
        if (block['type'] == 'text') _emit(block['text']);
      case 'content_block_delta':
        switch (data['delta']) {
          case {'type': 'text_delta', 'text': String text}:
            _emit(text);
            // Some gateways stream just text deltas, without block events.
            if (pending.block?['type'] == 'text') pending.text.write(text);
          case {'type': 'thinking_delta', 'thinking': String thinking}:
            if (pending.block?['type'] == 'thinking') {
              pending.text.write(thinking);
            }
          case {'type': 'signature_delta', 'signature': String signature}:
            if (pending.block?['type'] != 'thinking') {
              throw const FormatException();
            }
            pending.signature.write(signature);
          case {'type': 'input_json_delta', 'partial_json': String json}:
            if (pending.block?['type'] != 'tool_use') {
              throw const FormatException();
            }
            pending.arguments.write(json);
        }
      case 'content_block_stop':
        _appendClaude(pending.finish());
      case 'message_delta':
        if (data['delta'] case {'stop_reason': final reason}) {
          _checkAnthropicStop(reason);
        }
      case 'message_stop':
        if (pending.block != null) throw const FormatException();
        finishReason = 'stop';
      case 'error':
        throw const ChatException('API 在生成过程中报告错误。');
    }
  }

  void _checkAnthropicStop(Object? reason) {
    if (reason == 'max_tokens' || reason == 'model_context_window_exceeded') {
      throw const ChatException('回复已达到模型的输出长度上限。');
    }
    if (reason == 'tool_use' && _nativeCalls.isEmpty ||
        reason == 'pause_turn') {
      throw const ChatException('模型未能完成工具调用，请重试。');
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
        if (part is! Map<String, dynamic>) throw const FormatException();
        // Never merge signed parts or discard a trailing empty signature part.
        _native.add(part);
        if (part['thought'] != true) _emit(part['text']);
        if (part['functionCall'] case final call?) {
          if (call is! Map) throw const FormatException();
          final name = call['name'];
          final id = call['id'] ?? 'local_${_nativeCalls.length}';
          final args = call['args'] ?? {};
          if (name is! String ||
              name.isEmpty ||
              id is! String ||
              id.isEmpty ||
              args is! Map) {
            throw const FormatException();
          }
          _nativeCalls.add(ToolCall(id, name, jsonEncode(args)));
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
