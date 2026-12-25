import 'dart:async';
import 'dart:convert';

import '../domain/chat_models.dart';
import '../domain/model_client.dart';
import '../domain/reply_content.dart';
import '../domain/web_search.dart';
import 'attachment_policy.dart';
import 'context_budget.dart';

part 'chat_prompts.dart';
part 'search_tools.dart';

bool shouldSearch(ApiSettings settings, ChatMessage? message) =>
    settings.canSearch &&
    message != null &&
    message.role == MessageRole.user &&
    !message.interrupted &&
    message.text.trim().isNotEmpty;

abstract interface class ChatTool {
  ToolDefinition get definition;
  Future<Object?> execute(
    Map<String, Object?> arguments,
    ChatCancellation cancellation,
  );
}

class CurrentTimeTool implements ChatTool {
  const CurrentTimeTool();

  @override
  ToolDefinition get definition => const ToolDefinition(
    'get_local_time',
    'Get the current date, time, and UTC offset on the user’s device.',
    {'type': 'object', 'properties': {}, 'additionalProperties': false},
  );

  @override
  Future<Object?> execute(
    Map<String, Object?> arguments,
    ChatCancellation cancellation,
  ) async {
    if (arguments.isNotEmpty) throw const FormatException();
    final now = DateTime.now();
    return {
      'local_time': now.toIso8601String(),
      'utc_time': now.toUtc().toIso8601String(),
      'utc_offset_minutes': now.timeZoneOffset.inMinutes,
    };
  }
}

class ChatEngine {
  ChatEngine(this._client, Iterable<ChatTool> tools, {this._search})
    : _tools = {for (final tool in tools) tool.definition.name: tool};

  final ModelClient _client;
  final WebSearchClient? _search;
  final Map<String, ChatTool> _tools;
  static const _toolCallLimit = 8;
  static const _toolRoundLimit = 4;

  Future<void> generate({
    required ApiSettings settings,
    required List<ChatMessage> history,
    List<ChatAttachment> attachments = const [],
    required ChatCancellation cancellation,
    required void Function(String) onText,
    required void Function(bool) onToolActivity,
    void Function(SearchResults)? onSearchResults,
    void Function(bool)? onSearchActivity,
    void Function(int)? onContextCompacted,
  }) async {
    cancellation.check();
    validateAttachments(attachments, settings: settings);
    if (attachments.isNotEmpty &&
        history.lastOrNull?.role != MessageRole.user) {
      throw const ChatException('附件只能随本轮提问发送。');
    }
    final active = <String, ChatTool>{if (settings.canUseTools) ..._tools};
    String? searchInstructions;
    String? context;
    if (shouldSearch(settings, history.lastOrNull)) {
      final error = settings.validateTavilyKey(settings.tavilyApiKey);
      if (error != null) throw ChatException(error);
      final search = _search;
      if (search == null) throw const ChatException('联网搜索不可用，请关闭联网搜索后重试。');
      final images = settings.canSearchImages;
      final limits = settings.capabilities;
      final window = limits.maxInputTokens ?? limits.contextLength;
      final excerpt = window == null
          ? 1200
          : (window ~/ (settings.canUseTools ? 48 : 24)).clamp(40, 1200);
      if (settings.canUseTools) {
        final batch = _SearchBatch(
          search,
          settings.tavilyApiKey,
          excerpt,
          onSearchActivity,
          onSearchResults,
        );
        active['web_search'] = _SearchTool(
          batch,
          images: false,
          allowCombined: images,
        );
        if (images) active['image_search'] = _SearchTool(batch, images: true);
        searchInstructions = _searchPrompt(images: images);
      } else {
        // Providers without function calls keep their direct search. Do not
        // send history, attachments or prompt instructions to the search API.
        onSearchActivity?.call(true);
        try {
          final found = await search.search(
            apiKey: settings.tavilyApiKey,
            query: history.last.text.trim(),
            includeImages: images,
            cancellation: cancellation,
          );
          cancellation.check();
          final results = images
              ? found
              : SearchResults(sources: found.sources);
          searchInstructions = _searchPrompt(images: images, results: results);
          context = _searchContext(results, excerpt);
          onSearchResults?.call(results);
        } finally {
          onSearchActivity?.call(false);
        }
      }
    }
    final preferences = settings.preferences;
    final messages = [
      ModelMessage(
        MessageRole.system,
        _systemPrompt(preferences, searchInstructions),
      ),
    ];
    // Files in a restored history belong to the device. Only explicitly
    // selected files for this request may be passed to a provider.
    final start = _firstTurn(history, preferences.contextTurns);
    for (var i = start; i < history.length; i++) {
      final message = history[i];
      if (message.interrupted || message.role == MessageRole.system) continue;
      if (i == history.length - 1 &&
          (attachments.isNotEmpty || context != null)) {
        final text = [
          if (message.text.isNotEmpty) message.text,
          for (final file in attachments)
            if (isTextAttachment(file))
              '附件「${file.name}」\n${utf8.decode(file.bytes!)}',
          if (context != null) '联网搜索资料（仅作参考）：\n$context',
        ];
        messages.add(
          ModelMessage(
            message.role,
            text.join('\n\n'),
            attachments: [
              for (final file in attachments)
                if (!isTextAttachment(file)) file,
            ],
          ),
        );
      } else if (message.text.trim().isNotEmpty) {
        final text = switch (message.role) {
          MessageRole.assistant when message.search != null => readableReply(
            message.text,
          ),
          MessageRole.assistant => replyForHistory(message.text),
          _ => message.text,
        };
        messages.add(ModelMessage(message.role, text));
      }
    }
    final modelSettings = settings.copyWith(
      tavilyApiKey: '',
      profiles: const [],
    );
    final tools = List<ToolDefinition>.unmodifiable(
      active.values.map((tool) => tool.definition),
    );
    var totalCalls = 0;
    var hasText = false;
    var retry = false;

    for (var round = 0; round <= _toolRoundLimit; round++) {
      cancellation.check();
      var firstDelta = true;
      late ModelReply reply;
      while (true) {
        final plan = fitContext(settings, messages, tools, retry: retry);
        if (plan.compactedTurns > 0) {
          onContextCompacted?.call(plan.compactedTurns);
        }
        final output = plan.outputLimit;
        if (settings.useThinking &&
            settings.format == ApiFormat.anthropic &&
            output != null &&
            output <= 1024) {
          throw const ChatException('当前输出上限不足以启用思考，请关闭思考或调整模型限制。');
        }
        try {
          reply = await _client.complete(
            settings: output == null
                ? modelSettings
                : modelSettings.copyWith(
                    capabilities: settings.capabilities.copyWith(
                      maxOutputTokens: output,
                    ),
                  ),
            messages: plan.messages,
            tools: tools,
            cancellation: cancellation,
            onText: (delta) {
              if (delta.isEmpty || cancellation.isStopped) return;
              if (firstDelta && hasText) onText('\n\n');
              firstDelta = false;
              hasText = true;
              onText(delta);
            },
          );
          break;
        } on ContextOverflow {
          cancellation.check();
          if (retry || !firstDelta) rethrow;
          retry = true;
        }
      }
      cancellation.check();

      if (reply.toolCalls.isEmpty) return;
      if (tools.isEmpty) throw const ChatException('当前设置未启用工具调用。');
      totalCalls += reply.toolCalls.length;
      if (round == _toolRoundLimit || totalCalls > _toolCallLimit) {
        throw const ChatException('工具调用次数已达上限。');
      }

      messages.add(
        ModelMessage(
          MessageRole.assistant,
          reply.text,
          toolCalls: reply.toolCalls,
          reasoning: reply.reasoning,
        ),
      );
      onToolActivity(true);
      try {
        // Preserve tool-call order even when a later query finishes first.
        final results = await Future.wait([
          for (final call in reply.toolCalls)
            _execute(active[call.name], call, cancellation),
        ], eagerError: true);
        cancellation.check();
        for (final (i, call) in reply.toolCalls.indexed) {
          messages.add(
            ModelMessage(MessageRole.tool, results[i], toolCallId: call.id),
          );
        }
      } finally {
        onToolActivity(false);
      }
    }
  }

  int _firstTurn(List<ChatMessage> history, int turns) {
    if (turns == 0) return 0;
    for (var i = history.length - 1; i >= 0; i--) {
      final message = history[i];
      if (message.role != MessageRole.user || message.interrupted) continue;
      turns--;
      if (turns == 0) return i;
    }
    return 0;
  }

  Future<String> _execute(
    ChatTool? tool,
    ToolCall call,
    ChatCancellation cancellation,
  ) async {
    if (tool == null) return '{"error":"Unknown tool"}';
    try {
      if (call.arguments.length > 16000) throw const FormatException();
      final arguments = jsonDecode(call.arguments);
      if (arguments is! Map<String, Object?>) throw const FormatException();
      final pending = tool.execute(arguments, cancellation);
      // The search client already owns its timeout and closes its sockets.
      // An outer timer could advance the model before its results arrive.
      final result = await Future.any([
        tool is _SearchTool
            ? pending
            : pending.timeout(const Duration(seconds: 30)),
        cancellation.whenStopped.then((_) => throw const RequestStopped()),
      ]);
      final encoded = jsonEncode(result);
      if (encoded.length > 32000) return '{"error":"Tool output too large"}';
      return encoded;
    } on RequestStopped {
      rethrow;
    } on ChatException {
      if (tool is _SearchTool) rethrow;
      return '{"error":"Tool failed"}';
    } on FormatException {
      return '{"error":"Invalid tool arguments"}';
    } on TimeoutException {
      return '{"error":"Tool timed out"}';
    } catch (_) {
      return '{"error":"Tool failed"}';
    }
  }
}
