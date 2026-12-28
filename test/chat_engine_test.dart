import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/application/chat_controller.dart';
import 'package:qingxu/features/chat/application/chat_engine.dart';
import 'package:qingxu/features/chat/application/message_time.dart';
import 'package:qingxu/features/chat/data/openai_chat_client.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';
import 'package:qingxu/features/chat/domain/reply_content.dart';
import 'package:qingxu/features/chat/domain/web_search.dart';

import 'package:qingxu/features/drawing/drawing.dart';

import 'support/ping_tool.dart';
import 'support/replay.dart';

void main() {
  test('后台生成切换后保留未读状态，读取后立即续聊不阻塞或覆盖历史', () async {
    final store = _ReceiptStore();
    final chat = ChatController(store, ChatEngine(_RecordingModel(), const []));
    addTearDown(chat.dispose);
    await chat.load();
    expect(chat.send('第一条'), isTrue);
    final id = chat.selectedId!;
    expect(chat.generatingId, id);
    expect(chat.hasUnreadReply(chat.selected!), isFalse);
    chat.select(null);
    expect(chat.hasUnreadReply(chat.conversations.single), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(chat.generating, isFalse);
    expect(store.history.single.unreadReplyAt, isNotNull);
    await chat.load();
    expect(chat.hasUnreadReply(chat.conversations.single), isTrue);
    final pause = store.pause = Completer<void>();
    chat.select(id);
    expect(chat.hasUnreadReply(chat.selected!), isFalse);
    expect(chat.selected!.unreadReplyAt, isNull);
    expect(chat.send('第二条'), isTrue);
    expect(chat.generatingHere, isTrue);
    pause.complete();
    await Future<void>.delayed(Duration.zero);
    expect(store.overlap, isFalse);
    expect(store.history.single.messages, hasLength(4));
    expect(store.history.single.unreadReplyAt, isNull);
    chat.select(null);
    expect(chat.hasUnreadReply(chat.conversations.single), isFalse);
  });

  test('重新生成期间查看其他未读回复，不会把中间状态写入历史', () async {
    final store = _ReceiptStore();
    final chat = ChatController(store, ChatEngine(_RecordingModel(), const []));
    addTearDown(chat.dispose);
    await chat.load();
    expect(chat.send('第一条'), isTrue);
    final first = chat.selectedId!;
    chat.select(null);
    await Future<void>.delayed(Duration.zero);
    expect(chat.send('第二条'), isTrue);
    final second = chat.selectedId!;
    await Future<void>.delayed(Duration.zero);
    chat.retry();
    chat.select(first);
    expect(chat.hasUnreadReply(chat.conversations.first), isTrue);
    chat.select(null);
    expect(chat.hasUnreadReply(chat.conversations.last), isFalse);
    expect(store.history.first.messages.last.role, MessageRole.assistant);
    await Future<void>.delayed(Duration.zero);
    expect(store.history.map((item) => item.id), [second, first]);
    expect(store.history.first.messages.last.versions, hasLength(2));
    expect(store.history.first.unreadReplyAt, isNotNull);
    expect(store.history.last.unreadReplyAt, isNull);
    chat.select(second);
    await chat.load();
    expect(store.history.first.unreadReplyAt, isNull);
  });

  test('时间按上次标记计算，跨日、时区变化和时钟回拨立即更新', () {
    const prefs = ChatPreferences();
    final history = [
      const ChatMessage(
        MessageRole.user,
        '首次',
        createdAt: '2026-12-25T15:20:00Z',
        timeContextOffsetMinutes: 480,
      ),
      const ChatMessage(
        MessageRole.user,
        '继续',
        createdAt: '2026-12-25T15:40:00Z',
      ),
    ];
    final now = DateTime.utc(2026, 12, 25, 15, 49, 59);
    expect(messageTimeOffset([], prefs, now, 480), 480);
    expect(messageTimeOffset(history, prefs, now, 480), isNull);
    expect(
      messageTimeOffset(
        history,
        prefs,
        now.add(const Duration(seconds: 1)),
        480,
      ),
      480,
    );
    expect(messageTimeOffset(history, prefs, now, 330), 330);
    expect(
      messageTimeOffset(
        history,
        prefs,
        now.subtract(const Duration(hours: 1)),
        480,
      ),
      480,
    );
    expect(
      messageTimeOffset(
        history,
        prefs.copyWith(timeIntervalMinutes: 120),
        DateTime.utc(2026, 12, 25, 16),
        480,
      ),
      480,
    );
    expect(
      messageTimeOffset(
        history,
        prefs.copyWith(timeIntervalMinutes: 0),
        now,
        480,
      ),
      480,
    );
    expect(
      messageTimeOffset([], prefs.copyWith(timeAwareness: false), now, 480),
      isNull,
    );
  });
  const configured = ApiSettings(model: 'demo', tavilyApiKey: 'fixture');
  const conversation = [
    ChatMessage(MessageRole.user, '之前的问题'),
    ChatMessage(MessageRole.assistant, '之前的答复'),
    ChatMessage(MessageRole.user, '本轮问题'),
  ];
  Future<void> generate(
    _ScriptedModel model, {
    ApiSettings settings = configured,
    WebSearchClient? search,
    List<ChatMessage> history = conversation,
    ChatCancellation? cancellation,
    void Function(SearchResults)? results,
    void Function(bool)? activity,
    void Function(int, int)? round,
    void Function(ModelTurn)? toolResults,
    void Function(int)? compacted,
  }) => ChatEngine(model, const [], search: search).generate(
    settings: settings,
    history: history,
    cancellation: cancellation ?? ChatCancellation(),
    onText: (_) {},
    onToolActivity: (_) {},
    onSearchResults: results,
    onToolRound: round,
    onToolResults: toolResults,
    onSearchActivity: activity,
    onContextCompacted: compacted,
  );

  const painter = ApiProfile(
    name: '绘图',
    baseUrl: 'https://example.org/v1',
    model: 'art',
    apiKey: '',
    kind: ModelKind.drawing,
    drawingTool: true,
  );
  test('画图和搜索并发共用编号，工具结果仅返回描述和编号', () async {
    for (final slow in [true, false]) {
      final model = _ScriptedModel(const [
        ToolCall('draw', 'generate_image', '{"prompt":"山水"}'),
        ToolCall('find', 'image_search', '{"queries":["树"]}'),
      ]);
      final snapshots = <SearchResults>[];
      final search = _Search()
        ..results = const SearchResults(
          images: [
            SearchImage(url: 'https://example.org/tree.png', description: '树'),
          ],
        );
      await ChatEngine(
        model,
        const [],
        drawing: _Painter(slow),
        search: search,
      ).generate(
        settings: configured.copyWith(profiles: [painter]),
        history: conversation,
        cancellation: ChatCancellation(),
        onText: (_) {},
        onToolActivity: (_) {},
        reservedImageOffset: 5,
        onSearchResults: snapshots.add,
      );
      expect(snapshots.first.images, hasLength(1));
      expect(snapshots.last.images, hasLength(2));
      expect(snapshots.last.requestCount, 1);
      final id = slow ? 7 : 6;
      expect(snapshots.last.image(id)!.description, '山水');
      expect(snapshots.last.image(13 - id)!.description, '树');
      expect(
        jsonDecode(
          model.requests.last.where((m) => m.toolCallId == 'draw').single.text,
        ),
        {'id': id, 'description': '山水'},
      );
      expect(model.requests.first.first.text, contains('generate_image'));
    }
  });
  test('画图已完成但首个文字片段未到时，停止保留生成图，重试停止恢复原回复', () async {
    for (final retry in [false, true]) {
      final store = _DrawingStore(
        configured.copyWith(tavilyApiKey: '', profiles: [painter]),
      );
      if (retry) {
        store.history = [
          Conversation(
            id: 'one',
            messages: const [
              ChatMessage(MessageRole.user, '画山'),
              ChatMessage(MessageRole.assistant, '原回复'),
            ],
          ),
        ];
      }
      final model = _ScriptedModel(const [
        ToolCall('draw', 'generate_image', '{"prompt":"山"}'),
      ]);
      final chat = ChatController(
        store,
        ChatEngine(model, const [], drawing: const _Painter(false)),
      );
      addTearDown(chat.dispose);
      await chat.load();
      chat.addListener(() {
        if (chat.searchResults != null && !chat.stopping) chat.stop();
      });
      if (retry) {
        chat.select('one');
        chat.retry();
      } else {
        expect(chat.send('画山'), isTrue);
      }
      await Future<void>.delayed(Duration.zero);
      expect(chat.generating, isFalse);
      expect(model.requests, hasLength(1));
      final last = chat.selected!.messages.last;
      expect(last.text, retry ? '原回复' : '![生成图片](image://1)');
      expect(last.interrupted, !retry);
      expect(last.search?.requestCount, retry ? null : 0);
    }
  });

  test('关闭工具后不向聊天模型提供画图能力', () async {
    final model = _ScriptedModel([]);
    await ChatEngine(model, const [], drawing: _Painter(false)).generate(
      settings: const ApiSettings(model: 'demo'),
      history: conversation,
      cancellation: ChatCancellation(),
      onText: (_) {},
      onToolActivity: (_) {},
    );
    expect(model.names.single, isEmpty);
    expect(model.requests.first.first.text, isNot(contains('generate_image')));
  });

  test('多轮搜索分配新编号，旧回复的本地编号互不覆盖', () async {
    const a = SearchImage(url: 'https://example.org/a.png', description: '湖');
    const b = SearchImage(url: 'https://example.org/b.png', description: '桥');
    const history = [
      ChatMessage(MessageRole.user, '湖'),
      ChatMessage(
        MessageRole.assistant,
        '![湖](image://1)',
        search: SearchResults(images: [a]),
      ),
      ChatMessage(MessageRole.user, '桥'),
      ChatMessage(
        MessageRole.assistant,
        '![桥](image://1)',
        search: SearchResults(images: [b]),
      ),
      ChatMessage(MessageRole.user, '再搜一张'),
    ];
    final index = ConversationImages(history);
    expect(index.before(4, 1)?.image(1), a);
    expect(index.before(4, 2)?.image(2), b);
    expect(index.before(2, 2), isNull);
    for (final selected in [0, 1]) {
      final versions = ConversationImages([
        ChatMessage.fromVersions([history[1], history[3]], selected),
      ]);
      expect(versions.offset, 2);
      expect(versions.before(1, selected + 1), isNotNull);
      expect(versions.before(1, 2 - selected), isNull);
    }
    final model = _ScriptedModel([
      const ToolCall('pics', 'image_search', '{"queries":["山"]}'),
    ]);
    final search = _Search()
      ..results = const SearchResults(
        images: [
          SearchImage(url: 'https://example.org/c.png', description: '山'),
        ],
      );
    final results = <SearchResults>[];
    await generate(
      model,
      search: search,
      history: history,
      results: results.add,
    );
    expect(results.single.imageOffset, 2);
    expect(model.requests.first[3].text, '桥');
    expect(model.requests.first[4].text, contains('"id":2'));
    expect(model.requests.first[4].text, isNot(contains('image://1')));
    expect(model.requests.last.last.text, contains('"id":3'));
  });

  test('未搜索时可复用会话历史图片编号和描述', () async {
    const old = SearchResults(
      images: [
        SearchImage(url: 'https://example.org/a.png', description: '丧尸题材枪战场景'),
        SearchImage(url: 'https://example.org/b.png', description: '末世第一人称射击'),
      ],
    );
    final model = _RecordingModel();
    await ChatEngine(model, const []).generate(
      settings: configured.copyWith(searchEnabled: false),
      history: const [
        ChatMessage(MessageRole.user, '推荐游戏并搜索图片'),
        ChatMessage(
          MessageRole.assistant,
          '| 游戏 | 图片 |\n| --- | --- |\n| A | ![旧图](image://1) |',
          search: old,
        ),
        ChatMessage(MessageRole.user, '把刚才的游戏整理成表格'),
      ],
      cancellation: ChatCancellation(),
      onText: (_) {},
      onToolActivity: (_) {},
    );
    final sent = model.requests.single;
    expect(sent[2].text, contains('![旧图](image://1)'));
    expect(sent[1].text, '推荐游戏并搜索图片');
    expect(sent[2].text, contains('"id":1'));
    expect(sent[2].text, contains('丧尸题材枪战场景'));
    expect(sent.last.text, '把刚才的游戏整理成表格');
    expect(sent.first.text, isNot(contains('本会话图片复用')));
    expect(sent.first.text, isNot(contains('web_search')));
  });

  test('同一条消息在首轮和历史中保留相同的本地时间，系统前缀不变', () async {
    const first = ChatMessage(
      MessageRole.user,
      '安排',
      createdAt: '2026-12-26T02:45:00Z',
      timeContextOffsetMinutes: -210,
    );
    final model = _ScriptedModel([]);
    const offline = ApiSettings(model: 'demo');
    await generate(model, settings: offline, history: const [first]);
    await generate(
      model,
      settings: offline,
      history: const [
        first,
        ChatMessage(MessageRole.assistant, '好的'),
        ChatMessage(MessageRole.user, '继续'),
      ],
    );
    expect(model.requests.first.first.text, model.requests.last.first.text);
    expect(
      model.requests.first.last.text,
      '安排\n\n[消息时间：2026-12-25 23:15 周五 UTC-3:30]',
    );
    expect(model.requests.last[1].text, model.requests.first.last.text);
    expect(model.requests.last.last.text, '继续');
  });

  test('默认提示词和短问题能放入 600 token 的输入预算，组件示例可直接解析', () async {
    final model = _ScriptedModel([]);
    await generate(
      model,
      settings: const ApiSettings(
        model: 'demo',
        capabilities: ModelCapabilities(maxInputTokens: 600),
      ),
      history: const [ChatMessage(MessageRole.user, '如何准备徒步旅行？')],
    );
    final messages = model.requests.single;
    expect(messages.last.text, '如何准备徒步旅行？');
    final prompt = messages.first.text;
    expect(prompt, isNot(contains('轻叙')));
    expect(prompt, startsWith('你是一个 AI 助手。\n\n【默认排版】'));
    expect(prompt, contains('```html 代码块可全屏预览'));
    expect(prompt, isNot(contains('html-card')));
    expect(prompt, isNot(contains('全屏 HTML 不支持图片')));
    expect(prompt, isNot(contains('【本轮联网搜索】')));
    expect(prompt, contains('text 代码块自动渲染为原生组件'));
    expect(prompt, contains('每块至少两项，格式统一'));
    expect(prompt, contains('自动渲染以下组件'));
    expect(prompt, isNot(contains('"notice"')));
    expect(prompt, isNot(contains('"details"')));
    expect(prompt, contains('编号步骤、圆点连线、时间线'));
    expect(prompt, contains('↓'));
    expect(prompt, isNot(contains('"steps"')));
    expect(parseReply(prompt).where((block) => block is! MarkdownBlock), [
      isA<NoticeBlock>(),
      isA<DetailsBlock>(),
      isA<MetricsBlock>(),
      isA<QuestionBlock>(),
    ]);
  });

  test('旧回复中未知组件仅发送可读内容，保留用户原文、受支持组件和代码示例', () async {
    const unknown = '```qingxu\n{"type":"unknown","items":[["距离",12]]}\n```';
    const notice = '> [!TIP]\n> 带水';
    const example = '````markdown\n$unknown\n````';
    const reply = '$unknown\n$notice\n$unknown\n$example';
    const history = [
      ChatMessage(MessageRole.user, unknown),
      ChatMessage(MessageRole.assistant, reply),
      ChatMessage(MessageRole.user, '继续'),
    ];
    final model = _ScriptedModel([]);
    await generate(
      model,
      settings: const ApiSettings(model: 'demo'),
      history: history,
    );
    final messages = model.requests.single;
    expect(messages[1].text, unknown);
    expect(messages[2].text, '距离\n\n12\n$notice\n距离\n\n12\n$example');
    expect(history[1].text, reply);
  });

  test('人设在最前，按开关依次追加排版、组件、HTML、搜索，工具不能绕过开关', () async {
    final search = _Search();
    const prefs = ChatPreferences(
      customPrompt: '  你是向导。\n请用中文。  ',
      renderHtmlCards: true,
    );
    final prefixes = <String>[];
    for (final settings in [
      configured.copyWith(searchEnabled: false),
      configured.copyWith(imageSearchEnabled: false),
      configured,
    ]) {
      final model = _ScriptedModel([
        if (settings.canSearch && !settings.canSearchImages)
          const ToolCall('phantom', 'image_search', '{"queries":["山"]}'),
      ]);
      final run = generate(
        model,
        search: search,
        settings: settings.copyWith(preferences: prefs),
      );
      if (settings.canSearch && !settings.canSearchImages) {
        await expectLater(run, throwsA(isA<ChatException>()));
        expect(model.requests, hasLength(1));
      } else {
        await run;
      }
      final messages = model.requests.first;
      final prompt = messages.first.text;
      expect(messages.first.role, MessageRole.system);
      expect(prompt, isNot(contains('轻叙')));
      expect(prompt, startsWith('你是向导。\n请用中文。\n\n【默认排版】'));
      expect(prompt, isNot(contains(ChatPreferences.defaultPersona)));
      expect(prompt.indexOf('【可选组件】'), greaterThan(prompt.indexOf('【默认排版】')));
      expect(
        prompt.indexOf('【离线 HTML】'),
        greaterThan(prompt.indexOf('【可选组件】')),
      );
      expect(prompt, contains('全屏 HTML 不支持图片。卡片可通过 image://编号 引用本会话已提供的图片。'));
      prefixes.add(prompt.split('\n\n【本轮联网搜索】').first);
      expect(
        messages.skip(1).map((m) => m.text),
        conversation.map((m) => m.text),
      );
      expect(prompt.contains('web_search'), settings.canSearch);
      for (final token in [
        '图文混排',
        'image_search',
        '![图注](image://1)',
        '<img src="image://1"',
      ]) {
        expect(prompt.contains(token), settings.canSearchImages);
      }
      expect(model.names.first, [
        if (settings.canSearch) 'web_search',
        if (settings.canSearchImages) 'image_search',
      ]);
    }
    expect(search.queries, isEmpty);
    expect(prefixes[0], prefixes[1]);
    expect(prefixes[1], prefixes[2]);
  });

  test('关闭联网搜索时不提供工具，拒绝模型主动发起的调用', () async {
    final search = _Search();
    final model = _ScriptedModel(const [
      ToolCall('phantom', 'image_search', '{"queries":["山"]}'),
    ]);
    await expectLater(
      generate(
        model,
        settings: configured.copyWith(searchEnabled: false),
        search: search,
      ),
      throwsA(isA<ChatException>()),
    );
    expect(model.names.single, isEmpty);
    expect(search.queries, isEmpty);
  });

  test('关闭图片后不传配图要求，不信任搜索服务多返回的图片', () async {
    final search = _Search()
      ..results = const SearchResults(
        images: [
          SearchImage(
            url: 'https://example.org/demo.jpg',
            description: '不应发给模型',
          ),
        ],
      );
    final model = _ScriptedModel(const [
      ToolCall('web', 'web_search', '{"queries":["山"]}'),
    ]);
    await generate(
      model,
      settings: configured.copyWith(imageSearchEnabled: false),
      search: search,
      results: (found) => expect(found.images, isEmpty),
    );
    expect(search.imageRequests, [false]);
    for (final word in ['图片', '配图', 'images', '不应发给模型']) {
      expect(
        model.requests.last.map((m) => m.text).join(),
        isNot(contains(word)),
      );
    }
  });

  test('单次工具请求可同时搜网页和配图，禁图后拒绝同一参数', () async {
    for (final images in [true, false]) {
      final search = _Search()
        ..results = const SearchResults(
          sources: [SearchSource(title: '湖畔', url: 'https://example.org/page')],
          images: [
            SearchImage(url: 'https://example.org/lake.jpg', description: '湖面'),
          ],
        );
      final model = _ScriptedModel(const [
        ToolCall(
          'combined',
          'web_search',
          '{"queries":["湖"],"include_images":true}',
        ),
      ]);
      await generate(
        model,
        search: search,
        settings: configured.copyWith(imageSearchEnabled: images),
      );
      final result = model.requests.last.last.text;
      if (images) {
        expect(search.imageRequests, [true]);
        expect(result, contains('湖面'));
        expect(result, contains('湖畔'));
        expect(result, isNot(contains('lake.jpg')));
      } else {
        expect(search.queries, isEmpty);
        expect(result, contains('Invalid tool arguments'));
      }
    }
  });

  const calls = [
    ToolCall('pages', 'web_search', '{"queries":["甲","乙","甲"]}'),
    ToolCall('pictures', 'image_search', '{"queries":["乙","丙"]}'),
  ];
  test('并发检索共用查询，按发起顺序合并，来源与图片编号独立且稳定', () async {
    final search = _ParallelSearch();
    final model = _ScriptedModel(calls);
    final activity = <bool>[];
    final rounds = <(int, int)>[];
    final snapshots = <ModelTurn>[];
    final results = <SearchResults>[];
    final run = generate(
      model,
      search: search,
      activity: activity.add,
      round: (searches, tools) => rounds.add((searches, tools)),
      toolResults: snapshots.add,
      results: results.add,
    );
    await search.ready.future.timeout(const Duration(seconds: 2));
    expect(search.images, {'甲': false, '乙': true, '丙': true});
    expect(activity, [true]);
    search.finish('丙');
    search.finish('乙');
    search.finish('甲');
    await run;
    expect(activity, [true, false]);
    expect(rounds, [(3, 0)]);
    expect(snapshots.single.messages.skip(1).map((m) => m.toolName), [
      'web_search',
      'image_search',
    ]);
    expect(results.single.sources.map((s) => s.title), ['甲', '共用', '乙']);
    expect(results.single.images.map((s) => s.description), ['乙', '丙']);
    expect(model.requests, hasLength(2));
    final replies = model.requests.last.where(
      (m) => m.role == MessageRole.tool,
    );
    expect(replies.map((m) => m.toolCallId), ['pages', 'pictures']);
    final pages = jsonDecode(replies.first.text);
    expect(pages, hasLength(2));
    expect(pages[1]['sources'][0]['id'], 3);
    expect(pages[1]['sources'][1]['id'], 2);
    final pictures = jsonDecode(replies.last.text);
    expect(pictures[1]['images'][0]['id'], 2);
    expect(replies.last.text, isNot(contains('.jpg')));
  });

  test('并发中取消不会产生迟到的结果或后续模型请求', () async {
    final search = _ParallelSearch();
    final model = _ScriptedModel(calls);
    final cancellation = ChatCancellation();
    final run = generate(
      model,
      search: search,
      cancellation: cancellation,
      results: (_) => fail('不应再发布结果'),
    );
    await search.ready.future.timeout(const Duration(seconds: 2));
    cancellation.stop();
    await expectLater(run, throwsA(isA<RequestStopped>()));
    for (final key in search.images.keys) {
      search.finish(key);
    }
    await Future<void>.delayed(Duration.zero);
    expect(model.requests, hasLength(1));
  });

  test('一条搜索失败仍返回成功来源并统计次数，全部失败时报告原因', () async {
    final search = _ParallelSearch();
    final model = _ScriptedModel(calls);
    final results = <SearchResults>[];
    final run = generate(model, search: search, results: results.add);
    await search.ready.future.timeout(const Duration(seconds: 2));
    search.finish('丙');
    search._waiting['甲']!.completeError(const ChatException('暂时不可用'));
    search.finish('乙');
    await run;
    expect(results.single.requestCount, 3);
    expect(results.single.failedCount, 1);
    expect(results.single.sources.first.title, '乙');
    expect(model.requests.last.reversed.elementAt(1).text, contains('检索失败'));
    final failed = _Search()..error = const ChatException('搜索失败');
    final second = _ScriptedModel(calls);
    await expectLater(
      generate(second, search: failed),
      throwsA(same(failed.error)),
    );
    expect(second.requests, hasLength(1));
  });

  test('并发限额跨工具共用，参数错误、超额调用不收费', () async {
    final search = _Search();
    final model = _ScriptedModel(const [
      ToolCall('invalid', 'web_search', '{"queries":[" "]}'),
      ToolCall('batch', 'web_search', '{"queries":["a","b","c","d"]}'),
      ToolCall('more', 'image_search', '{"queries":["e"]}'),
    ]);
    await generate(model, search: search);
    expect(search.queries, ['a', 'b', 'c', 'd']);
    expect(search.imageRequests, everyElement(false));
    final replies = model.requests.last.where(
      (m) => m.role == MessageRole.tool,
    );
    expect(replies.first.text, contains('Invalid tool arguments'));
    expect(replies.last.text, contains('最多 4'));
  });

  test('超出输入限制时本地节选旧轮，保持新问题、最近对话和本地历史', () async {
    final model = _ScriptedModel([]);
    final history = [
      const ChatMessage(MessageRole.user, '最初约束'),
      ChatMessage(MessageRole.assistant, '过往内容🌿' * 1200),
      ...conversation,
    ];
    final counts = <int>[];
    await generate(
      model,
      history: history,
      compacted: counts.add,
      settings: const ApiSettings(
        model: 'demo',
        capabilities: ModelCapabilities(
          contextLength: 5000,
          maxInputTokens: 1400,
          maxOutputTokens: 512,
        ),
      ),
    );
    expect(counts, [1]);
    final texts = model.requests.single.map((m) => m.text).toList();
    expect(texts[1], contains('早期对话节选'));
    expect(texts[1], contains('最初约束'));
    expect(texts[1], isNot(contains('�')));
    expect(texts.skip(2), conversation.map((m) => m.text));
    expect(history[1].text, '过往内容🌿' * 1200);
    expect(model.outputs.single, 512);
  });

  test('当前问题本身超限时不截断、不调用模型', () async {
    final model = _ScriptedModel([]);
    await expectLater(
      generate(
        model,
        settings: const ApiSettings(
          model: 'demo',
          capabilities: ModelCapabilities(contextLength: 1024),
        ),
        history: [ChatMessage(MessageRole.user, '长问题' * 1000)],
      ),
      throwsA(isA<ContextOverflow>()),
    );
    expect(model.requests, isEmpty);
  });

  test('仅服务端明确拒绝上下文时重试一次，重试期间不直接搜索', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <List>[];
    server.listen((request) async {
      requests.add(
        jsonDecode(await utf8.decoder.bind(request).join())['messages'],
      );
      request.response.statusCode = 400;
      request.response.headers.contentType = ContentType.json;
      request.response.write('{"error":{"code":"context_length_exceeded"}}');
      await request.response.close();
    });
    final search = _Search();
    final run = ChatEngine(const OpenAiChatClient(), const [], search: search)
        .generate(
          settings: configured.copyWith(
            baseUrl: 'http://127.0.0.1:${server.port}/v1',
          ),
          history: conversation,
          cancellation: ChatCancellation(),
          onText: (_) => fail('不应输出'),
          onToolActivity: (_) {},
        );
    await expectLater(run, throwsA(isA<ContextOverflow>()));
    expect(requests.map((r) => r.length), [4, 2]);
    expect(requests.last.last, requests.first.last);
    expect(search.queries, isEmpty);
  });

  test('关闭、未配密钥、离线、仅发附件或不是本轮用户输入时跳过联网搜索', () {
    const settings = ApiSettings(model: 'demo', tavilyApiKey: 'fixture');
    const user = ChatMessage(MessageRole.user, '测试');
    expect(shouldSearch(settings, user), isTrue);
    for (final disabled in [
      settings.copyWith(searchEnabled: false),
      settings.copyWith(tavilyApiKey: ''),
      settings.copyWith(baseUrl: ApiSettings.demoUrl),
    ]) {
      expect(shouldSearch(disabled, user), isFalse);
    }
    for (final message in const [
      null,
      ChatMessage(MessageRole.user, '  '),
      ChatMessage(MessageRole.user, '中断', interrupted: true),
      ChatMessage(MessageRole.assistant, '旧回复'),
    ]) {
      expect(shouldSearch(settings, message), isFalse);
    }
  });

  test('服务商拒绝工具调用时直接报错，不重试或搜索', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <Map>[];
    server.listen((request) async {
      requests.add(jsonDecode(await utf8.decoder.bind(request).join()) as Map);
      request.response.statusCode = 400;
      request.response.write('{"error":{"message":"tools unsupported"}}');
      await request.response.close();
    });
    final search = _Search();
    await expectLater(
      ChatEngine(const OpenAiChatClient(), const [], search: search).generate(
        settings: configured.copyWith(
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
        ),
        history: conversation,
        cancellation: ChatCancellation(),
        onText: (_) => fail('不应输出'),
        onToolActivity: (_) {},
      ),
      throwsA(
        isA<ChatException>().having(
          (e) => e.toString(),
          '错误',
          contains('不支持工具调用'),
        ),
      ),
    );
    expect(requests.single['tools'], isNotEmpty);
    expect(search.queries, isEmpty);
  });

  test('重启后原样续接图文搜索、推理和混合附件', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <Map<String, dynamic>>[];
    server.listen((request) async {
      requests.add(jsonDecode(await utf8.decoder.bind(request).join()));
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'reasoning_content': 'reason-${requests.length}',
                if (requests.length == 1)
                  'tool_calls': [
                    {
                      'id': 'lookup',
                      'type': 'function',
                      'function': {
                        'name': 'web_search',
                        'arguments':
                            '{"queries":["lake"],"include_images":true}',
                      },
                    },
                  ]
                else
                  'content': 'done',
              },
            },
          ],
        }),
      );
      await request.response.close();
    });
    final settings = configured.copyWith(
      baseUrl: 'http://127.0.0.1:${server.port}/v1',
      capabilities: const ModelCapabilities(vision: true),
    );
    final search = _Search()
      ..results = const SearchResults(
        sources: [
          SearchSource(
            title: '介绍',
            url: 'https://example.org/page',
            content: '旧网页摘要',
          ),
        ],
        images: [
          SearchImage(url: 'https://example.org/a.jpg', description: '湖畔石桥'),
        ],
      );
    final question = ChatMessage(
      MessageRole.user,
      '介绍石桥',
      createdAt: '2026-12-26T02:45:00Z',
      timeContextOffsetMinutes: 480,
      attachments: [
        ChatAttachment(
          name: 'notes.txt',
          mimeType: 'text/plain',
          bytes: utf8.encode('旧文件内容'),
        ),
        ChatAttachment(
          name: 'pic.jpg',
          mimeType: 'image/jpeg',
          bytes: Uint8List.fromList([255, 216, 255, 1]),
        ),
        ChatAttachment(
          name: 'map.pdf',
          mimeType: 'application/pdf',
          bytes: utf8.encode('%PDF-test'),
        ),
      ],
    );
    ModelTurn? turn;
    SearchResults? found;
    Future<void> run(ApiSettings api, List<ChatMessage> history) =>
        ChatEngine(const OpenAiChatClient(), const [], search: search).generate(
          settings: api,
          history: history,
          conversationId: 'same',
          attachments: history.last.attachments,
          cancellation: ChatCancellation(),
          onText: (_) {},
          onToolActivity: (_) {},
          onCompleted: (_, value) => turn = value,
          onSearchResults: (value) => found = value,
        );
    await run(settings, [question]);
    final first = requests.last;
    final next = reloadAndContinue([
      question,
      ChatMessage(
        MessageRole.assistant,
        'done',
        modelTurn: turn,
        search: found,
      ),
    ]);
    search.results = const SearchResults();
    await run(settings, next);
    expect(search.queries, ['lake']);
    final follow = requests.last;
    expect(follow['tools'], first['tools']);
    expect(follow['prompt_cache_key'], first['prompt_cache_key']);
    final input = follow['messages'] as List;
    expect(input.take(first['messages'].length), first['messages']);
    expect(input[input.length - 2]['reasoning_content'], 'reason-2');
    final encoded = jsonEncode(input);
    for (final value in ['旧网页摘要', '湖畔石桥', '旧文件内容', '消息时间：']) {
      expect(value.allMatches(encoded), hasLength(1));
    }
    expect(encoded, isNot(contains('本会话图片复用')));
    expect(encoded, isNot(contains('a.jpg')));
    await run(settings.copyWith(apiKey: 'other'), next);
    final isolated = jsonEncode(requests.last['messages']);
    for (final value in [
      '旧网页摘要',
      '旧文件内容',
      'reason-1',
      'tool_calls',
      'base64,',
    ]) {
      expect(isolated, isNot(contains(value)));
    }
  });

  test('历史缺失、损坏和不支持的附件不妨碍其余文件，轮数限制仍生效', () async {
    final history = [
      ChatMessage(
        MessageRole.user,
        '',
        attachments: [
          const ChatAttachment(name: 'missing.txt', mimeType: 'text/plain'),
          ChatAttachment(
            name: 'invalid.txt',
            mimeType: 'text/plain',
            bytes: Uint8List.fromList([255]),
          ),
          ChatAttachment(
            name: 'image.jpg',
            mimeType: 'image/jpeg',
            bytes: Uint8List.fromList([255, 216, 255, 1]),
          ),
          ChatAttachment(
            name: 'ok.txt',
            mimeType: 'text/plain',
            bytes: utf8.encode('保留文字'),
          ),
        ],
      ),
      const ChatMessage(MessageRole.assistant, '已收到'),
      const ChatMessage(MessageRole.user, '继续'),
    ];
    final model = _ScriptedModel([]);
    for (final turns in [0, 1]) {
      await generate(
        model,
        history: history,
        settings: ApiSettings(
          model: 'demo',
          preferences: ChatPreferences(contextTurns: turns),
        ),
      );
    }
    expect(model.requests.first[1].text, '附件「ok.txt」\n保留文字');
    expect(model.requests.first[1].attachments, isEmpty);
    expect(model.requests.last.map((m) => m.text).skip(1), ['继续']);
  });

  for (final format in ApiFormat.values) {
    test('$format 模型直接回答时不把提问交给搜索服务', () async {
      final model = _ScriptedModel([]);
      final search = _Search();
      await generate(
        model,
        settings: configured.copyWith(format: format),
        search: search,
        results: (_) => fail('不应有搜索结果'),
      );
      expect(model.names.single, ['web_search', 'image_search']);
      expect(search.queries, isEmpty);
      final messages = model.requests.single;
      final prompt = messages.first.text;
      expect(prompt, contains('图文混排'));
      expect(prompt, contains('web_search'));
      expect(prompt, contains('[1]'));
      expect(prompt, contains('![图注](image://1)'));
      expect(prompt, isNot(contains('<img')));
      expect(messages.first.text, isNot(contains('开放时间')));
      expect(messages.last.text, isNot(contains('图文混排')));
      expect(messages.last.text, '本轮问题');
      expect(messages[2].text, isNot(contains('qingxu')));
      for (final message in messages) {
        expect(message.text, isNot(contains('fixture')));
        expect(message.text, isNot(contains('image.jpg')));
      }
    });

    test('$format 重发历史附件，保留纯附件问题和所选版本，跳过空消息', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final body = Completer<Map<String, dynamic>>();
      server.listen((request) async {
        body.complete(jsonDecode(await utf8.decoder.bind(request).join()));
        request.response.headers.contentType = ContentType.json;
        final reply = format == ApiFormat.chatCompletions
            ? {
                'choices': [
                  {
                    'message': {'content': '完成'},
                  },
                ],
              }
            : _fixture(format).$3;
        request.response.add(utf8.encode(jsonEncode(reply)));
        await request.response.close();
      });
      final image = Uint8List.fromList([0xff, 0xd8, 0xff, 1]);
      final pdf = utf8.encode('%PDF-1.7');
      final old = ChatAttachment(
        name: 'old.txt',
        mimeType: 'text/plain',
        bytes: utf8.encode('旧文件'),
      );
      final attachments = [
        ChatAttachment(
          name: '新.py',
          mimeType: 'text/plain',
          bytes: utf8.encode('print(1)'),
        ),
        ChatAttachment(name: '图.jpg', mimeType: 'image/jpeg', bytes: image),
        ChatAttachment(name: '文档.pdf', mimeType: 'application/pdf', bytes: pdf),
      ];
      await ChatEngine(const OpenAiChatClient(), const []).generate(
        settings: ApiSettings(
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
          model: 'mock',
          format: format,
          capabilities: const ModelCapabilities(
            vision: true,
            maxOutputTokens: 640,
          ),
        ),
        history: [
          ChatMessage(MessageRole.user, '', attachments: [old]),
          const ChatMessage(MessageRole.assistant, '  '),
          ChatMessage.fromVersions([
            ChatMessage(
              MessageRole.user,
              '未选版本',
              attachments: [
                ChatAttachment(
                  name: 'other.txt',
                  mimeType: 'text/plain',
                  bytes: utf8.encode('未选文件'),
                ),
              ],
            ),
            ChatMessage(MessageRole.user, '所选版本', attachments: [old]),
          ], 1),
          const ChatMessage(MessageRole.assistant, '上轮回复'),
          ChatMessage(MessageRole.user, '', attachments: attachments),
        ],
        attachments: attachments,
        cancellation: ChatCancellation(),
        onText: (_) {},
        onToolActivity: (_) {},
      );
      final request = await body.future;
      expect(switch (format) {
        ApiFormat.chatCompletions ||
        ApiFormat.anthropic => request['max_tokens'],
        ApiFormat.responses => request['max_output_tokens'],
        ApiFormat.gemini => request['generationConfig']['maxOutputTokens'],
      }, 640);
      final dialogue =
          (request['messages'] ?? request['input'] ?? request['contents'])
              as List;
      expect(dialogue, hasLength(format == ApiFormat.chatCompletions ? 5 : 4));
      String prompt(dynamic row) => format == ApiFormat.gemini
          ? row['parts'].first['text']
          : row['content'];
      expect(prompt(dialogue[dialogue.length - 4]), '附件「old.txt」\n旧文件');
      expect(prompt(dialogue[dialogue.length - 3]), '所选版本\n\n附件「old.txt」\n旧文件');
      for (final excluded in ['other.txt', '未选文件', '未选版本']) {
        expect(request.toString(), isNot(contains(excluded)));
      }
      final parts =
          (dialogue.last['content'] ?? dialogue.last['parts']) as List;
      expect(parts, hasLength(3));
      expect(parts.first['text'], '附件「新.py」\nprint(1)');
      final jpgUrl = 'data:image/jpeg;base64,${base64Encode(image)}';
      final pdfUrl = 'data:application/pdf;base64,${base64Encode(pdf)}';
      switch (format) {
        case ApiFormat.chatCompletions:
          expect(parts[1]['image_url']['url'], jpgUrl);
          expect(parts[2]['file']['file_data'], pdfUrl);
        case ApiFormat.responses:
          expect(parts[0]['type'], 'input_text');
          expect(parts[1]['image_url'], jpgUrl);
          expect(parts[2]['file_data'], pdfUrl);
        case ApiFormat.anthropic:
          expect(parts[1]['source']['data'], base64Encode(image));
          expect(parts[2]['type'], 'document');
          expect(parts[2]['source']['data'], base64Encode(pdf));
        case ApiFormat.gemini:
          expect(parts[1]['inlineData']['data'], base64Encode(image));
          expect(parts[2]['inlineData']['data'], base64Encode(pdf));
      }
    });

    test('$format 始终提供已注册工具，按配置请求思考，思考不进入正文', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final bodies = <Map<String, dynamic>>[];
      server.listen((request) async {
        bodies.add(jsonDecode(await utf8.decoder.bind(request).join()));
        final response = request.response;
        response.headers.contentType = ContentType('text', 'event-stream');
        if (format == ApiFormat.chatCompletions) {
          _event(response, {'reasoning_content': '略'});
          _event(response, {'content': '你好'}, finishReason: 'stop');
        } else {
          for (final event in _fixture(format).$2) {
            response.add(utf8.encode('data: ${jsonEncode(event)}\n\n'));
          }
        }
        await response.close();
      });
      for (final (supports, enabled, custom) in [
        (true, false, false),
        (false, true, false),
        (true, true, false),
        (true, true, true),
        (true, false, true),
      ]) {
        final received = StringBuffer();
        await ChatEngine(const OpenAiChatClient(), const [PingTool()]).generate(
          settings: ApiSettings(
            baseUrl: 'http://127.0.0.1:${server.port}/v1',
            model: custom && format == ApiFormat.chatCompletions
                ? 'deepseek-v4-pro'
                : 'mock',
            format: format,
            capabilities: ModelCapabilities(
              reasoning: supports,
              thinkingEnabled: enabled,
              efforts: custom
                  ? const [ThinkingEffort.low, ThinkingEffort.high]
                  : const [],
              effort: custom ? ThinkingEffort.low : null,
            ),
            preferences: const ChatPreferences(temperature: 0.5),
          ),
          history: const [ChatMessage(MessageRole.user, '测试')],
          cancellation: ChatCancellation(),
          onText: received.write,
          onToolActivity: (_) {},
          onCompleted: (_, turn) =>
              expect(turn.messages.single.visibleReasoning, '略'),
        );
        final body = bodies.last;
        expect(received.toString(), '你好');
        final active = enabled && supports;
        expect(body.containsKey('tools'), isTrue);
        final config = (body['generationConfig'] ?? body) as Map;
        expect(config['temperature'], active ? null : 0.5);
        if (custom) {
          switch (format) {
            case ApiFormat.chatCompletions:
              expect(config['thinking'], {
                'type': active ? 'enabled' : 'disabled',
              });
              expect(config['reasoning_effort'], active ? 'low' : null);
            case ApiFormat.responses:
              expect(
                config['reasoning'],
                active ? {'effort': 'low', 'summary': 'auto'} : null,
              );
            case ApiFormat.anthropic:
              expect(config['thinking'], active ? {'type': 'adaptive'} : null);
              expect(
                config['output_config'],
                active ? {'effort': 'low'} : null,
              );
            case ApiFormat.gemini:
              expect(
                config['thinkingConfig'],
                active
                    ? {'thinkingLevel': 'LOW', 'includeThoughts': true}
                    : null,
              );
          }
          continue;
        }
        switch (format) {
          case ApiFormat.chatCompletions:
            expect(config['reasoning_effort'], isNull);
          case ApiFormat.responses:
            expect(config['reasoning'], active ? {'summary': 'auto'} : null);
          case ApiFormat.anthropic:
            expect(
              config['thinking'],
              active ? {'type': 'enabled', 'budget_tokens': 1024} : null,
            );
          case ApiFormat.gemini:
            expect(
              config['thinkingConfig'],
              active ? {'thinkingBudget': 1024, 'includeThoughts': true} : null,
            );
        }
      }
    });
  }

  test('明确拒绝缺失、超限、格式错误或不支持的附件', () async {
    for (final file in [
      const ChatAttachment(name: '缺失', mimeType: 'image/png'),
      ChatAttachment(name: '空文件', mimeType: 'text/plain', bytes: Uint8List(0)),
      ChatAttachment(
        name: '超限',
        mimeType: 'text/plain',
        bytes: Uint8List(256 * 1024 + 1),
      ),
      ChatAttachment(name: '不支持', mimeType: 'video/mp4', bytes: Uint8List(2)),
      ChatAttachment(
        name: '无视觉',
        mimeType: 'application/pdf',
        bytes: utf8.encode('%PDF-1.7'),
      ),
      ChatAttachment(
        name: '无视觉',
        mimeType: 'image/jpeg',
        bytes: Uint8List.fromList([255, 216, 255]),
      ),
      ChatAttachment(
        name: '伪装',
        mimeType: 'image/jpeg',
        bytes: utf8.encode('test'),
      ),
      ChatAttachment(
        name: '非 UTF-8',
        mimeType: 'text/plain',
        bytes: Uint8List.fromList([0xff]),
      ),
    ]) {
      final run = ChatEngine(const OpenAiChatClient(), const []).generate(
        settings: const ApiSettings(
          baseUrl: ApiSettings.demoUrl,
          model: 'mock',
        ),
        history: const [ChatMessage(MessageRole.user, '测试')],
        attachments: [file],
        cancellation: ChatCancellation(),
        onText: (_) => fail('不应发起生成'),
        onToolActivity: (_) {},
      );
      await expectLater(run, throwsA(isA<ChatException>()));
    }
  });

  for (final protocol in [
    ApiFormat.responses,
    ApiFormat.anthropic,
    ApiFormat.gemini,
  ]) {
    test('$protocol 按协议发送历史和鉴权，流式与完整回复一致', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <HttpRequest>[];
      final bodies = <Map<String, dynamic>>[];
      final (endpoint, events, full) = _fixture(protocol);
      server.listen((request) async {
        requests.add(request);
        bodies.add(jsonDecode(await utf8.decoder.bind(request).join()));
        final response = request.response;
        if (requests.length == 1) {
          response.headers.contentType = ContentType('text', 'event-stream');
          for (final event in events) {
            response.add(utf8.encode('data: ${jsonEncode(event)}\n\n'));
          }
        } else {
          response.headers.contentType = ContentType.json;
          response.add(utf8.encode(jsonEncode(full)));
        }
        await response.close();
      });
      for (final path in ['', endpoint]) {
        final received = <String>[];
        final result = await const OpenAiChatClient().complete(
          settings: ApiSettings(
            baseUrl: 'http://127.0.0.1:${server.port}/v1$path',
            model: 'mock',
            apiKey: 'fixture',
            format: protocol,
            preferences: const ChatPreferences(temperature: 1.5),
          ),
          messages: const [
            ModelMessage(MessageRole.system, '指令'),
            ModelMessage(MessageRole.user, '甲'),
            ModelMessage(MessageRole.assistant, '乙'),
            ModelMessage(MessageRole.user, '丙'),
          ],
          tools: const [],
          cancellation: ChatCancellation(),
          onText: received.add,
        );
        expect(result.text, '你好');
        expect(received.join(), result.text);
        if (path.isEmpty) expect(received, ['你', '好']);
        final request = requests.last;
        final body = bodies.last;
        expect(request.uri.path, '/v1$endpoint');
        expect(
          request.uri.query,
          protocol == ApiFormat.gemini ? 'alt=sse' : '',
        );
        expect(
          request.headers.value('authorization'),
          protocol == ApiFormat.responses ? 'Bearer fixture' : null,
        );
        expect(
          request.headers.value('x-api-key'),
          protocol == ApiFormat.anthropic ? 'fixture' : null,
        );
        expect(
          request.headers.value('x-goog-api-key'),
          protocol == ApiFormat.gemini ? 'fixture' : null,
        );
        expect(body, isNot(contains('tools')));
        switch (protocol) {
          case ApiFormat.responses:
            expect(body['store'], false);
            expect(body['instructions'], '指令');
            expect(body['input'][1], {'role': 'assistant', 'content': '乙'});
            expect(body['temperature'], 1.5);
          case ApiFormat.anthropic:
            expect(request.headers.value('anthropic-version'), '2023-06-01');
            expect(body['system'], '指令');
            expect(body['messages'][1], {'role': 'assistant', 'content': '乙'});
            expect(body['max_tokens'], greaterThan(0));
            expect(body['temperature'], 1);
          case ApiFormat.gemini:
            expect(body['systemInstruction']['parts'].first['text'], '指令');
            expect(body['contents'][1], {
              'role': 'model',
              'parts': [
                {'text': '乙'},
              ],
            });
            expect(body['generationConfig']['temperature'], 1.5);
          case ApiFormat.chatCompletions:
            fail('测试仅覆盖新增协议');
        }
      }
    });

    test('$protocol 不把中断流当成成功回复', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final (_, events, _) = _fixture(protocol);
      server.listen((request) async {
        await request.drain<void>();
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        for (final event in events.take(events.length - 1)) {
          request.response.add(utf8.encode('data: ${jsonEncode(event)}\n\n'));
        }
        await request.response.close();
      });
      final received = StringBuffer();
      final result = ChatEngine(const OpenAiChatClient(), const []).generate(
        settings: ApiSettings(
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
          model: 'mock',
          format: protocol,
        ),
        history: const [ChatMessage(MessageRole.user, '测试')],
        cancellation: ChatCancellation(),
        onText: received.write,
        onToolActivity: (_) {},
      );
      await expectLater(result, throwsA(isA<ChatException>()));
      expect(received.toString(), '你好');
    });
  }

  test(
    'assembles streamed tool calls and sends their results to the model',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <Map<String, dynamic>>[];
      server.listen((request) async {
        requests.add(
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>,
        );
        final response = request.response;
        response.headers.contentType = ContentType('text', 'event-stream');
        if (requests.length == 1) {
          _event(response, {
            'tool_calls': [
              {
                'index': 0,
                'id': 'ping_1',
                'type': 'function',
                'function': {'name': 'ping', 'arguments': '{'},
              },
            ],
          });
          _event(response, {
            'tool_calls': [
              {
                'index': 0,
                'function': {'arguments': '}'},
              },
            ],
          });
          _event(response, {}, finishReason: 'tool_calls');
        } else {
          _event(response, {'content': '现在'});
          _event(response, {'content': '可以聊天。'});
          _event(response, {}, finishReason: 'stop');
        }
        response.write('data: [DONE]\n\n');
        await response.close();
      });

      final reply = StringBuffer();
      final activity = <bool>[];
      await ChatEngine(const OpenAiChatClient(), const [PingTool()]).generate(
        settings: ApiSettings(
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
          model: 'mock',
          preferences: const ChatPreferences(
            contextTurns: 1,
            renderHtmlCards: true,
            customPrompt: '  请用中文回复。  ',
            temperature: 0,
          ),
        ),
        history: const [
          ChatMessage(MessageRole.user, '上一轮'),
          ChatMessage(MessageRole.assistant, '上一轮的回复'),
          ChatMessage(MessageRole.user, '测试连接'),
        ],
        cancellation: ChatCancellation(),
        onText: reply.write,
        onToolActivity: activity.add,
      );
      expect(reply.toString(), '现在可以聊天。');
      expect(activity, [true, false]);
      expect(requests, hasLength(2));
      expect(requests.first['tools'].single['function']['name'], 'ping');
      for (final request in requests) {
        expect(request['temperature'], 0);
        final messages = request['messages'] as List;
        expect(messages.first['role'], 'system');
        expect(messages.where((m) => m['role'] == 'system'), hasLength(1));
        expect(
          messages.first['content'],
          contains(
            '【默认排版】\n支持 Markdown 和代码高亮，请注明代码语言。\n'
            '表格最多 3 列、6 行数据，每格不超过 12 个字。长表用列表。',
          ),
        );
        expect(messages.first['content'], contains('可跳过'));
        for (final format in ['html-card', '```html 代码块', '@keyframes']) {
          expect(messages.first['content'], contains(format));
        }
        expect(messages.first['content'], startsWith('请用中文回复。\n\n【默认排版】'));
        expect(messages[1], {'role': 'user', 'content': '测试连接'});
      }
      final messages = requests.last['messages'] as List;
      expect(messages[2]['tool_calls'].single['function']['arguments'], '{}');
      expect(messages[3]['role'], 'tool');
      expect(messages[3]['tool_call_id'], 'ping_1');
      expect(jsonDecode(messages[3]['content']), {'ok': true});
    },
  );

  test('DeepSeek 逐轮回传推理与工具结果，跨账户和模型隔离，仅累计最终用量', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <Map>[];
    server.listen((request) async {
      requests.add(jsonDecode(await utf8.decoder.bind(request).join()) as Map);
      final response = request.response;
      response.headers.contentType = ContentType('text', 'event-stream');
      if (requests.length == 1) {
        _event(response, {'reasoning_content': 'A'});
        _event(response, {
          'reasoning_content': 'B',
          'tool_calls': [
            {
              'id': 'ping_1',
              'type': 'function',
              'function': {'name': 'ping', 'arguments': '{}'},
            },
          ],
        }, finishReason: 'tool_calls');
      } else {
        _event(response, {
          'reasoning_content': 'C',
          'content': '结果',
        }, finishReason: 'stop');
      }
      final usage = {
        'prompt_cache_hit_tokens': requests.length == 1 ? 0 : 80,
        'prompt_cache_miss_tokens': requests.length == 1 ? 100 : 50,
        'completion_tokens': 15,
      };
      for (var i = 0; i < 2; i++) {
        response.write(
          'data: ${jsonEncode({'choices': [], 'usage': usage})}\n\n',
        );
      }
      response.write('data: [DONE]\n\n');
      await response.close();
    });
    final settings = ApiSettings(
      baseUrl: 'http://127.0.0.1:${server.port}/v1',
      model: 'deepseek-reasoner',
      capabilities: const ModelCapabilities(reasoning: true),
    );
    final engine = ChatEngine(const OpenAiChatClient(), const [PingTool()]);
    final history = [const ChatMessage(MessageRole.user, '测试连接')];
    TokenUsage? usage;
    ModelTurn? turn;
    Future<void> run(ApiSettings api) => engine.generate(
      settings: api,
      conversationId: 'same',
      history: history,
      cancellation: ChatCancellation(),
      onText: (_) {},
      onToolActivity: (_) {},
      onCompleted: (counts, raw) {
        usage = counts;
        turn = raw;
      },
    );
    await run(settings);
    expect(usage?.inputTokens, 230);
    expect(usage?.outputTokens, 30);
    expect(usage?.cachedTokens, 80);
    expect(usage?.tokensPerSecond, greaterThan(0));
    expect(requests.first['stream_options'], {'include_usage': true});
    expect(requests.first, isNot(contains('prompt_cache_key')));
    expect(requests[1]['messages'][2]['reasoning_content'], 'AB');
    history.addAll(
      reloadAndContinue([
        history.first,
        ChatMessage(MessageRole.assistant, '结果', modelTurn: turn),
      ]).skip(1),
    );
    await run(settings);
    final replay = requests[2]['messages'] as List;
    expect(replay.take(4), requests[1]['messages']);
    expect(replay[4]['reasoning_content'], 'C');
    expect(replay.last['content'], '继续');
    for (final other in [
      settings.copyWith(apiKey: 'fixture'),
      settings.copyWith(model: 'other'),
    ]) {
      await run(other);
      final plain = requests.last['messages'] as List;
      expect(plain, hasLength(4));
      expect(plain[2], {'role': 'assistant', 'content': '结果'});
    }
  });

  for (final format in [
    ApiFormat.chatCompletions,
    ApiFormat.responses,
    ApiFormat.anthropic,
  ]) {
    test('$format 兼容网关连续对话保留缓存参数和请求前缀，明确拒绝后仅移除缓存参数', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final bodies = <Map>[];
      final claude = format == ApiFormat.anthropic;
      final option = claude ? 'cache_control' : 'prompt_cache_key';
      server.listen((request) async {
        bodies.add(jsonDecode(await utf8.decoder.bind(request).join()) as Map);
        final response = request.response;
        response.headers.contentType = ContentType.json;
        if (bodies.length == 2 && bodies.last.containsKey(option)) {
          response.statusCode = 400;
          response.write(
            jsonEncode({
              'error': {'code': 'unsupported_parameter', 'param': option},
            }),
          );
        } else {
          response.write(
            jsonEncode(switch (format) {
              ApiFormat.responses => {
                'output': [
                  {
                    'type': 'message',
                    'content': [
                      {'type': 'output_text', 'text': 'ok'},
                    ],
                  },
                ],
              },
              ApiFormat.anthropic => {
                'content': [
                  {'type': 'text', 'text': 'ok'},
                ],
                'stop_reason': 'end_turn',
              },
              _ => {
                'choices': [
                  {
                    'message': {'content': 'ok'},
                  },
                ],
              },
            }),
          );
        }
        await response.close();
      });
      final engine = ChatEngine(const OpenAiChatClient(), const []);
      final history = [const ChatMessage(MessageRole.user, '第一问')];
      for (var i = 0; i < 2; i++) {
        final output = StringBuffer();
        await engine.generate(
          settings: ApiSettings(
            baseUrl: 'http://127.0.0.1:${server.port}/v1',
            model: 'mock',
            format: format,
          ),
          conversationId: 'gateway-chat',
          history: history,
          cancellation: ChatCancellation(),
          onText: output.write,
          onToolActivity: (_) {},
        );
        expect(output.toString(), 'ok');
        history.addAll(const [
          ChatMessage(MessageRole.assistant, 'ok'),
          ChatMessage(MessageRole.user, '继续'),
        ]);
      }
      expect(bodies, hasLength(3));
      expect(
        bodies.first[option],
        claude ? {'type': 'ephemeral'} : matches(RegExp(r'^[a-f0-9]{64}$')),
      );
      expect(bodies[1].remove(option), bodies.first[option]);
      expect(bodies.last, bodies[1]);
      final field = format == ApiFormat.responses ? 'input' : 'messages';
      final prefix = bodies.first[field] as List;
      expect((bodies.last[field] as List).take(prefix.length), prefix);
    });
  }

  test('网关明确拒绝 stream_options 时仅降级一次，保留 Chat Completions 缓存读数', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final bodies = <Map>[];
    server.listen((request) async {
      bodies.add(jsonDecode(await utf8.decoder.bind(request).join()) as Map);
      final response = request.response;
      response.headers.contentType = ContentType.json;
      if (bodies.length == 1) {
        response.statusCode = 400;
        response.write(
          jsonEncode({
            'error': {
              'code': 'unsupported_parameter',
              'param': 'stream_options',
            },
          }),
        );
      } else {
        response.write(
          jsonEncode({
            'choices': [
              {
                'message': {'content': '完成'},
              },
            ],
            'usage': {
              'prompt_tokens': 3000,
              'completion_tokens': 30,
              'prompt_cache_hit_tokens': 0,
              'prompt_tokens_details': {'cached_tokens': 2048},
              'completion_tokens_details': {'reasoning_tokens': 10},
            },
          }),
        );
      }
      await response.close();
    });
    final reply = await const OpenAiChatClient().complete(
      settings: ApiSettings(
        baseUrl: 'http://127.0.0.1:${server.port}',
        model: 'demo',
      ),
      messages: const [ModelMessage(MessageRole.user, '测试')],
      tools: const [],
      cancellation: ChatCancellation(),
      onText: (_) {},
    );
    expect(bodies, hasLength(2));
    expect(bodies.first.remove('stream_options'), {'include_usage': true});
    expect(bodies.last, bodies.first);
    expect(reply.usage?.inputTokens, 3000);
    expect(reply.usage?.outputTokens, 30);
    expect(reply.usage?.cachedTokens, 2048);
  });

  for (final mode in ['自动命名', '手动改名', '请求失败', '关闭命名']) {
    test('标题小模型独立执行且只处理首条问题：$mode', () async {
      final store = _ReceiptStore();
      final model = _RecordingModel()..title = Completer<ModelReply>();
      final chat = ChatController(store, ChatEngine(model, const []));
      addTearDown(chat.dispose);
      await chat.load();
      await chat.saveSettings(
        chat.settings.copyWith(
          profiles: const [
            ApiProfile(
              name: '小模型',
              model: 'title-8b',
              baseUrl: 'https://small.invalid/v1',
              apiKey: '',
              titleModel: true,
            ),
          ],
        ),
      );
      const question = '请帮我规划杭州三日游。想去西湖。';
      expect(chat.send(question), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(chat.busy, isFalse);
      expect(chat.selected!.title, question);
      expect(model.requests.last.map((m) => m.role), [
        MessageRole.system,
        MessageRole.user,
      ]);
      expect(model.requests.last.last.text, question);
      if (mode == '手动改名') await chat.rename(chat.selected!.id, '假期');
      if (mode == '关闭命名') {
        await chat.saveSettings(chat.settings.copyWith(profiles: const []));
      }
      if (mode == '请求失败') {
        model.title!.completeError(const ChatException('不可用'));
      } else {
        model.title!.complete(const ModelReply('杭州之行', []));
      }
      await Future<void>.delayed(Duration.zero);
      expect(store.history.single.title, switch (mode) {
        '自动命名' => '杭州之行',
        '手动改名' => '假期',
        _ => question,
      });
      expect(chat.responseError, isNull);
      expect(chat.send('增加一天'), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(model.requests.length, 3);
    });
  }

  test('意外断流后续写保留原问题和已收到的正文，连续续写不丢失前文', () async {
    final model = _RecordingModel()..interruptFirst = true;
    final chat = ChatController(_ReceiptStore(), ChatEngine(model, const []));
    addTearDown(chat.dispose);
    await chat.load();
    expect(chat.send('写一个故事'), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(chat.selected!.messages.last.interrupted, isTrue);
    for (final prompt in ['请接着写 ！', '继续']) {
      expect(chat.send(prompt), isTrue);
      await Future<void>.delayed(Duration.zero);
      final sent = model.requests.last;
      expect(sent[1].text, startsWith('写一个故事'));
      expect(sent[2].role, MessageRole.assistant);
      expect(sent[2].text, '小猫走到');
      expect(sent.last.text, startsWith(prompt));
    }
  });

  test('上下文按用户发言计轮，默认保留全部，未续写时排除中断的回复', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <List<String>>[];
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join());
      final messages = body['messages'] as List;
      requests.add([for (final m in messages.skip(1)) m['content'] as String]);
      request.response.headers.contentType = ContentType(
        'text',
        'event-stream',
      );
      _event(request.response, {'content': '完成'}, finishReason: 'stop');
      await request.response.close();
    });
    for (final preferences in const [
      ChatPreferences(),
      ChatPreferences(contextTurns: 3),
      ChatPreferences(contextTurns: 2),
    ]) {
      await ChatEngine(const OpenAiChatClient(), const []).generate(
        settings: ApiSettings(
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
          model: 'mock',
          preferences: preferences,
        ),
        history: const [
          ChatMessage(MessageRole.user, '甲'),
          ChatMessage(MessageRole.assistant, '甲的回答'),
          ChatMessage(MessageRole.user, '乙'),
          ChatMessage(MessageRole.assistant, '乙的回答'),
          ChatMessage(MessageRole.user, '丙'),
          ChatMessage(MessageRole.assistant, '未完成', interrupted: true),
          ChatMessage(MessageRole.user, '丁'),
        ],
        cancellation: ChatCancellation(),
        onText: (_) {},
        onToolActivity: (_) {},
      );
    }
    expect(requests, [
      ['甲', '甲的回答', '乙', '乙的回答', '丙', '丁'],
      ['乙', '乙的回答', '丙', '丁'],
      ['丙', '丁'],
    ]);
  });

  test(
    'stopping a request aborts an open stream and preserves received text',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final received = Completer<void>();
      final payload = Completer<Map<String, dynamic>>();
      server.listen((request) async {
        payload.complete(jsonDecode(await utf8.decoder.bind(request).join()));
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.bufferOutput = false;
        _event(request.response, {'content': '第一段'});
        await request.response.flush();
      });

      final cancellation = ChatCancellation();
      final reply = StringBuffer();
      final run = ChatEngine(const OpenAiChatClient(), const []).generate(
        settings: ApiSettings(
          baseUrl: 'http://127.0.0.1:${server.port}/v1/chat/completions',
          model: 'mock',
        ),
        history: const [
          ChatMessage(MessageRole.system, '历史内容'),
          ChatMessage(MessageRole.assistant, '中断的内容', interrupted: true),
          ChatMessage(MessageRole.user, '继续'),
        ],
        cancellation: cancellation,
        onText: (text) {
          reply.write(text);
          if (!received.isCompleted) received.complete();
        },
        onToolActivity: (_) {},
      );
      final check = expectLater(run, throwsA(isA<RequestStopped>()));
      await received.future.timeout(const Duration(seconds: 5));
      cancellation.stop();
      await check.timeout(const Duration(seconds: 5));
      expect(reply.toString(), '第一段');
      final request = await payload.future;
      expect(request.containsKey('tools'), isFalse);
      expect(request.containsKey('temperature'), isFalse);
      final messages = request['messages'] as List;
      expect(messages.map((m) => m['role']), ['system', 'assistant', 'user']);
      expect(messages[1]['content'], '中断的内容');
      expect(messages.last['content'], '继续');
      final prompt = messages.first['content'] as String;
      expect(prompt, contains('```qingxu'));
      expect(prompt, isNot(contains('html-card')));
      expect(prompt, contains('```html 代码块'));
    },
  );
}

class _ParallelSearch implements WebSearchClient {
  final ready = Completer<void>();
  final images = <String, bool>{};
  final _waiting = <String, Completer<SearchResults>>{};

  @override
  Future<SearchResults> search({
    required String apiKey,
    required String query,
    required ChatCancellation cancellation,
    bool includeImages = true,
  }) {
    images[query] = includeImages;
    final completion = _waiting[query] = Completer<SearchResults>();
    if (images.length == 3) ready.complete();
    return completion.future;
  }

  void finish(String key) => _waiting[key]!.complete(
    SearchResults(
      sources: [
        SearchSource(title: key, url: 'https://example.org/$key'),
        const SearchSource(title: '共用', url: 'https://example.org/shared'),
      ],
      images: [
        SearchImage(url: 'https://example.org/$key.jpg', description: key),
      ],
    ),
  );
}

class _ReceiptStore implements ChatStore {
  List<Conversation> history = const [];
  Completer<void>? pause;
  bool overlap = false;
  bool writing = false;

  @override
  Future<ApiSettings> readSettings() async =>
      const ApiSettings(baseUrl: ApiSettings.demoUrl, model: 'mock');
  @override
  Future<void> writeSettings(ApiSettings settings) async {}
  @override
  Future<List<Conversation>> readConversations() async => history;
  @override
  Future<void> writeConversations(List<Conversation> conversations) async {
    if (writing) overlap = true;
    writing = true;
    if (pause != null) await pause!.future;
    history = conversations;
    writing = false;
  }
}

class _ScriptedModel implements ModelClient {
  _ScriptedModel(this.calls);
  final List<ToolCall> calls;
  final requests = <List<ModelMessage>>[];
  final names = <List<String>>[];
  final outputs = <int?>[];

  @override
  Future<ModelReply> complete({
    required ApiSettings settings,
    required List<ModelMessage> messages,
    required List<ToolDefinition> tools,
    required ChatCancellation cancellation,
    required void Function(String delta) onText,
  }) async {
    expect(settings.tavilyApiKey, isEmpty);
    expect(settings.profiles, isEmpty);
    requests.add(messages);
    names.add(tools.map((tool) => tool.name).toList());
    outputs.add(settings.capabilities.maxOutputTokens);
    if (requests.length == 1 && calls.isNotEmpty) return ModelReply('', calls);
    onText('完成');
    return const ModelReply('完成', []);
  }
}

class _Search implements WebSearchClient {
  final queries = <String>[];
  final imageRequests = <bool>[];
  SearchResults results = const SearchResults();
  ChatException? error;

  @override
  Future<SearchResults> search({
    required String apiKey,
    required String query,
    required ChatCancellation cancellation,
    bool includeImages = true,
  }) async {
    expect(apiKey, 'fixture');
    imageRequests.add(includeImages);
    queries.add(query);
    if (error != null) throw error!;
    return results;
  }
}

class _RecordingModel implements ModelClient {
  Completer<ModelReply>? title;
  final requests = <List<ModelMessage>>[];
  bool interruptFirst = false;

  @override
  Future<ModelReply> complete({
    required ApiSettings settings,
    required List<ModelMessage> messages,
    required List<ToolDefinition> tools,
    required ChatCancellation cancellation,
    required void Function(String) onText,
  }) async {
    expect(settings.tavilyApiKey, isEmpty);
    expect(tools, isEmpty);
    requests.add(messages);
    if (settings.model == 'title-8b') return title!.future;
    if (interruptFirst && requests.length == 1) {
      onText('小猫走到');
      throw const ChatException('连接中断');
    }
    onText('完成');
    return const ModelReply('完成', []);
  }
}

void _event(
  HttpResponse response,
  Map<String, Object?> delta, {
  String? finishReason,
}) {
  final payload = jsonEncode({
    'choices': [
      {'index': 0, 'delta': delta, 'finish_reason': finishReason},
    ],
  });
  response.add(utf8.encode('data: $payload\r\n\r\n'));
}

(String, List<Object>, Object) _fixture(ApiFormat protocol) {
  const response = {
    'status': 'completed',
    'output': [
      {
        'type': 'message',
        'content': [
          {'type': 'output_text', 'text': '你好'},
        ],
      },
    ],
  };
  Map<String, Object> gemini(List<Object> parts, {bool stop = false}) => {
    'candidates': [
      {
        'content': {'parts': parts},
        if (stop) 'finishReason': 'STOP',
      },
    ],
  };
  return switch (protocol) {
    ApiFormat.responses => (
      '/responses',
      [
        {'type': 'response.reasoning_summary_text.delta', 'delta': '略'},
        for (final text in ['你', '好'])
          {'type': 'response.output_text.delta', 'delta': text},
        {'type': 'response.completed', 'response': response},
      ],
      response,
    ),
    ApiFormat.anthropic => (
      '/messages',
      [
        {
          'type': 'content_block_delta',
          'delta': {'type': 'thinking_delta', 'thinking': '略'},
        },
        for (final text in ['你', '好'])
          {
            'type': 'content_block_delta',
            'delta': {'type': 'text_delta', 'text': text},
          },
        {
          'type': 'message_delta',
          'delta': {'stop_reason': 'end_turn'},
        },
        {'type': 'message_stop'},
      ],
      {
        'content': [
          {'type': 'thinking', 'thinking': '略'},
          {'type': 'text', 'text': '你好'},
        ],
        'stop_reason': 'end_turn',
      },
    ),
    ApiFormat.gemini => (
      '/models/mock:streamGenerateContent',
      [
        gemini([
          {'text': '略', 'thought': true},
          {'text': '你'},
        ]),
        gemini([
          {'text': '好'},
        ]),
        gemini([], stop: true),
      ],
      gemini([
        {'text': '你好'},
      ], stop: true),
    ),
    _ => throw ArgumentError(),
  };
}

class _Painter extends DrawingService {
  const _Painter(this.slow);
  final bool slow;
  @override
  Future<Drawing> generate(
    ApiProfile profile,
    String prompt,
    ChatCancellation cancellation, {
    String aspectRatio = '1:1',
    String quality = 'auto',
  }) async {
    if (slow) await Future<void>.delayed(Duration.zero);
    return Drawing(
      id: '1234567890abcdef1234567890abcdef',
      prompt: prompt,
      model: profile.model,
      createdAt: DateTime.utc(2026),
      aspectRatio: aspectRatio,
      quality: quality,
    );
  }
}

class _DrawingStore extends _ReceiptStore {
  _DrawingStore(this.settings);
  final ApiSettings settings;
  @override
  Future<ApiSettings> readSettings() async => settings;
}
