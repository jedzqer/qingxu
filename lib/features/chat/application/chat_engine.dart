import 'dart:async';
import 'dart:convert';

import '../domain/chat_models.dart';
import '../domain/model_client.dart';
import '../domain/reply_content.dart';
import '../domain/web_search.dart';
import 'attachment_policy.dart';
import 'context_budget.dart';

part 'search_tools.dart';

const _readingPrompt = '''
你是轻叙助手。先答要点，分短段，用 Markdown 排版。只加粗关键词，代码块标注语言。已知网页用 [说明文字](https://example.org/) 链接，勿杜撰地址。
表格最多 3 列、6 行数据，每格不超过 12 个字。更长的对比用列表或对比块。
文字能说清就用正文。按需穿插原生组件，不重复正文、不堆卡片。每个 JSON 单独放进 ```qingxu 代码块，开头与结尾的 ``` 各占一行。
{"type":"steps","title":"流程","items":[["准备","说明"],["执行","说明"]]}
多步教程、流程、行程和时间线用 steps，按顺序排列，不要手写序号。每项可只写标题字符串，有时间时加在说明后，如 ["出发","步行至码头","09:00"]，无需补造时间。
{"type":"metrics","items":[["路程",3,"公里"],["难度","低"]]}
{"type":"progress","items":[["已完成",60]]}
{"type":"notice","level":"important","title":"提示标题","content":"提示内容"}
{"type":"details","title":"计算过程","content":"可折叠的 Markdown"}
metrics 单位可省。progress 仅用于已知百分比（0 到 100）。notice 级别可选 info、important、warning、success、error、summary。以上组件标题可省，紧密相关时可放入 group 的 items 数组，只组合一层。无需指定颜色或图标。
{"type":"group","items":[{"type":"metrics","items":[["总量",10]]},{"type":"progress","items":[["剩余",30]]}]}
{"type":"comparison","columns":["方案","适用场景"],"rows":[["甲","短途"],["乙","长途"]]}
{"type":"question","questions":[{"title":"出行方式？","type":"single","options":["步行","骑行"]}]}
仅在需要补充偏好时，末尾附一个可跳过的问卷，单选 single 或多选 multiple，不等待提交。''';

const _htmlPrompt = '''
优先用 Markdown 和原生组件。需要特殊视觉排版或用户要求时可用 HTML，开头标记和结尾的 ``` 各占一行，直接写 HTML，不套 JSON：
- 自定义示意图等可在正文中插入 ```html-card 围栏代码块，使用适配窄屏的 HTML 片段和简洁的内联样式，少用色块。
- 完整报告、复杂布局或动画演示用普通 ```html 代码块，用户点击后全屏预览。讲解运动轨迹、流程或多阶段变化时，若动态演示更直观，主动提供含 title、style 和 body 的响应式完整页面，用 CSS @keyframes 和 transform 演示，配上文字说明，兼顾减少动画偏好。
预览仅支持离线 HTML 和 CSS，不使用脚本、外部资源、图片、链接、表单或 iframe。''';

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
    String? instructions;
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
        instructions = _searchPrompt(images: images);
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
          instructions = _searchPrompt(images: images, results: results);
          context = _searchContext(results, excerpt);
          onSearchResults?.call(results);
        } finally {
          onSearchActivity?.call(false);
        }
      }
    }
    final preferences = settings.preferences;
    final prompt = preferences.customPrompt.trim();
    final messages = [
      ModelMessage(
        MessageRole.system,
        [
          _readingPrompt,
          if (preferences.renderHtml) _htmlPrompt,
          if (prompt.isNotEmpty) prompt,
        ].join('\n\n'),
      ),
    ];
    // Files in a restored history belong to the device. Only explicitly
    // selected files for this request may be passed to a provider.
    final start = _firstTurn(history, preferences.contextTurns);
    for (var i = start; i < history.length; i++) {
      final message = history[i];
      if (message.interrupted || message.role == MessageRole.system) continue;
      if (i == history.length - 1 &&
          (attachments.isNotEmpty || instructions != null)) {
        final text = [
          if (message.text.isNotEmpty) message.text,
          for (final file in attachments)
            if (isTextAttachment(file))
              '附件「${file.name}」\n${utf8.decode(file.bytes!)}',
          // Keep the shared system/history prefix stable across toggles.
          ?instructions,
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
        final text = message.search == null
            ? message.text
            : readableReply(message.text);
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
