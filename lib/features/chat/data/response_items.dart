part of 'openai_chat_client.dart';

Map<String, Object?> _responseOptions(
  ApiSettings settings,
  List<ToolDefinition> tools,
) => {
  // Older Responses endpoints need the explicit opt-in with store: false.
  if (settings.useThinking) 'include': ['reasoning.encrypted_content'],
  if (tools.isNotEmpty)
    'tools': [
      for (final tool in tools)
        {
          'type': 'function',
          'name': tool.name,
          'description': tool.description,
          'parameters': tool.parameters,
          // Local tools validate their own arguments and accept optional keys.
          'strict': false,
        },
    ],
};

List<Object> _responseHistory(List<ModelMessage> history) => [
  for (final message in history)
    if (message.role == MessageRole.tool)
      {
        'type': 'function_call_output',
        'call_id': message.toolCallId,
        'output': message.text,
      }
    else if (message.role == MessageRole.assistant && message.native.isNotEmpty)
      ...message.native
    else if (message.role != MessageRole.system) ...[
      if (message.text.isNotEmpty || message.toolCalls.isEmpty)
        {
          'role': message.role.name,
          'content': _content(message, ApiFormat.responses),
        },
      for (final call in message.toolCalls)
        {
          'type': 'function_call',
          'call_id': call.id,
          'name': call.name,
          'arguments': call.arguments,
        },
    ],
];

extension _ResponseItems on _ReplyBuilder {
  void _responses(Map<String, dynamic> data, bool streamed) {
    if (!streamed) {
      _completeResponse(data);
      return;
    }
    switch (data['type']) {
      case 'response.reasoning_summary_text.delta':
        if (data['delta'] case String delta) {
          final index = data['output_index'] ?? 0;
          if (index is int) {
            _summaryDeltas.putIfAbsent(index, StringBuffer.new).write(delta);
          }
        }
      case 'response.output_text.delta' || 'response.refusal.delta':
        _emit(data['delta']);
      case 'response.output_item.added' || 'response.output_item.done':
        final index = data['output_index'];
        final item = data['item'];
        if (index is! int || index < 0 || item is! Map<String, dynamic>) {
          throw const FormatException();
        }
        // The initial reasoning item can contain incomplete ciphertext.
        if (data['type'] == 'response.output_item.done' ||
            item['type'] == 'function_call') {
          _responseItems[index] = item;
        }
      case 'response.function_call_arguments.delta' ||
          'response.function_call_arguments.done':
        final item = _responseItems[data['output_index']];
        if (item == null || item['type'] != 'function_call') return;
        if (data['arguments'] case String arguments) {
          item['arguments'] = arguments;
        } else if (data['delta'] case String delta) {
          final args = item['arguments'];
          final buffer = args is StringBuffer ? args : StringBuffer(args ?? '');
          item['arguments'] = buffer..write(delta);
        }
      case 'response.completed':
        final response = data['response'];
        if (response is! Map<String, dynamic>) throw const FormatException();
        _completeResponse(response);
        finishReason = 'stop';
      case 'response.incomplete' || 'response.failed' || 'error':
        throw const ChatException('模型未能完成回复，请检查输出长度或重试。');
    }
  }

  void _completeResponse(Map<String, dynamic> response) {
    if (response['status'] != null && response['status'] != 'completed') {
      throw const ChatException('模型未能完成回复，请检查输出长度或重试。');
    }
    // Merge by output index so parallel calls are executed once, in order.
    if (response['output'] case List output) {
      for (final (index, item) in output.indexed) {
        if (item is! Map<String, dynamic>) throw const FormatException();
        final done = _responseItems[index];
        if (item['type'] == 'reasoning' &&
            done?['encrypted_content'] is String) {
          if (item['summary'] case List parts when parts.isNotEmpty) {
            done!['summary'] = parts;
          }
          continue;
        }
        _responseItems[index] = item;
      }
    }
    final text = StringBuffer();
    for (final index in _responseItems.keys.toList()..sort()) {
      final item = _responseItems[index]!;
      switch (item['type']) {
        case 'reasoning':
          // A gateway may deliver a summary without a replayable item.
          final summary = ModelReasoning.summaryText(item['summary']);
          if (summary.isNotEmpty) _summaryDeltas[index] = StringBuffer(summary);
          // An ID alone cannot restore reasoning on a stateless endpoint.
          if (item['encrypted_content'] is String) _native.add(item);
        case 'function_call':
          if (item['arguments'] case StringBuffer args) {
            item['arguments'] = args.toString();
          }
          final id = item['call_id'];
          final name = item['name'];
          final args = item['arguments'];
          if (id is! String ||
              id.isEmpty ||
              name is! String ||
              name.isEmpty ||
              args is! String ||
              args.isEmpty ||
              (item['status'] != null && item['status'] != 'completed')) {
            throw const ChatException('API 没有返回完整的工具调用。');
          }
          _native.add(item);
          _nativeCalls.add(ToolCall(id, name, args));
        case 'message':
          final content = item['content'];
          if (content is! List ||
              (item['role'] ?? 'assistant') != 'assistant') {
            throw const FormatException();
          }
          _native.add(item);
          for (final part in content) {
            switch (part) {
              case {'type': 'output_text', 'text': String value}:
              case {'type': 'refusal', 'refusal': String value}:
                text.write(value);
            }
          }
      }
    }
    for (final index in _summaryDeltas.keys.toList()..sort()) {
      if (_reasoning.isNotEmpty) _reasoning.writeln();
      _reasoning.write(_summaryDeltas[index]);
    }
    // Gateways may send only a final snapshot or stop emitting deltas early.
    if (text.length > _text.length &&
        text.toString().startsWith(_text.toString())) {
      _emit(text.toString().substring(_text.length));
    }
  }
}
