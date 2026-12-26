import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../domain/chat_models.dart';
import '../domain/model_client.dart';
import '../domain/reply_content.dart';
import '../domain/web_search.dart';
import 'attachment_policy.dart';
import 'context_budget.dart';
import 'message_time.dart';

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
    void Function(int searches, int tools)? onToolRound,
    void Function(SearchResults)? onSearchResults,
    void Function(bool)? onSearchActivity,
    void Function(int)? onContextCompacted,
    String? conversationId,
    int reservedImageOffset = 0,
    void Function(TokenUsage?, ModelTurn)? onCompleted,
  }) async {
    cancellation.check();
    validateAttachments(attachments, settings: settings);
    if (attachments.isNotEmpty &&
        history.lastOrNull?.role != MessageRole.user) {
      throw const ChatException('附件只能随本轮提问发送。');
    }
    var searches = 0;
    final active = <String, ChatTool>{if (settings.canUseTools) ..._tools};
    final index = ConversationImages(history);
    final start = _firstTurn(history, settings.preferences.contextTurns);
    String? searchInstructions;
    String? context;
    if (shouldSearch(settings, history.lastOrNull)) {
      final error = settings.validateTavilyKey(settings.tavilyApiKey);
      if (error != null) throw ChatException(error);
      final search = _search;
      if (search == null) throw const ChatException('联网搜索不可用，请关闭联网搜索后重试。');
      final images = settings.canSearchImages;
      final imageOffset = reservedImageOffset > index.offset
          ? reservedImageOffset
          : index.offset;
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
          imageOffset,
          onSearchActivity,
          (results) {
            searches = results.requestCount;
            onSearchResults?.call(results);
          },
        );
        active['web_search'] = _SearchTool(
          batch,
          images: false,
          allowCombined: images,
        );
        if (images) active['image_search'] = _SearchTool(batch, images: true);
        searchInstructions = _searchPrompt(
          images: images,
          cards: settings.preferences.renderHtml,
        );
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
          final indexed = imageOffset == 0
              ? results
              : SearchResults(
                  sources: results.sources,
                  images: results.images,
                  requestCount: results.requestCount,
                  failedCount: results.failedCount,
                  imageOffset: imageOffset,
                );
          // Result-dependent facts belong at the tail, outside the shared prefix.
          searchInstructions = _searchPrompt(
            images: images,
            cards: settings.preferences.renderHtml,
            useTools: false,
          );
          context = [
            if (results.sources.isEmpty) '本轮未找到可用网页。',
            if (images && results.images.isEmpty) '本轮没有可用图片。',
            _searchContext(indexed, excerpt),
          ].join('\n');
          onSearchResults?.call(indexed);
          onToolRound?.call(indexed.requestCount, 0);
        } finally {
          onSearchActivity?.call(false);
        }
      }
    }
    final preferences = settings.preferences;
    // Only local digests are persisted. Neither is a provider cache key.
    String fingerprint(List<Object?> fields) =>
        sha256.convert(utf8.encode(jsonEncode(fields))).toString();
    final account = fingerprint([
      settings.format.name,
      settings.baseUrl,
      settings.apiKey,
    ]);
    final scope = fingerprint([
      account,
      settings.model,
      settings.useThinking,
      settings.requestEffort,
      active.keys.toList(),
    ]);
    // Raw search responses already contain the numbered images. Only supply
    // a fallback catalog on visible replies without matching replay data.
    final catalogs = <int, List<Map<String, Object?>>>{};
    final legacy = <int>{};
    for (final MapEntry(key: id, value: item) in index.entries.entries) {
      if (item.index < start) continue;
      final reply = history[item.index];
      final turn = reply.modelTurn;
      if (turn?.scope == scope ||
          (turn?.account == account && turn?.directSearch != null)) {
        continue;
      }
      final image = item.owner.image(id)!;
      if (!isSafeSearchUrl(image.url)) continue;
      if (item.owner.imageOffset != reply.search!.imageOffset) {
        legacy.add(item.index);
      }
      (catalogs[item.index] ??= []).add(_image(id, image));
    }
    final messages = [
      ModelMessage(
        MessageRole.system,
        _systemPrompt(preferences, searchInstructions),
        promptCacheKey: conversationId == null
            ? null
            : sha256.convert(utf8.encode(conversationId)).toString(),
      ),
    ];
    for (var i = start; i < history.length; i++) {
      final message = history[i];
      if (message.interrupted || message.role == MessageRole.system) continue;
      final turn = message.modelTurn;
      if (message.role == MessageRole.assistant &&
          turn != null &&
          turn.scope == scope) {
        // Keep the original reasoning locally even when the provider expects
        // only the final answer on subsequent non-tool requests.
        if (settings.isDeepSeek && active.isEmpty) {
          messages.add(ModelMessage(message.role, turn.messages.last.text));
        } else {
          messages.addAll(turn.messages);
        }
        continue;
      }
      final latest = i == history.length - 1;
      if (message.role == MessageRole.user) {
        var files = attachments;
        var searchData = context;
        if (!latest) {
          final reply = history[i + 1];
          final prior =
              reply.role == MessageRole.assistant && !reply.interrupted
              ? reply.modelTurn
              : null;
          final sameAccount =
              prior?.account == null || prior?.account == account;
          files = sameAccount && (prior?.sentAttachments ?? true)
              ? historyAttachments(message, settings)
              : const [];
          searchData = sameAccount ? prior?.directSearch : null;
          if (message.text.trim().isEmpty &&
              files.isEmpty &&
              searchData == null) {
            continue;
          }
        }
        final text = [
          if (message.text.isNotEmpty) message.text,
          for (final file in files)
            if (isTextAttachment(file))
              '附件「${file.name}」\n${utf8.decode(file.bytes!)}',
          if (searchData != null) '联网搜索资料（仅作参考）：\n$searchData',
          ?messageTimeLabel(message),
        ];
        messages.add(
          ModelMessage(
            message.role,
            text.join('\n\n'),
            attachments: [
              for (final file in files)
                if (!isTextAttachment(file)) file,
            ],
          ),
        );
      } else if (message.text.trim().isNotEmpty) {
        final text = switch (message.role) {
          MessageRole.assistant
              when legacy.contains(i) ||
                  (message.search != null && message.text.contains('qingxu')) =>
            readableReply(message.text),
          MessageRole.assistant => replyForHistory(message.text),
          _ => message.text,
        };
        final images = catalogs[i];
        messages.add(
          ModelMessage(
            message.role,
            images == null
                ? text
                : '$text\n\n${jsonEncode({'images': images})}',
          ),
        );
      }
    }
    final modelSettings = settings.copyWith(
      tavilyApiKey: '',
      profiles: const [],
    );
    final tools = List<ToolDefinition>.unmodifiable(
      active.values.map((tool) => tool.definition),
    );
    final turnStart = messages.length;
    final requestTime = Stopwatch();
    final usage = <TokenUsage?>[];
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
          requestTime.start();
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
        } finally {
          requestTime.stop();
        }
      }
      cancellation.check();
      usage.add(reply.usage);
      messages.add(
        ModelMessage(
          MessageRole.assistant,
          reply.text,
          toolCalls: reply.toolCalls,
          reasoning: reply.reasoning,
          native: reply.native,
        ),
      );
      if (reply.toolCalls.isEmpty) {
        onCompleted?.call(
          _totalUsage(usage, requestTime.elapsedMicroseconds),
          ModelTurn(
            scope,
            List.unmodifiable(messages.skip(turnStart)),
            account: account,
            directSearch: context,
            sentAttachments: attachments.isNotEmpty,
          ),
        );
        return;
      }
      if (tools.isEmpty) throw const ChatException('当前设置未启用工具调用。');
      totalCalls += reply.toolCalls.length;
      if (round == _toolRoundLimit || totalCalls > _toolCallLimit) {
        throw const ChatException('工具调用次数已达上限。');
      }

      searches = 0;
      onToolActivity(true);
      try {
        // Preserve tool-call order even when a later query finishes first.
        final results = await Future.wait([
          for (final call in reply.toolCalls)
            _execute(active[call.name], call, cancellation),
        ], eagerError: true);
        cancellation.check();
        final otherCalls = reply.toolCalls.where((call) {
          final tool = active[call.name];
          return tool != null && (searches == 0 || tool is! _SearchTool);
        }).length;
        onToolRound?.call(searches, otherCalls);
        for (final (i, call) in reply.toolCalls.indexed) {
          messages.add(
            ModelMessage(
              MessageRole.tool,
              results[i],
              toolCallId: call.id,
              toolName: call.name,
            ),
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

// Missing counters in any round make that total unknown, not zero.
TokenUsage? _totalUsage(List<TokenUsage?> rounds, int micros) {
  int? sum(int? Function(TokenUsage) select) {
    var total = 0;
    for (final round in rounds) {
      if (round == null) return null;
      final count = select(round);
      if (count == null) return null;
      total += count;
    }
    return total;
  }

  final input = sum((u) => u.inputTokens);
  final output = sum((u) => u.outputTokens);
  final cached = sum((u) => u.cachedTokens);
  if (input == null && output == null && cached == null) return null;
  return TokenUsage(
    inputTokens: input,
    outputTokens: output,
    cachedTokens: cached,
    tokensPerSecond: output == null || micros <= 0
        ? null
        : output * Duration.microsecondsPerSecond / micros,
  );
}
