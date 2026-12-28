import 'dart:async';
import 'dart:convert';

import 'package:qingxu/features/chat/presentation/search_results.dart';
import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/app/qingxu_app.dart';
import 'package:qingxu/features/chat/application/chat_controller.dart';
import 'package:qingxu/features/chat/application/chat_engine.dart';
import 'package:qingxu/features/chat/data/openai_chat_client.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';
import 'package:qingxu/features/chat/domain/web_search.dart';
import 'package:qingxu/features/chat/presentation/conversation_sidebar.dart';
import 'package:qingxu/features/chat/presentation/reading_components.dart';
import 'package:qingxu/features/chat/presentation/reading_flow.dart';
import 'package:qingxu/features/chat/presentation/reply_body.dart';
import 'package:qingxu/features/chat/presentation/reading_table.dart';
import 'package:qingxu/features/chat/presentation/reply_code.dart';
import 'package:qingxu/features/chat/presentation/streaming_markdown.dart';
import 'package:qingxu/features/chat/presentation/streaming_text.dart';
import 'package:qingxu/features/decision/domain/decision.dart';
import 'package:qingxu/features/decision/presentation/decision_page.dart';
import 'package:qingxu/features/drawing/drawing.dart';
import 'package:qingxu/features/drawing/presentation/drawing_history_page.dart';
import 'package:qingxu/features/sync/sync_config.dart';
import 'package:qingxu/features/sync/sync_controller.dart';
import 'package:qingxu/previews/chat_preview.dart';

void main() {
  Future<(ChatController, _MemoryStore)> mount(
    WidgetTester tester, {
    double width = 390,
    List<Conversation> history = const [],
    ChatPreferences preferences = const ChatPreferences(),
    ModelClient model = const OpenAiChatClient(),
    DrawingService? drawing,
    SyncController? sync,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 844);
    addTearDown(tester.view.reset);
    final store = _MemoryStore()
      ..history = history
      ..settings = ApiSettings(
        baseUrl: ApiSettings.demoUrl,
        model: 'mock',
        preferences: preferences,
      );
    final chat = ChatController(
      store,
      ChatEngine(model, const [], drawing: drawing),
      sync: sync,
    );
    addTearDown(chat.dispose);
    await chat.load();
    await tester.pumpWidget(QingxuApp(chat: chat));
    return (chat, store);
  }

  testWidgets('宽屏启动首帧用侧栏背景色覆盖整个预留区域', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(960, 720);
    addTearDown(tester.view.reset);
    final chat = ChatController(
      _MemoryStore(),
      ChatEngine(const OpenAiChatClient(), const []),
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(QingxuApp(chat: chat));
    expect(chat.loading, isTrue);
    final color = Theme.of(tester.element(find.byType(Scaffold).first))
        .colorScheme
        .surfaceContainerLow;
    final background = find.byWidgetPredicate(
      (widget) => widget is ColoredBox && widget.color == color,
    );
    final bounds = tester.getRect(background);
    expect(bounds, const Rect.fromLTWH(0, 0, 288, 720));
    await chat.load();
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(ConversationSidebar)), bounds);
  });

  testWidgets('连续点击发送不会意外停止，保护期后可正常停止', (tester) async {
    final (chat, _) = await mount(tester);
    await tester.enterText(find.byType(TextField), '你好');
    await tester.pumpAndSettle();
    final point = tester.getCenter(find.byTooltip('发送'));
    await tester.tapAt(point);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 250));
    expect(chat.generatingHere, isTrue);
    expect(chat.stopping, isFalse);
    await tester.tap(find.byTooltip('停止生成'));
    await tester.pumpAndSettle();
    expect(chat.selected!.messages.last.interrupted, isTrue);
  });

  testWidgets('小屏六行输入在键盘上方滚动，保留发送按钮', (tester) async {
    await mount(tester, width: 320);
    tester.view.physicalSize = const Size(320, 540);
    await tester.enterText(find.byType(TextField), '1\n2\n3\n4\n5\n6');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getBottomRight(find.byTooltip('发送')).dy,
      lessThanOrEqualTo(240),
    );
    expect(find.byTooltip('发送').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('工具菜单'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('深度思考'));
    await tester.pumpAndSettle();
    expect(find.text('深度思考').hitTestable(), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '一\n二\n三');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '一\n二\n三',
    );
  });

  testWidgets('收起侧栏释放搜索焦点，Tab 不会进入隐藏的搜索框', (tester) async {
    await mount(tester, width: 960);
    await tester.tap(find.byTooltip('搜索对话'));
    await tester.pumpAndSettle();
    final box = find.descendant(
      of: find.byType(ConversationSidebar),
      matching: find.byType(EditableText),
    );
    final node = tester.widget<EditableText>(box).focusNode;
    expect(node.hasFocus, isTrue);
    await tester.tap(find.byTooltip('收起侧边栏'));
    await tester.pumpAndSettle();
    expect(node.hasFocus, isFalse);
    expect(node.canRequestFocus, isFalse);
    await tester.tap(find.byTooltip('展开侧边栏'));
    await tester.pumpAndSettle();
    expect(node.canRequestFocus, isTrue);
  });

  testWidgets('搜索设置中正在淡出的开关不可点击', (tester) async {
    final (chat, _) = await mount(tester, width: 960);
    await chat.saveSearchSettings(apiKey: 'fixture', enabled: true);
    await tester.pumpAndSettle();
    await tester.longPress(find.byIcon(Icons.language_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除密钥'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.text('启用联网搜索'), findsOneWidget);
    expect(find.text('启用联网搜索').hitTestable(), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('长短消息混排时回到顶部保留实测滚动范围', (tester) async {
    final (chat, _) = await mount(
      tester,
      width: 960,
      history: [
        Conversation(
          id: 'mixed',
          messages: [
            for (var i = 0; i < 12; i++) ...[
              const ChatMessage(MessageRole.user, '短消息'),
              ChatMessage(MessageRole.assistant, '长回复' * (i.isEven ? 120 : 40)),
            ],
          ],
        ),
      ],
    );
    chat.select('mixed');
    await tester.pumpAndSettle();
    final scroll = tester
        .widget<ListView>(find.byType(ListView))
        .controller!
        .position;
    for (var i = 0; i < 100 && scroll.extentAfter > 0; i++) {
      scroll.jumpTo((scroll.pixels + 350).clamp(0, scroll.maxScrollExtent));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(scroll.extentAfter, 0);
    final measured = scroll.maxScrollExtent;
    expect(measured, greaterThan(700));
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(scroll.maxScrollExtent, closeTo(measured, 1));
    expect(scroll.pixels, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final width in [390.0, 960.0]) {
    testWidgets('宽度 $width 首帧可输入，加载完成后保留焦点和组词', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 844);
      addTearDown(tester.view.reset);
      final store = _MemoryStore()
        ..settings = const ApiSettings(
          baseUrl: ApiSettings.demoUrl,
          model: 'mock',
        );
      final chat = ChatController(
        store,
        ChatEngine(const OpenAiChatClient(), const []),
      );
      addTearDown(chat.dispose);
      await tester.pumpWidget(QingxuApp(chat: chat));
      final field = find.byType(TextField);
      expect(field.hitTestable(), findsOneWidget);
      await tester.showKeyboard(field);
      const draft = TextEditingValue(
        text: '早上hao',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 2, end: 5),
      );
      tester.testTextInput.updateEditingValue(draft);
      await tester.pump();
      final send = find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded);
      expect(tester.widget<IconButton>(send).onPressed, isNull);
      await tester.pumpAndSettle();
      final rect = tester.getRect(field);
      await chat.load();
      await tester.pumpAndSettle();
      expect(tester.getRect(field), rect);
      final input = tester.widget<TextField>(field);
      expect(input.focusNode!.hasFocus, isTrue);
      expect(input.controller!.value, draft);
      expect(tester.widget<IconButton>(send).onPressed, isNotNull);
    });
  }

  test('按本地时间切换问候语', () {
    expect([0, 5, 11, 14, 18, 23].map(greetingForHour), [
      '夜深了',
      '早上好',
      '中午好',
      '下午好',
      '晚上好',
      '晚上好',
    ]);
  });
  testWidgets('首页和侧边栏显示相同的问候语与启动图标', (tester) async {
    await mount(tester, width: 960);
    expect(find.text(greetingForHour(DateTime.now().hour)), findsNWidgets(2));
    expect(find.text('我的对话'), findsOneWidget);
    expect(find.textContaining('轻叙'), findsNothing);
    expect(
      find.image(
        const AssetImage(
          'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png',
        ),
      ),
      findsNWidgets(2),
    );
  });

  testWidgets('新对话显示问候语且没有模板按钮', (tester) async {
    await mount(tester);
    expect(find.text('新对话'), findsOneWidget);
    expect(find.text('输入消息'), findsOneWidget);
    expect(find.text(greetingForHour(DateTime.now().hour)), findsOneWidget);
    expect(find.text('帮我梳理思路'), findsNothing);
    expect(find.text('帮我润色文字'), findsNothing);
  });

  for (final width in [390.0, 960.0]) {
    testWidgets('画图模型入口在窄屏与宽屏均可用 $width', (tester) async {
      await mount(tester, width: width);
      if (width < 800) {
        await tester.tap(find.byTooltip('打开侧边栏'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.widgetWithText(ListTile, '画图模型'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('画图历史'), findsOneWidget);
      await tester.tap(find.text('前往模型设置'));
      await tester.pumpAndSettle();
      expect(find.text('添加供应商'), findsOneWidget);
      expect(find.text('添加画图模型'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('画图历史'), findsNothing);
      expect(
        find.byType(ConversationSidebar),
        width < 800 ? findsNothing : findsOneWidget,
      );
    });

    testWidgets('决策入口和新建对话图标在窄屏与宽屏均可用 $width', (tester) async {
      await mount(tester, width: width);
      if (width < 800) {
        await tester.tap(find.byTooltip('打开侧边栏'));
        await tester.pumpAndSettle();
      }
      final create = find.byTooltip('新建对话');
      final heading = find.text('本地对话');
      expect(
        tester.getCenter(create).dy,
        closeTo(tester.getCenter(heading).dy, 1),
      );
      final decision = find.widgetWithText(ListTile, '决策模型');
      expect(tester.widget<ListTile>(decision).trailing, isA<Icon>());
      await tester.tap(decision);
      await tester.pumpAndSettle();
      expect(find.byTooltip('决策历史'), findsOneWidget);
      expect(find.text('添加决策模型'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('决策历史'), findsNothing);
      expect(create, width < 800 ? findsNothing : findsOneWidget);
    });
  }

  testWidgets('画图模型可切换供应商、调整参数、查看和复用历史并删除图片', (tester) async {
    final service = _TestDrawingService();
    final (chat, _) = await mount(tester, width: 320, drawing: service);
    await chat.saveSettings(
      chat.settings.copyWith(
        profiles: const [
          ApiProfile(
            name: '路由',
            model: 'router/image',
            apiKey: 'fixture',
            baseUrl: 'https://openrouter.ai/api/v1',
            kind: ModelKind.drawing,
          ),
          ApiProfile(
            name: '兼容',
            model: 'custom-image',
            apiKey: '',
            baseUrl: 'https://images.invalid/v1',
            kind: ModelKind.drawing,
          ),
        ],
      ),
    );
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('打开侧边栏'));
    await tap(find.widgetWithText(ListTile, '画图模型'));
    expect(find.text('画质'), findsNothing);
    await tap(find.text('router/image'));
    await tap(find.text('custom-image'));
    await tap(find.text('横向 3:2'));
    await tap(find.text('高'));
    await tester.enterText(find.byType(TextField), ' 夕阳下的灯塔 ');
    await tester.pumpAndSettle();
    await tap(find.text('生成图片'));
    final drawing = service.records.single;
    expect(drawing.prompt, '夕阳下的灯塔');
    expect(drawing.model, 'custom-image');
    expect(drawing.aspectRatio, '3:2');
    expect(drawing.quality, 'high');
    await tester.enterText(find.byType(TextField), '海面');
    await tap(find.byTooltip('画图历史'));
    await tap(find.byType(DrawingPreview));
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byTooltip('保存图片'), findsOneWidget);
    expect(find.text('夕阳下的灯塔'), findsWidgets);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(find.text('复用提示词'));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      drawing.prompt,
    );
    service.pause = true;
    final prompt = find.byType(TextField);
    await tester.showKeyboard(prompt);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '灯ta',
        composing: TextRange(start: 1, end: 3),
        selection: TextSelection.collapsed(offset: 3),
      ),
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text('停止生成'), findsNothing);
    await tester.enterText(prompt, '灯塔');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    await tap(find.text('停止生成'));
    expect(service.records, hasLength(1));
    expect(find.byType(DrawingPreview), findsOneWidget);
    await tap(find.byTooltip('画图历史'));
    await tap(find.byTooltip('删除图片'));
    expect(service.records, hasLength(1));
    await tap(find.text('删除'));
    expect(find.text('暂无画图记录'), findsOneWidget);
    expect(service.records, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(DrawingPreview), findsNothing);
  });

  testWidgets('决策模型选择列表显示各模型的图片输入能力', (tester) async {
    final (chat, _) = await mount(tester, width: 320);
    const profiles = [
      ApiProfile(
        name: 'OpenRouter',
        baseUrl: 'https://openrouter.ai/api/v1',
        model: 'example/image',
        apiKey: 'fixture',
        kind: ModelKind.decision,
        capabilities: ModelCapabilities(decisionImageInput: true),
      ),
      ApiProfile(
        name: 'OpenRouter',
        baseUrl: 'https://openrouter.ai/api/v1',
        model: 'example/text',
        apiKey: 'fixture',
        kind: ModelKind.decision,
        capabilities: ModelCapabilities(decisionImageInput: false),
      ),
      ApiProfile(
        name: 'OpenRouter',
        baseUrl: 'https://openrouter.ai/api/v1',
        model: 'example/manual',
        apiKey: 'fixture',
        kind: ModelKind.decision,
      ),
    ];
    await chat.saveSettings(chat.settings.copyWith(profiles: profiles));
    Navigator.of(
      tester.element(find.byTooltip('新对话')),
    ).push<void>(MaterialPageRoute(builder: (_) => DecisionPage(chat: chat)));
    await tester.pumpAndSettle();

    expect(find.byTooltip('模型详情'), findsNothing);
    await tester.tap(find.text(profiles.first.model));
    await tester.pumpAndSettle();
    for (final (id, status) in [
      ('example/image', '支持图片输入'),
      ('example/text', '不支持图片输入'),
      ('example/manual', '图片输入能力未知'),
    ]) {
      final tile = find.widgetWithText(ListTile, id);
      expect(
        find.descendant(of: tile, matching: find.text('OpenRouter · $status')),
        findsOneWidget,
      );
    }
    await tester.tap(find.widgetWithText(ListTile, 'example/text'));
    await tester.pumpAndSettle();
    expect(find.text('此模型不支持图片输入。'), findsOneWidget);
    expect(find.byTooltip('模型详情'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('决策模式说明可在窄屏阅读且保留当前模式和草稿', (tester) async {
    await mount(tester, width: 320);
    await tester.tap(find.byTooltip('打开侧边栏'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '决策模型'));
    await tester.pumpAndSettle();
    final question = find.widgetWithText(TextFormField, '问题');
    await tester.enterText(question, '给这份提案打分');
    await tester.tap(find.text('评分'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('决策模式说明'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('是否')),
      findsOneWidget,
    );
    expect(find.textContaining('从互斥的选项中选出'), findsOneWidget);
    expect(find.textContaining('分别判断每个选项是否适用'), findsOneWidget);
    expect(find.textContaining('按各等级的概率加权'), findsOneWidget);
    expect(find.text('OpenRouter 决策指南'), findsOneWidget);
    expect(find.text('OpenRouter 多标签示例'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('给这份提案打分'), findsOneWidget);
    expect(find.text('评分等级（从低到高）'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('评分等级显示分值，跳过空白并随排序和删除更新', (tester) async {
    final (chat, _) = await mount(tester, width: 320);
    Navigator.of(
      tester.element(find.byTooltip('新对话')),
    ).push<void>(MaterialPageRoute(builder: (_) => DecisionPage(chat: chat)));
    await tester.pumpAndSettle();

    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Finder name(int index) =>
        find.widgetWithText(TextFormField, '等级 $index 名称');
    void expectPoints(int index, String points) {
      final card = find.ancestor(of: name(index), matching: find.byType(Card));
      expect(
        find.descendant(of: card, matching: find.text(points)),
        findsOneWidget,
      );
    }

    await tap(find.text('评分'));
    expectPoints(1, '0 分');
    expectPoints(2, '1 分');
    await tap(find.text('添加等级'));
    expectPoints(3, '2 分');

    await tester.enterText(name(1), '低');
    await tester.enterText(name(2), '  ');
    await tester.enterText(name(3), '高');
    await tester.pumpAndSettle();
    expectPoints(1, '0 分');
    expectPoints(2, '未计分');
    expectPoints(3, '1 分');

    await tester.enterText(name(2), '中');
    await tester.pumpAndSettle();
    expectPoints(2, '1 分');
    expectPoints(3, '2 分');
    await tap(find.byTooltip('上移等级 3'));
    final high = find.widgetWithText(TextFormField, '高');
    final highCard = find.ancestor(of: high, matching: find.byType(Card));
    expect(
      find.descendant(of: highCard, matching: find.text('1 分')),
      findsOneWidget,
    );
    await tap(find.text('添加等级'));
    expectPoints(4, '3 分');
    await tap(find.byTooltip('移除等级 2'));
    expect(find.text('高'), findsNothing);
    expectPoints(2, '1 分');
    expectPoints(3, '2 分');
    expect(tester.takeException(), isNull);
  });

  testWidgets('决策结果自动进历史，可恢复表单后编辑和再次发送', (tester) async {
    final (chat, _) = await mount(tester);
    const profile = ApiProfile(
      name: 'OpenRouter',
      baseUrl: 'https://openrouter.ai/api/v1',
      model: defaultDecisionModel,
      apiKey: 'fixture',
      kind: ModelKind.decision,
    );
    await chat.saveSettings(chat.settings.copyWith(profiles: [profile]));
    final store = _TestDecisionStore();
    final client = _TestDecisionClient();
    Navigator.of(tester.element(find.byTooltip('新对话'))).push<void>(
      MaterialPageRoute(
        builder: (_) => DecisionPage(chat: chat, store: store, client: client),
      ),
    );
    await tester.pumpAndSettle();

    Finder field(String label) => find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == label,
    );
    Future<void> send() async {
      final button = find.widgetWithText(FilledButton, '发送');
      await tester.scrollUntilVisible(
        button,
        120,
        scrollable: find
            .descendant(
              of: find.byType(DecisionPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await tester.enterText(field('问题'), '今天出门吗？');
    await tester.enterText(field('情景'), '外面下雨');
    await send();
    expect(client.profile, profile);
    expect(store.records.single.draft.situation, '外面下雨');
    await tester.tap(find.byTooltip('决策历史'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('今天出门吗？'));
    await tester.pumpAndSettle();
    expect(find.text('75.0%'), findsOneWidget);
    await tester.tap(find.text('恢复到编辑页'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field('问题')).controller!.text, '今天出门吗？');
    await tester.enterText(field('问题'), '下午出门吗？');
    await send();
    expect(store.records.map((record) => record.draft.question), [
      '下午出门吗？',
      '今天出门吗？',
    ]);
  });

  Future<void> mouseButton(WidgetTester tester, int button) async {
    final gesture = await tester.startGesture(
      const Offset(180, 400),
      kind: PointerDeviceKind.mouse,
      buttons: button,
    );
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets('有附件时右滑打开抽屉，左滑进入对话文件，可按来源筛选并查看旧版本图片', (tester) async {
    final (chat, _) = await mount(
      tester,
      history: [
        Conversation(
          id: 'files',
          messages: [
            const ChatMessage(
              MessageRole.user,
              '请配图',
              attachments: [
                ChatAttachment(name: '说明.txt', mimeType: 'text/plain'),
              ],
            ),
            ChatMessage.fromVersions(const [
              ChatMessage(
                MessageRole.assistant,
                '旧版',
                search: SearchResults(
                  images: [
                    SearchImage(
                      url: 'https://example.org/a.png',
                      description: '图例',
                    ),
                  ],
                ),
              ),
              ChatMessage(MessageRole.assistant, '新版'),
            ], 1),
          ],
        ),
      ],
    );
    chat.select('files');
    await tester.pumpAndSettle();
    await tester.dragFrom(const Offset(120, 360), const Offset(180, 0));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.dragFrom(const Offset(300, 360), const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(find.text('对话文件'), findsOneWidget);
    expect(find.text('说明.txt'), findsOneWidget);
    expect(find.text('图例'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, '搜索图片'));
    await tester.pumpAndSettle();
    expect(find.text('说明.txt'), findsNothing);
    expect(find.text('图例'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(chat.selectedId, 'files');
    expect(find.byTooltip('对话文件'), findsOneWidget);
  });

  testWidgets('聊天区右滑打开抽屉，系统返回和鼠标侧键只切换覆盖层', (tester) async {
    await mount(tester);
    await tester.dragFrom(const Offset(120, 360), const Offset(180, 0));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsNothing);
    await tester.tap(find.byTooltip('打开侧边栏'));
    await tester.pumpAndSettle();
    await mouseButton(tester, kBackMouseButton);
    expect(find.byType(Drawer), findsNothing);
    await mouseButton(tester, kForwardMouseButton);
    expect(find.byType(Drawer), findsOneWidget);
  });

  testWidgets('宽屏侧栏不占返回层级，鼠标侧键可重新进入设置', (tester) async {
    await mount(tester, width: 800);
    await mouseButton(tester, kBackMouseButton);
    expect(find.byTooltip('收起侧边栏'), findsOneWidget);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('模型设置'));
    await tester.pumpAndSettle();
    await mouseButton(tester, kBackMouseButton);
    expect(find.byType(BackButton), findsOneWidget);
    await mouseButton(tester, kBackMouseButton);
    expect(find.byTooltip('收起侧边栏'), findsOneWidget);
    await mouseButton(tester, kForwardMouseButton);
    expect(find.text('模型设置'), findsOneWidget);
    await mouseButton(tester, kForwardMouseButton);
    expect(find.byType(BackButton), findsOneWidget);
    expect(find.text('添加供应商'), findsOneWidget);
  });

  testWidgets('打开抽屉后切换宽屏不会留下可返回的覆盖层', (tester) async {
    await mount(tester);
    await tester.tap(find.byTooltip('打开侧边栏'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(800, 844);
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsNothing);
    expect(find.byTooltip('收起侧边栏'), findsOneWidget);
    expect(Navigator.canPop(tester.element(find.byType(Scaffold))), isFalse);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsNothing);
  });

  for (final width in [320.0, 800.0]) {
    testWidgets('侧栏只拉取云端对话并保留输入草稿 $width', (tester) async {
      final sync = _Sync();
      await mount(tester, width: width, sync: sync);
      await tester.enterText(find.byType(TextField), '尚未发送');
      if (width < 800) {
        await tester.tap(find.byTooltip('打开侧边栏'));
        await tester.pumpAndSettle();
      }
      final pull = find.byTooltip('拉取云端对话');
      expect(pull, findsOneWidget);
      await tester.tap(pull);
      await tester.pumpAndSettle();
      expect(sync.pulls, 1);
      expect(sync.pushes, 0);
      final status = find.textContaining('已拉取');
      expect(status, findsOneWidget);
      await tester.tap(status);
      await tester.pumpAndSettle();
      await tester.tap(find.text('立即上传'));
      await tester.pumpAndSettle();
      expect(sync.pulls, 1);
      expect(sync.pushes, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('尚未发送'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final theme in [AppTheme.light, AppTheme.dark]) {
    testWidgets('WebDAV 底部固定保存，返回时保护草稿，保存后只返回上一级 $theme', (tester) async {
      final sync = _Sync()..config = const SyncConfig();
      final narrow = theme == AppTheme.light;
      await mount(
        tester,
        width: narrow ? 320 : 800,
        sync: sync,
        preferences: ChatPreferences(theme: theme),
      );
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      if (narrow) await tap(find.byTooltip('打开侧边栏'));
      await tap(find.text('设置'));
      await tap(find.text('WebDAV 同步'));
      void checkSave(bool enabled) {
        final button = find.widgetWithText(FilledButton, '保存设置');
        expect(button.hitTestable(), findsOneWidget);
        expect(
          find.descendant(
            of: button,
            matching: find.byIcon(Icons.save_outlined),
          ),
          findsOneWidget,
        );
        expect(tester.widget<FilledButton>(button).enabled, enabled);
        final material = find.descendant(
          of: button,
          matching: find.byType(Material),
        );
        final background = tester.widget<Material>(material).color!;
        final foreground = DefaultTextStyle.of(
          tester.element(find.text('保存设置')),
        ).style.color!;
        final a = Color.alphaBlend(foreground, background).computeLuminance();
        final b = background.computeLuminance();
        expect(
          (a > b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05)),
          greaterThanOrEqualTo(4.5),
        );
      }

      checkSave(false);
      await tap(find.text('启用 WebDAV 同步'));
      checkSave(true);
      final save = find.text('保存设置');
      final position = tester.getCenter(save);
      expect(position.dy, greaterThan(780));
      await tester.ensureVisible(find.text('端到端加密'));
      await tester.pumpAndSettle();
      expect(tester.getCenter(save), position);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(save).dy, lessThan(544));
      expect(save.hitTestable(), findsOneWidget);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(find.text('继续编辑'));
      await tap(find.byType(BackButton));
      await tap(find.text('保存并返回'));
      expect(sync.config.enabled, isFalse);
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'https://dav.example.invalid');
      await tester.enterText(fields.at(1), 'demo');
      await tester.enterText(fields.at(2), 'example');
      await tap(find.byType(BackButton));
      await tap(find.text('保存并返回'));
      await tap(find.text('取消'));
      expect(sync.config.enabled, isFalse);
      await tap(find.byType(BackButton));
      await tap(find.text('保存并返回'));
      await tap(find.text('启用并拉取'));
      expect(sync.config.enabled, isTrue);
      expect(find.text('模型设置'), findsOneWidget);
      await tap(find.text('WebDAV 同步'));
      checkSave(false);
      await tap(find.text('启用 WebDAV 同步'));
      await tap(find.byType(BackButton));
      await tap(find.text('放弃更改'));
      expect(sync.config.enabled, isTrue);
      expect(find.text('模型设置'), findsOneWidget);
    });
  }

  testWidgets('WebDAV 首次接入先确认，图片和其他附件可独立关闭，更换地址清除授权码', (tester) async {
    final sync = _Sync()..config = const SyncConfig();
    await mount(tester, width: 800, sync: sync);
    expect(find.byTooltip('拉取云端对话'), findsNothing);
    Future<void> tap(String title) async {
      final item = find.text(title);
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    await tap('设置');
    await tap('WebDAV 同步');
    tester.view.physicalSize = const Size(320, 620);
    await tester.pumpAndSettle();
    await tap('启用 WebDAV 同步');
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'https://dav.example.invalid');
    await tester.enterText(fields.at(1), 'demo');
    await tester.enterText(fields.at(2), 'example');
    expect(tester.widget<TextField>(fields.at(2)).obscureText, isTrue);
    await tap('测试连接');
    expect(sync.tests, 1);
    expect(sync.config.enabled, isFalse);
    await tap('同步图片');
    await tap('保存设置');
    expect(sync.config.enabled, isFalse);
    await tap('启用并拉取');
    expect(sync.config.enabled, isTrue);
    expect(sync.config.images, isFalse);
    expect(sync.config.files, isTrue);
    await tap('同步图片');
    await tap('同步其他附件');
    await tap('保存设置');
    expect(sync.config.images, isTrue);
    expect(sync.config.files, isFalse);
    await tester.enterText(fields.at(0), 'https://another.example.invalid');
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(fields.at(2)).controller!.text, isEmpty);
    await tap('测试连接');
    expect(sync.tests, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('端到端加密需确认备份，替换需确认，关闭同步保留原密钥', (tester) async {
    final sync = _Sync();
    await mount(tester, width: 800, sync: sync);
    await tester.tap(find.textContaining('准备就绪'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(320, 620);
    await tester.pumpAndSettle();
    Future<void> tap(String title) async {
      final item = find.text(title);
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    await tap('回到前台时拉取');
    await tap('仅在 WLAN 下传输图片和附件');
    await tap('端到端加密');
    await tap('生成密钥');
    final field = find.byType(TextField).last;
    final key = tester.widget<TextField>(field).controller!.text;
    expect(key.length, 44);
    expect(tester.widget<TextField>(field).obscureText, isTrue);
    await tap('生成密钥');
    await tap('取消');
    expect(tester.widget<TextField>(field).controller!.text, key);
    await tap('保存设置');
    final button = find.widgetWithText(FilledButton, '启用并拉取');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tap('我已备份同步密钥');
    await tap('启用并拉取');
    expect(sync.config.encryptionKey, key);
    expect(sync.config.wifiOnly, isTrue);
    expect(sync.config.pullOnResume, isTrue);
    await tap('端到端加密');
    await tap('保存设置');
    expect(find.textContaining('服务器可以读取'), findsOneWidget);
    await tap('取消');
    await tap('启用 WebDAV 同步');
    await tap('保存设置');
    expect(sync.config.enabled, isFalse);
    expect(sync.config.encryptionKey, key);
    expect(tester.takeException(), isNull);
  });

  testWidgets('时间标记每个会话独立，重试复用且界面只显示原文', (tester) async {
    final model = _Model();
    final (chat, store) = await mount(tester, model: model);
    chat.send('第一条');
    await tester.pumpAndSettle();
    final first = model.lastPrompt;
    expect(first, contains('[消息时间：'));
    expect(store.history.single.messages.first.text, '第一条');
    expect(find.textContaining('[消息时间：'), findsNothing);
    chat.retry();
    await tester.pumpAndSettle();
    expect(model.lastPrompt, first);
    chat.send('继续');
    await tester.pumpAndSettle();
    expect(model.lastPrompt, '继续');
    chat.select(null);
    chat.send('新会话');
    await tester.pumpAndSettle();
    expect(model.lastPrompt, contains('[消息时间：'));
  });

  testWidgets('聚焦后工具合并，键盘升降不打断输入，菜单可打开设置或点按外部关闭', (tester) async {
    final (chat, _) = await mount(tester, width: 320);
    await chat.saveSettings(
      chat.settings.copyWith(
        capabilities: const ModelCapabilities(reasoning: true),
      ),
    );
    await tester.pumpAndSettle();
    final add = find.byTooltip('添加附件');
    final search = find.byTooltip('配置联网搜索');
    final thinking = find.byTooltip('思考设置');
    final tools = find.byTooltip('工具菜单');
    final input = find.byType(TextField);
    final focus = tester.widget<TextField>(input).focusNode!;
    final width = tester.getSize(input).width;
    expect(tester.getCenter(search).dx - tester.getCenter(add).dx, 36);
    expect(tester.getCenter(thinking).dx - tester.getCenter(search).dx, 36);
    await tester.enterText(input, '输入草稿');
    await tester.pumpAndSettle();
    expect(tools, findsOneWidget);
    expect(add, findsNothing);
    expect(search, findsNothing);
    expect(thinking, findsNothing);
    final expanded = tester.getSize(input).width;
    expect(expanded, greaterThan(width));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.getSize(input).width, expanded);
    await tester.dragFrom(const Offset(310, 180), const Offset(-140, 0));
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    await tester.tap(tools);
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    expect(find.text('添加附件'), findsOneWidget);
    expect(find.text('联网搜索'), findsOneWidget);
    expect(find.text('深度思考'), findsOneWidget);
    expect(
      tester.getBottomLeft(find.text('深度思考')).dy,
      lessThan(tester.getTopLeft(tools).dy),
    );
    await tester.tapAt(const Offset(4, 100));
    await tester.pumpAndSettle();
    expect(find.text('深度思考'), findsNothing);
    expect(focus.hasFocus, isTrue);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    expect(tools, findsNothing);
    expect(add, findsOneWidget);
    expect(search, findsOneWidget);
    expect(thinking, findsOneWidget);
    expect(tester.getSize(input).width, width);
    expect(find.text('输入草稿'), findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tools, findsOneWidget);
    await tester.tap(tools);
    await tester.pumpAndSettle();
    await tester.tap(find.text('深度思考'));
    await tester.pumpAndSettle();
    expect(find.text('启用思考'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    await tester.tapAt(const Offset(30, 180));
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isFalse);
    expect(add, findsOneWidget);
    expect(search, findsOneWidget);
    expect(thinking, findsOneWidget);
    expect(find.text('输入草稿'), findsOneWidget);
  });

  testWidgets('Windows 右键与长按可从地球和工具菜单打开搜索设置', (tester) async {
    final (chat, _) = await mount(tester, width: 960);
    await chat.saveSettings(
      chat.settings.copyWith(
        baseUrl: 'https://model.invalid/v1',
        tavilyApiKey: 'fixture',
        searchEnabled: false,
      ),
    );
    await tester.pumpAndSettle();
    final globe = find.byTooltip('开启联网搜索 · 右键或长按打开设置');
    Future<void> openSettings(Finder target, {required bool rightClick}) async {
      if (rightClick) {
        await tester.tap(
          target,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
      } else {
        await tester.longPress(target);
      }
      await tester.pumpAndSettle();
      expect(find.text('Tavily 联网搜索'), findsOneWidget);
      expect(chat.settings.searchEnabled, isFalse);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    }

    await openSettings(globe, rightClick: true);
    await openSettings(globe, rightClick: false);
    await tester.enterText(find.byType(TextField), '草稿');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('工具菜单'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('联网搜索'), findsNothing);
    expect(find.byTooltip('工具菜单'), findsOneWidget);
    for (final rightClick in [true, false]) {
      await tester.tap(find.byTooltip('工具菜单'));
      await tester.pumpAndSettle();
      expect(find.text('当前模型不支持'), findsOneWidget);
      await openSettings(find.text('联网搜索'), rightClick: rightClick);
    }
    await tester.tap(find.byTooltip('工具菜单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('联网搜索'));
    await tester.pumpAndSettle();
    expect(chat.settings.searchEnabled, isTrue);
    expect(find.text('草稿'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final width in [320.0, 960.0]) {
    testWidgets('输入框按当前模型显示思考档位并保存选择 $width', (tester) async {
      final (chat, store) = await mount(tester, width: width);
      expect(find.byTooltip('思考设置'), findsNothing);
      expect(find.byTooltip('深度思考 · 当前模型不支持'), findsOneWidget);
      await chat.saveSettings(
        chat.settings.copyWith(
          profiles: const [
            ApiProfile(
              name: '测试',
              baseUrl: ApiSettings.demoUrl,
              model: 'mock',
              apiKey: '',
              capabilities: ModelCapabilities(reasoning: true),
            ),
            ApiProfile(
              name: '测试',
              baseUrl: ApiSettings.demoUrl,
              model: 'other',
              apiKey: '',
              capabilities: ModelCapabilities(reasoning: true),
            ),
          ],
          capabilities: const ModelCapabilities(
            reasoning: true,
            efforts: [
              ThinkingEffort.low,
              ThinkingEffort.high,
              ThinkingEffort.max,
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.wb_incandescent_rounded), findsOneWidget);
      await tester.tap(find.byTooltip('思考设置'));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(find.byType(Slider)).divisions, 2);
      expect(find.text('Medium'), findsNothing);
      await tester.drag(find.byType(Slider), const Offset(200, 0));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      expect(find.text('保存思考设置？'), findsOneWidget);
      await tester.tap(find.text('保存并返回'));
      await tester.pumpAndSettle();
      expect(store.settings.thinkingLevel, ThinkingEffort.max);
      await tester.tap(find.byTooltip('思考设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('启用思考'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(store.settings.useThinking, isFalse);
      expect(find.byIcon(Icons.lightbulb_outline_rounded), findsOneWidget);
      expect(store.settings.preferredLevel, ThinkingEffort.max);
      expect(
        store.settings.profiles.first.capabilities.effort,
        ThinkingEffort.max,
      );
      expect(
        store.settings.profiles.first.capabilities.thinkingEnabled,
        isFalse,
      );
      expect(store.settings.profiles.last.capabilities.thinkingEnabled, isTrue);
      expect(store.settings.profiles.last.capabilities.effort, isNull);
    });
  }

  List<Conversation> examples() => [
    Conversation(
      id: 'a',
      messages: const [ChatMessage(MessageRole.user, '新计划')],
    ),
    Conversation(
      id: 'b',
      customTitle: '旅行',
      messages: const [
        ChatMessage(MessageRole.user, '周末安排'),
        ChatMessage(MessageRole.assistant, '可以骑行到 west lake。'),
      ],
    ),
  ];

  for (final width in [320.0, 800.0]) {
    testWidgets('顶部菜单右侧可开始新对话并保留原会话草稿 $width', (tester) async {
      final (chat, _) = await mount(tester, width: width, history: examples());
      chat.select('b');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '旅行草稿');
      final menu = find.byTooltip(width < 800 ? '打开侧边栏' : '收起侧边栏');
      final create = find.byTooltip('新对话');
      expect(
        tester.getCenter(create).dx,
        greaterThan(tester.getCenter(menu).dx),
      );
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(chat.selected, isNull);
      expect(find.text('旅行草稿'), findsNothing);
      if (width < 800) {
        await tester.tap(menu);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.widgetWithText(ListTile, '旅行'));
      await tester.pumpAndSettle();
      expect(find.text('旅行草稿'), findsOneWidget);
    });
  }

  testWidgets('从选择模型弹窗直达模型设置，返回聊天页时保留当前模型', (tester) async {
    final (chat, _) = await mount(tester, width: 320);
    final settings = chat.settings;
    await tester.tap(find.byTooltip('选择对话模型'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('前往模型设置'));
    await tester.pumpAndSettle();
    expect(find.text('添加供应商'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byTooltip('选择对话模型'), findsOneWidget);
    expect(chat.settings, same(settings));
  });

  testWidgets('从侧栏操作其他对话时保留当前会话', (tester) async {
    final (chat, store) = await mount(tester, width: 960, history: examples());
    chat.select('b');
    await tester.pumpAndSettle();
    expect(find.byTooltip('对话选项'), findsNWidgets(2));
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListTile, '新计划'),
        matching: find.byTooltip('对话选项'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('置顶对话'));
    await tester.pumpAndSettle();
    expect(store.history.first.pinned, isTrue);
    expect(chat.selectedId, 'b');
  });
  testWidgets('HTML 页面和源码均可全屏打开，关闭卡片只恢复卡片源码', (tester) async {
    final (chat, _) = await mount(
      tester,
      history: [
        Conversation(
          id: 'h',
          messages: const [
            ChatMessage(MessageRole.user, '预览'),
            ChatMessage(MessageRole.assistant, '''**摘要**

```html-card
<p>卡片正文</p>
```

*后续建议*

```html-card
<strong>第二张卡片</strong>
```
```html
<title>周报</title><main>页面正文</main>
```'''),
          ],
        ),
      ],
      preferences: const ChatPreferences(renderHtmlCards: true),
    );
    chat.select('h');
    await tester.pumpAndSettle();
    expect(find.text('卡片正文', findRichText: true), findsOneWidget);
    double top(String text) =>
        tester.getTopLeft(find.text(text, findRichText: true)).dy;
    expect(top('摘要'), lessThan(top('卡片正文')));
    expect(top('卡片正文'), lessThan(top('后续建议')));
    expect(top('后续建议'), lessThan(top('第二张卡片')));
    expect(find.text('周报'), findsOneWidget);
    expect(find.text('页面正文'), findsNothing);
    await tester.tap(find.byTooltip('查看 HTML 源码'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('复制代码'), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'HTML 源码'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全屏查看页面'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '周报'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await chat.saveSettings(
      chat.settings.copyWith(preferences: const ChatPreferences()),
    );
    await tester.pumpAndSettle();
    expect(find.text('全屏查看页面'), findsOneWidget);
    expect(find.byTooltip('查看 HTML 源码'), findsOneWidget);
    expect(
      find.textContaining('<p>卡片正文</p>', findRichText: true),
      findsOneWidget,
    );
  });
  for (final width in [320.0, 960.0]) {
    testWidgets('回复用量自动缩写，缓存率按原始数量计算 $width', (tester) async {
      final (chat, _) = await mount(
        tester,
        width: width,
        history: [
          Conversation(
            id: 'compact-usage',
            messages: const [
              ChatMessage(
                MessageRole.assistant,
                '统计一',
                usage: TokenUsage(
                  inputTokens: 16000,
                  cachedTokens: 12345,
                  outputTokens: 1000,
                  tokensPerSecond: 1250,
                ),
              ),
              ChatMessage(
                MessageRole.assistant,
                '统计二',
                usage: TokenUsage(
                  inputTokens: 1250000,
                  cachedTokens: 999950,
                  outputTokens: 999,
                ),
              ),
            ],
          ),
        ],
      );
      chat.select('compact-usage');
      await tester.pumpAndSettle();
      expect(find.text('输出 1k'), findsOneWidget);
      expect(find.text('1.3k tok/s'), findsOneWidget);
      final input = tester.getRect(find.text('输入 16k'));
      final cache = tester.getRect(find.text('缓存 77.2%'));
      expect(cache.top, input.top);
      final speed = tester.getRect(find.text('1.3k tok/s'));
      expect(
        speed.top,
        width == 960 ? equals(input.top) : greaterThan(input.top),
      );
      expect(find.text('输出 999'), findsOneWidget);
      expect(find.text('输入 1.3M'), findsOneWidget);
      expect(find.text('缓存 80.0%'), findsOneWidget);
      expect(
        find.byTooltip(RegExp('输入 16,000 Token，缓存 77.2%')),
        findsOneWidget,
      );
    });

    testWidgets('回复末尾的 Token 用量跟随版本切换，区分未知和零命中 $width', (tester) async {
      final (chat, _) = await mount(
        tester,
        width: width,
        history: [
          Conversation(
            id: 'usage',
            messages: [
              const ChatMessage(MessageRole.user, '提问'),
              const ChatMessage(MessageRole.assistant, '没有统计的历史回复'),
              const ChatMessage(MessageRole.user, '追问'),
              ChatMessage.fromVersions(const [
                ChatMessage(
                  MessageRole.assistant,
                  '未完成的回复',
                  interrupted: true,
                  usage: TokenUsage(inputTokens: 42, cachedTokens: 0),
                ),
                ChatMessage(
                  MessageRole.assistant,
                  '完整回复',
                  usage: TokenUsage(
                    inputTokens: 960,
                    cachedTokens: 320,
                    outputTokens: 125,
                    tokensPerSecond: 21.38,
                  ),
                ),
              ], 1),
            ],
          ),
        ],
      );
      chat.select('usage');
      await tester.pumpAndSettle();
      expect(find.text('缓存 —'), findsOneWidget);
      expect(find.text('输出 125'), findsOneWidget);
      expect(find.text('21.4 tok/s'), findsOneWidget);
      final input = tester.getRect(find.text('输入 960'));
      final cache = tester.getRect(find.text('缓存 33.3%'));
      expect(cache.top, input.top);
      expect(cache.left, greaterThan(input.right));
      await tester.tap(find.byTooltip('上一个版本'));
      await tester.pumpAndSettle();
      expect(find.text('回复未完成'), findsOneWidget);
      expect(find.text('缓存 0.0%'), findsOneWidget);
      expect(find.text('输出 —'), findsNWidgets(2));
      expect(find.text('— tok/s'), findsNWidgets(2));
      expect(find.text('输出 125'), findsNothing);
    });
  }

  testWidgets('历史压缩提示跟随回复版本，在两侧布局切换时保留', (tester) async {
    final (chat, store) = await mount(
      tester,
      model: _Model(),
      history: [
        Conversation(
          id: 'long',
          messages: [
            const ChatMessage(MessageRole.user, '开头'),
            ChatMessage(MessageRole.assistant, 'a' * 4500),
          ],
        ),
      ],
    );
    chat.select('long');
    await chat.saveSettings(
      chat.settings.copyWith(
        capabilities: const ModelCapabilities(contextLength: 1500),
      ),
    );
    expect(chat.send('继续'), isTrue);
    await tester.pumpAndSettle();
    expect(store.history.single.messages.last.compactedTurns, 1);
    expect(store.history.single.messages[1].text.length, 4500);
    await tester.scrollUntilVisible(
      find.text('已压缩 1 轮上下文'),
      500,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.text('已压缩 1 轮上下文'), findsOneWidget);
    tester.view.physicalSize = const Size(1100, 844);
    await tester.pumpAndSettle();
    expect(find.text('已压缩 1 轮上下文'), findsOneWidget);
    await chat.saveSettings(
      chat.settings.copyWith(capabilities: const ModelCapabilities()),
    );
    chat.retry();
    await tester.pumpAndSettle();
    expect(find.text('已压缩 1 轮上下文'), findsNothing);
    expect(store.history.single.messages.last.versions.first.compactedTurns, 1);
  });

  testWidgets('新版数据读取失败时阻止空记录写回，重试后恢复原会话', (tester) async {
    final store = _MemoryStore()
      ..settings = const ApiSettings(model: 'demo')
      ..history = examples()
      ..unsupported = true;
    final chat = ChatController(store, ChatEngine(_Model(), const []));
    addTearDown(chat.dispose);
    await chat.load();
    await tester.pumpWidget(QingxuApp(chat: chat));
    expect(find.textContaining('原文件已保留'), findsOneWidget);
    expect(chat.needsOnboarding, isFalse);
    expect(chat.send('不能写入'), isFalse);
    expect(await chat.saveSettings(const ApiSettings()), isFalse);
    store.unsupported = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(chat.loadFailed, isFalse);
    expect(chat.conversations.map((item) => item.id), ['a', 'b']);
  });

  test('首次引导仅面向成功读取且没有设置与对话的新用户', () async {
    final store = _MemoryStore();
    final chat = ChatController(store, ChatEngine(_Model(), const []));
    addTearDown(chat.dispose);
    expect(chat.needsOnboarding, isFalse);
    await chat.load();
    expect(chat.needsOnboarding, isTrue);
    store.failSettingsWrite = true;
    expect(await chat.completeOnboarding(), isFalse);
    expect(chat.needsOnboarding, isTrue);
    store.failSettingsWrite = false;
    expect(await chat.completeOnboarding(), isTrue);
    await chat.load();
    expect(chat.needsOnboarding, isFalse);
    store.settings = const ApiSettings();
    store.history = examples();
    await chat.load();
    expect(chat.needsOnboarding, isFalse);
  });

  test('单独导入配置时去重并激活首个可用模型，失败不改已有设置', () async {
    final store = _MemoryStore()
      ..settings = const ApiSettings(
        preferences: ChatPreferences(textScale: 1.1),
      );
    final chat = ChatController(store, ChatEngine(_Model(), const []));
    addTearDown(chat.dispose);
    await chat.load();
    const responses = ApiProfile(
      name: '待检查',
      baseUrl: ApiSettings.demoUrl,
      model: 'mock',
      apiKey: '',
      format: ApiFormat.responses,
    );
    const disabled = ApiProfile(
      name: '已停用',
      baseUrl: ApiSettings.demoUrl,
      model: 'disabled',
      apiKey: '',
      enabled: false,
    );
    const first = ApiProfile(
      name: '离线',
      baseUrl: ApiSettings.demoUrl,
      model: 'mock',
      apiKey: '',
    );
    const duplicate = ApiProfile(
      name: '重复',
      baseUrl: 'https://MOCK.invalid/v1/chat/completions/',
      model: 'mock',
      apiKey: '',
    );
    const second = ApiProfile(
      name: '另一个',
      baseUrl: ApiSettings.demoUrl,
      model: 'another',
      apiKey: '',
    );
    const invalid = ApiProfile(
      name: '无效',
      baseUrl: 'file:///local',
      model: 'invalid',
      apiKey: '',
    );
    expect(await chat.importProfiles([disabled, invalid]), 1);
    expect(chat.settings.isConfigured, isFalse);
    store.failSettingsWrite = true;
    await expectLater(chat.importProfiles([first]), throwsStateError);
    expect(chat.settings.profiles, [disabled]);
    expect(chat.busy, isFalse);
    store.failSettingsWrite = false;
    expect(await chat.importProfiles([responses, first, duplicate, second]), 3);
    expect(store.settings.profiles, [disabled, responses, first, second]);
    expect(chat.settings.format, ApiFormat.responses);
    expect(chat.settings.model, 'mock');
    expect(chat.settings.preferences.textScale, 1.1);
    expect(chat.needsOnboarding, isFalse);
    expect(store.history, isEmpty);
    expect(await chat.importProfiles([first, second]), 0);
    await chat.saveSettings(
      chat.settings.copyWith(
        profiles: const [],
        format: ApiFormat.chatCompletions,
      ),
    );
    expect(await chat.importProfiles([duplicate, second]), 1);
    expect(chat.settings.model, 'mock');
    expect(chat.settings.profiles.single, same(second));
  });

  testWidgets('导入仅追加新对话，失败或重复均保留原会话与草稿', (tester) async {
    final (chat, store) = await mount(
      tester,
      history: examples(),
      model: _Model(),
    );
    chat.select('b');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '正在编辑');
    final original = chat.selected!;
    final imported = Conversation(
      id: 'rikkahub:1',
      source: 'rikkahub',
      createdAtMs: 10,
      updatedAtMs: 20,
      messages: const [ChatMessage(MessageRole.user, '第一条消息', id: 'first')],
    );
    store.failHistoryWrite = true;
    await expectLater(chat.importConversations([imported]), throwsStateError);
    expect(chat.busy, isFalse);
    expect(chat.conversations, hasLength(2));
    store.failHistoryWrite = false;
    expect(
      await chat.importConversations([
        original.copyWith(customTitle: '重复'),
        imported,
        imported,
      ]),
      1,
    );
    expect(await chat.importConversations([imported]), 0);
    await tester.pumpAndSettle();
    expect(chat.selected, same(original));
    expect(store.history.map((item) => item.id), ['a', 'b', imported.id]);
    expect(find.text('正在编辑'), findsOneWidget);
    chat.select(imported.id);
    expect(chat.send('再问一次'), isTrue);
    await tester.pumpAndSettle();
    expect(chat.selected!.source, 'rikkahub');
    expect(chat.selected!.createdAtMs, 10);
    expect(chat.selected!.updatedAtMs, greaterThan(20));
    expect(chat.selected!.messages.first.id, 'first');
    expect(chat.selected!.messages.last.modelId, 'mock');
    expect(chat.selected!.messages.last.createdAt, isNotNull);
  });

  test('旧配置重新导入仅补充未记录的能力，不更改旧密钥或启用已停用供应商', () async {
    const legacy = ModelCapabilities.legacy();
    const old = ApiProfile(
      name: '离线',
      baseUrl: ApiSettings.demoUrl,
      model: 'a',
      apiKey: '',
      capabilities: legacy,
      enabled: false,
    );
    const added = ApiProfile(
      name: '离线',
      baseUrl: ApiSettings.demoUrl,
      model: 'b',
      apiKey: '',
      capabilities: ModelCapabilities(vision: true),
    );
    const active = ApiProfile(
      name: '本地',
      baseUrl: ApiSettings.demoUrl,
      model: 'c',
      apiKey: '',
      capabilities: ModelCapabilities(reasoning: true),
    );
    final store = _MemoryStore()
      ..settings = const ApiSettings(
        baseUrl: ApiSettings.demoUrl,
        model: 'c',
        capabilities: legacy,
        profiles: [old],
      );
    final chat = ChatController(store, ChatEngine(_Model(), const []));
    addTearDown(chat.dispose);
    await chat.load();
    final changed = await chat.importModels([
      old.copyWith(capabilities: added.capabilities),
      added,
      active,
    ]);
    expect(changed, (added: 1, updated: 2));
    expect(
      store.settings.profiles.every((p) => !p.enabled && p.capabilities.vision),
      isTrue,
    );
    expect(store.settings.capabilities.reasoning, isTrue);
    expect(store.settings.useThinking, isTrue);
    expect(store.settings.apiKey, isEmpty);
    expect((await chat.importModels([old, added, active])).updated, 0);
  });

  testWidgets('附件单独发送时用文件名做标题，重试需明确选择并沿用版本', (tester) async {
    final (chat, store) = await mount(tester, model: _Model());
    final file = ChatAttachment(
      name: '计划.txt',
      mimeType: 'text/plain',
      bytes: Uint8List.fromList([65]),
    );
    expect(chat.send('', attachments: [file]), isTrue);
    await tester.pumpAndSettle();
    expect(store.history.first.title, file.name);
    await tester.tap(find.byTooltip('重新生成'));
    await tester.pumpAndSettle();
    expect(find.text('重新发送附件？'), findsOneWidget);
    expect(find.text('仅发送文字'), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(chat.selected!.messages.last.versions, hasLength(1));
    await tester.tap(find.byTooltip('重新生成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('连同附件发送'));
    await tester.pumpAndSettle();
    expect(chat.selected!.messages.last.versions, hasLength(2));
  });

  testWidgets('重试选择仅发送文字时，后续提问沿用所选版本的附件选择', (tester) async {
    final model = _Model();
    final (chat, _) = await mount(tester, model: model);
    final file = ChatAttachment(
      name: '备注.txt',
      mimeType: 'text/plain',
      bytes: Uint8List.fromList([65]),
    );
    expect(chat.send('问题', attachments: [file]), isTrue);
    await tester.pumpAndSettle();
    expect(model.lastPrompt, contains('附件「备注.txt」'));
    await tester.tap(find.byTooltip('重新生成'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('仅发送文字'));
    await tester.pumpAndSettle();
    final onlyText = model.lastPrompt;
    expect(onlyText, isNot(contains('附件「备注.txt」')));
    expect(chat.send('继续'), isTrue);
    await tester.pumpAndSettle();
    expect(model.lastMessages[1].text, onlyText);
    expect(await chat.selectVersion(chat.selectedId!, 1, 0), isTrue);
    expect(chat.send('再继续'), isTrue);
    await tester.pumpAndSettle();
    expect(model.lastMessages[1].text, contains('附件「备注.txt」'));
  });

  Future<void> menu(WidgetTester tester, String label) async {
    if (find.byTooltip('对话选项').evaluate().isEmpty) {
      tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
      await tester.pumpAndSettle();
    }
    await tester.tap(
      find.descendant(
        of: find.byWidgetPredicate((w) => w is ListTile && w.selected),
        matching: find.byTooltip('对话选项'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('宽屏侧栏推拉改变聊天区宽度，窄屏抽屉只覆盖聊天区', (tester) async {
    await mount(tester, width: 920);
    final page = find.byType(Scaffold);
    final expanded = tester.getSize(page).width;
    await tester.enterText(find.byType(TextField), '保留草稿');
    await tester.tap(find.byTooltip('收起侧边栏'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.getSize(page).width, inExclusiveRange(expanded, 920));
    await tester.pumpAndSettle();
    expect(tester.getSize(page).width, 920);
    expect(find.text('本地对话'), findsNothing);
    await tester.tap(find.byTooltip('展开侧边栏'));
    await tester.pumpAndSettle();
    expect(tester.getSize(page).width, expanded);
    tester.view.physicalSize = const Size(620, 780);
    await tester.pumpAndSettle();
    tester.state<ScaffoldState>(page).openDrawer();
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(Drawer)).width, 596);
    expect(tester.getSize(page).width, 620);
    await tester.tap(find.byTooltip('关闭侧边栏'));
    await tester.pumpAndSettle();
    expect(find.text('保留草稿'), findsOneWidget);
  });

  testWidgets('重试保留版本，切换、分支和复制互不影响且保留原草稿', (tester) async {
    final (chat, store) = await mount(
      tester,
      history: examples(),
      model: _Model(),
    );
    chat.select('b');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('重新生成'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(store.history.first.messages.last.text, '**你好！**');
    await tester.tap(find.byTooltip('上一个版本'));
    await tester.pumpAndSettle();
    expect(store.history.first.messages.last.text, contains('骑行'));
    await tester.enterText(find.byType(TextField), '草稿留在旅行');
    await tester.tap(find.byTooltip('从这里创建分支').first);
    await tester.pumpAndSettle();
    expect(chat.selected!.messages, hasLength(1));
    expect(chat.selected!.title, '分支 · 旅行');
    expect(find.text('草稿留在旅行'), findsNothing);
    final branch = chat.selectedId;
    tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '旅行'));
    await tester.pumpAndSettle();
    expect(find.text('草稿留在旅行'), findsOneWidget);
    await menu(tester, '复制对话');
    expect(chat.selected!.title, '副本 · 旅行');
    await tester.tap(find.byTooltip('下一个版本'));
    await tester.pumpAndSettle();
    expect(chat.selected!.messages.last.selectedIndex, 1);
    expect(
      store.history
          .singleWhere((item) => item.id == 'b')
          .messages
          .last
          .selectedIndex,
      0,
    );
    expect(
      store.history.singleWhere((item) => item.id == branch).messages,
      hasLength(1),
    );
  });

  testWidgets('旧版导入按消息 ID 补回附件和备选版本，保留本地续聊，重复导入不写库', (tester) async {
    final original = Conversation(
      id: 'rikkahub:old',
      source: 'rikkahub',
      customTitle: '自定义',
      pinned: true,
      messages: const [
        ChatMessage(MessageRole.user, '[文档]', id: 'u'),
        ChatMessage(MessageRole.assistant, '原稿', id: 'a'),
        ChatMessage(MessageRole.user, '本地续聊'),
      ],
    );
    final incoming = original.copyWith(
      customTitle: '备份名',
      pinned: false,
      messages: [
        const ChatMessage(
          MessageRole.user,
          '',
          id: 'u',
          attachments: [ChatAttachment(name: '示例.txt', mimeType: 'text/plain')],
        ),
        ChatMessage.fromVersions(const [
          ChatMessage(MessageRole.assistant, '备选', id: 'b'),
          ChatMessage(MessageRole.assistant, '原稿', id: 'a'),
        ], 0),
        ChatMessage.fromVersions(const [
          ChatMessage(
            MessageRole.assistant,
            '',
            interrupted: true,
            id: 'hidden',
          ),
          ChatMessage(MessageRole.assistant, '原来未选中的回复', id: 'reply'),
        ], 0),
      ],
    );
    final (chat, store) = await mount(tester, history: [original]);
    chat.select(original.id);
    expect((await chat.importHistory([incoming])).updated, 1);
    final restored = store.history.single;
    expect(restored.pinned, isTrue);
    expect(restored.title, '自定义');
    expect(restored.messages[1].selectedIndex, 1);
    expect(restored.messages[2].versions.last.text, '原来未选中的回复');
    expect(restored.messages.last.text, '本地续聊');
    store.failHistoryWrite = true;
    expect((await chat.importHistory([incoming])).updated, 0);
    await tester.pumpAndSettle();
    expect(find.text('示例.txt'), findsOneWidget);
    expect(find.text('附件缺失'), findsOneWidget);
    expect(await chat.selectVersion(original.id, 1, 0), isFalse);
    expect(await chat.duplicate(original.id), isNull);
    expect(chat.selected, same(restored));
  });

  testWidgets('搜索本地标题和内容，清空、选择和新建都不影响草稿', (tester) async {
    final (chat, _) = await mount(tester, width: 800, history: examples());
    await tester.enterText(find.byType(TextField), '未发送');
    await tester.tap(find.byTooltip('搜索对话'));
    await tester.pumpAndSettle();
    final search = find.descendant(
      of: find.byType(ConversationSidebar),
      matching: find.byType(TextField),
    );
    await tester.enterText(search, '  WEST  ');
    await tester.pump();
    expect(find.text('旅行'), findsOneWidget);
    expect(find.text('新计划'), findsNothing);
    await tester.enterText(search, '不存在的标题');
    await tester.pump();
    expect(find.text('没有找到匹配的对话'), findsOneWidget);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pump();
    expect(find.text('新计划'), findsOneWidget);
    await tester.enterText(search, '旅行');
    await tester.pump();
    expect(find.text('新计划'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, '旅行'));
    await tester.pumpAndSettle();
    expect(chat.selectedId, 'b');
    expect(search, findsNothing);
    expect(find.text('新计划'), findsOneWidget);
    await tester.tap(find.byTooltip('搜索对话'));
    await tester.pumpAndSettle();
    await tester.enterText(search, '另一个词');
    await tester.pump();
    await tester.tap(find.byTooltip('新建对话'));
    await tester.pumpAndSettle();
    expect(chat.selected, isNull);
    expect(search, findsNothing);
    expect(find.text('未发送'), findsOneWidget);
  });

  testWidgets('小屏抽屉在软键盘上方搜索，关闭后能进入设置', (tester) async {
    await mount(tester, width: 320, history: examples());
    tester.view.physicalSize = const Size(320, 540);
    final scaffold = tester.state<ScaffoldState>(find.byType(Scaffold));
    scaffold.openDrawer();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索对话'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(Drawer),
        matching: find.byType(TextField),
      ),
      '骑行',
    );
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.text('旅行')).dy, lessThan(280));
    await tester.tap(find.byTooltip('退出搜索'));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(scaffold.isDrawerOpen, isFalse);
    expect(find.text('模型设置'), findsOneWidget);
  });

  testWidgets('重命名、置顶、发送、重试及取消置顶保持元数据和选中状态', (tester) async {
    final (chat, store) = await mount(
      tester,
      width: 900,
      history: examples(),
      model: _Model(),
    );
    await tester.tap(find.text('旅行'));
    await tester.pumpAndSettle();
    await menu(tester, '重命名');
    await tester.enterText(find.byType(TextFormField), '  ');
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
          .onPressed,
      isNull,
    );
    await tester.enterText(find.byType(TextFormField), '  骑行计划  ');
    await tester.pump();
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(find.text('保存对话标题？'), findsOneWidget);
    await tester.tap(find.text('保存并返回'));
    await tester.pumpAndSettle();
    expect(store.history.last.title, '骑行计划');
    await menu(tester, '置顶对话');
    expect(store.history.last.pinned, isTrue);
    expect(chat.selectedId, 'b');
    expect(find.byIcon(Icons.push_pin_rounded), findsOneWidget);
    bool bFirst() =>
        tester.getTopLeft(find.widgetWithText(ListTile, '骑行计划')).dy <
        tester.getTopLeft(find.widgetWithText(ListTile, '新计划')).dy;
    expect(bFirst(), isTrue);
    await menu(tester, '取消置顶');
    expect(bFirst(), isFalse);
    await menu(tester, '置顶对话');
    expect(chat.send('另一条消息'), isTrue);
    await tester.pumpAndSettle();
    chat.retry();
    await tester.pumpAndSettle();
    expect(store.history.first.pinned, isTrue);
    expect(store.history.first.title, '骑行计划');
    expect(chat.selectedId, 'b');
    store.failHistoryWrite = true;
    await menu(tester, '取消置顶');
    expect(find.text('未能保存对话更改。'), findsOneWidget);
    expect(chat.selected!.pinned, isTrue);
    store.failHistoryWrite = false;
    await menu(tester, '删除对话');
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(chat.selected, isNull);
    expect(store.history.single.id, 'a');
  });

  testWidgets('切换会话时隔离输入控制器、光标位置和焦点', (tester) async {
    final (chat, _) = await mount(tester, width: 960, history: examples());
    chat.select('a');
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    await tester.enterText(field, '第一个草稿');
    final first = tester.widget<TextField>(field);
    first.controller!.selection = const TextSelection.collapsed(offset: 2);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '旅行'));
    await tester.pumpAndSettle();
    final second = tester.widget<TextField>(field);
    expect(second.controller, isNot(same(first.controller)));
    expect(second.focusNode!.hasFocus, isFalse);
    expect(second.controller!.text, isEmpty);
    await tester.enterText(field, '第二个草稿');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '新计划'));
    await tester.pumpAndSettle();
    final restored = tester.widget<TextField>(field);
    expect(restored.controller, same(first.controller));
    expect(restored.controller!.text, '第一个草稿');
    expect(restored.controller!.selection.baseOffset, 2);
  });

  testWidgets('生成中搜索并切换对话，停止时片段仍属于原会话', (tester) async {
    final (chat, store) = await mount(tester, width: 900, history: examples());
    chat.select('b');
    expect(chat.send('下一步'), isTrue);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(chat.partialReply, isNotEmpty);
    await tester.tap(find.byTooltip('搜索对话'));
    await tester.pump();
    await tester.enterText(
      find.descendant(
        of: find.byType(ConversationSidebar),
        matching: find.byType(TextField),
      ),
      '新计',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(ListTile, '新计划'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(chat.selectedId, 'a');
    expect(chat.partialReply, isEmpty);
    expect(find.byTooltip('停止生成'), findsNothing);
    expect(
      tester
          .widgetList<Badge>(find.byType(Badge))
          .where((b) => b.isLabelVisible),
      hasLength(1),
    );
    await tester.enterText(find.byType(TextField), '新计划的草稿');
    await tester.pump();
    await tester.tap(find.text('另一段对话正在生成，点击前往'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(chat.selectedId, 'b');
    expect(find.text('新计划的草稿'), findsNothing);
    expect(
      tester
          .widgetList<Badge>(find.byType(Badge))
          .where((b) => b.isLabelVisible),
      isEmpty,
    );
    await tester.tap(find.byTooltip('停止生成'));
    await tester.pumpAndSettle();
    chat.select('a');
    await tester.pumpAndSettle();
    expect(find.text('新计划的草稿'), findsOneWidget);
    expect(chat.selected!.messages, hasLength(1));
    expect(store.history.first.id, 'b');
    expect(store.history.first.title, '旅行');
    expect(store.history.first.messages.last.interrupted, isTrue);
  });

  testWidgets('Enter 默认发送，Shift + Enter 在光标处换行，中文组词时可确认候选词', (tester) async {
    final (chat, store) = await mount(tester, width: 800, model: _Model());
    expect(find.text('Enter 发送 · Shift + Enter 换行'), findsOneWidget);
    final input = find.byType(TextField);
    await tester.enterText(input, '拼音');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '拼音',
        composing: TextRange(start: 0, end: 2),
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(chat.selected, isNull);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '第一行第二行',
        selection: TextSelection.collapsed(offset: 3),
      ),
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    final draft = tester.widget<TextField>(input).controller!;
    expect(draft.text, '第一行\n第二行');
    expect(draft.selection, const TextSelection.collapsed(offset: 4));
    expect(chat.selected, isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(store.history.single.messages.first.text, '第一行\n第二行');
    await tester.enterText(input, '第三行');
    await tester.sendKeyEvent(
      LogicalKeyboardKey.numpadEnter,
      platform: 'android',
    );
    await tester.pumpAndSettle();
    expect(store.history.single.messages[2].text, '第三行');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('消息字号叠加系统缩放，气泡可单独关闭', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final (chat, _) = await mount(
      tester,
      history: examples(),
      preferences: const ChatPreferences(showBubbles: false, textScale: 1.25),
    );
    expect(find.byType(ActionChip), findsNothing);
    chat.select('b');
    await tester.pumpAndSettle();
    final question = find.text('周末安排');
    final bubble = find
        .ancestor(of: question, matching: find.byType(Container))
        .first;
    expect(tester.widget<Container>(bubble).decoration, isNull);
    for (final item in [question, find.byType(ReplyBody)]) {
      expect(
        MediaQuery.textScalerOf(tester.element(item)).scale(16),
        closeTo(24, .01),
      );
    }
    expect(
      MediaQuery.textScalerOf(tester.element(find.byType(TextField))).scale(16),
      closeTo(19.2, .01),
    );
    await chat.saveSettings(
      chat.settings.copyWith(preferences: const ChatPreferences()),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Container>(bubble).decoration, isA<BoxDecoration>());
    chat.select(null);
    await tester.pumpAndSettle();
    expect(find.byType(ActionChip), findsNothing);
  });

  List<String> browserRequests(WidgetTester tester, {bool success = true}) {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final opened = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'launch');
      expect(call.arguments['useWebView'], isFalse);
      opened.add(call.arguments['url'] as String);
      return success;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    return opened;
  }

  List<String> clipboardWrites(WidgetTester tester) {
    final writes = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        writes.add(call.arguments['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    return writes;
  }

  testWidgets('冷刺激流程识别 Markdown 换行和缩进，保留前后正文及非流程代码', (tester) async {
    const labels = [
      '手指受到寒冷刺激',
      '血管收缩，减少散热',
      '手指温度持续下降',
      '血管暂时舒张',
      '温暖血液流入手指',
      '手指温度回升',
      '血管再次收缩',
      '周期循环',
    ];
    final flow = labels.join('\\\n&#x20;       ↓\\\n');
    final (chat, _) = await mount(
      tester,
      history: [
        Conversation(
          id: 'cold',
          messages: [
            const ChatMessage(MessageRole.user, '为什么？'),
            ChatMessage(MessageRole.assistant, '''过程如下
$flow
以上是一个周期。
```dart
甲
↓
乙
```
```text
甲
↓
```'''),
          ],
        ),
      ],
    );
    chat.select('cold');
    await tester.pumpAndSettle();
    expect(tester.widget<ReadingFlow>(find.byType(ReadingFlow)).stages, labels);
    expect(find.byIcon(Icons.arrow_downward_rounded), findsNWidgets(7));
    expect(find.text('过程如下'), findsOneWidget);
    expect(find.text('以上是一个周期。'), findsOneWidget);
    expect(find.byType(ReplyCodeBlock), findsNWidgets(2));
  });

  testWidgets('正文流程居中，折叠说明可展开，复制可读内容或原始回复', (tester) async {
    const reply = '''打开设置
    ↓
选择主题
<details><summary>补充说明</summary>

**可随时更改**
</details>''';
    final clipboard = clipboardWrites(tester);
    final (chat, _) = await mount(
      tester,
      preferences: const ChatPreferences(reduceMotion: true),
      history: [
        Conversation(
          id: 'flow',
          messages: const [
            ChatMessage(MessageRole.user, '如何设置？'),
            ChatMessage(MessageRole.assistant, reply),
          ],
        ),
      ],
    );
    chat.select('flow');
    await tester.pumpAndSettle();
    expect(find.byType(ReadingFlow), findsOneWidget);
    expect(find.byIcon(Icons.arrow_downward_rounded), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('选择主题')).dy,
      greaterThan(tester.getTopLeft(find.text('打开设置')).dy),
    );
    expect(find.text('可随时更改'), findsNothing);
    for (final expanded in [true, false]) {
      await tester.tap(find.text('补充说明'));
      await tester.pumpAndSettle();
      expect(find.text('可随时更改'), expanded ? findsOneWidget : findsNothing);
    }
    final copy = find.byTooltip('复制消息').last;
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(clipboard.single, '打开设置\n    ↓\n选择主题\n\n补充说明\n**可随时更改**');
    await tester.longPress(copy);
    await tester.pumpAndSettle();
    expect(clipboard, [isA<String>(), reply]);
    await tester.tap(
      copy,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(clipboard, [isA<String>(), reply, reply]);
  });

  Future<void> showStreamingReply(
    WidgetTester tester,
    String text, {
    bool streaming = true,
    ThemeData? theme,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: ReplyBody(
              message: ChatMessage(MessageRole.assistant, text),
              streaming: streaming,
              nextMessage: null,
              onSubmit: null,
              onCopyLink: (_) {},
              onOpenLink: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('多行推荐在流式和完成时分组显示', (tester) async {
    const body = '''~~~text
竞技对抗
  看重战术 → CS2
  喜欢生存 → PUBG
  ↓
单机剧情
  快节奏 → Titanfall 2
↓
开黑解压
  四人合作 → Deep Rock Galactic''';
    for (final live in [true, false]) {
      await showStreamingReply(
        tester,
        live ? body : '$body\n~~~',
        streaming: live,
      );
      expect(find.byType(ReadingFlow), findsOneWidget);
      expect(find.byIcon(Icons.arrow_downward_rounded), findsNWidgets(2));
      expect(find.text('喜欢生存 → PUBG', findRichText: true), findsOneWidget);
      expect(find.byType(ReplyCodeBlock), findsNothing);
    }
    expect(ReadingFlow.fromText('标题\n说明\n↓\n正文', live: false), isNull);
  });

  testWidgets('深浅主题下流程和步骤透明，普通代码保留底色', (tester) async {
    for (final theme in [ThemeData.light(), ThemeData.dark()]) {
      await showStreamingReply(
        tester,
        '''~~~text
打开设置
↓
选择主题
~~~
~~~text
① 准备材料
② 开始制作
~~~
~~~plaintext
- 需求分析
- 开发实现
~~~
~~~text
09:00 准备
10:30 发布
~~~
~~~dart
void main() {}
~~~''',
        streaming: false,
        theme: theme,
      );
      expect(find.byType(ReadingFlow), findsOneWidget);
      expect(find.byType(ReadingSteps), findsNWidgets(3));
      final panels = find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).color ==
                theme.colorScheme.surfaceContainerLow,
      );
      for (final type in [ReadingFlow, ReadingSteps]) {
        expect(
          find.ancestor(of: find.byType(type), matching: panels),
          findsNothing,
        );
      }
      expect(
        find.descendant(of: find.byType(ReplyCodeBlock), matching: panels),
        findsOneWidget,
      );
    }
  });

  testWidgets('文本步骤支持自然编号、缩进说明和无编号节点，保留普通列表与其他代码', (tester) async {
    await showStreamingReply(tester, '''1. 普通观点
2. 另一观点

- 普通清单
- 另一项目

```text
① 准备材料
  先清点数量。
  再检查质量。

② 开始制作
```
```plaintext
- 需求分析
- 开发实现
• 测试验收
```
```text
1.23
4.56
```
```text
1. 打开
- 混用标记
```
```text
25:30 错误时间
26:00 仍是文本
```
```python
1. 示例
2. 示例
```''', streaming: false);
    expect(find.byType(ReadingSteps), findsNWidgets(2));
    expect(find.byType(ReplyCodeBlock), findsNWidgets(4));
    expect(find.text('先清点数量。\n再检查质量。'), findsOneWidget);
    expect(find.text('准备材料'), findsOneWidget);
    expect(find.text('测试验收'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ReadingSteps).first,
        matching: find.text('2'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(ReadingSteps).last,
        matching: find.text('2'),
      ),
      findsNothing,
    );
  });

  testWidgets('追加编号和时间时保留已排版的步骤，未完成的标记在停止后原样显示', (tester) async {
    for (final (start, tail) in [
      ('1. 出发\n2. 到站', '3.'),
      ('9:00 出发\n10:00 到站', '11:'),
    ]) {
      final text = '```text\n$start';
      await showStreamingReply(tester, text);
      final before = tester.getTopLeft(find.text('出发'));
      await showStreamingReply(tester, '$text\n$tail');
      expect(tester.getTopLeft(find.text('出发')), before);
      await showStreamingReply(tester, '$text\n$tail', streaming: false);
      expect(
        tester.widget<ReplyCodeBlock>(find.byType(ReplyCodeBlock)).text,
        endsWith(tail),
      );
    }
  });

  testWidgets('流式流程等待下一阶段时保留已有卡片，结束后不吞掉悬空箭头', (tester) async {
    const start = '```text\n准备\n↓\n出发';
    await showStreamingReply(tester, start);
    final before = tester.getCenter(find.text('准备'));
    const pending = '$start\n    ↓';
    await showStreamingReply(tester, pending);
    expect(find.byType(ReplyCodeBlock), findsNothing);
    expect(tester.getCenter(find.text('准备')), before);
    await showStreamingReply(tester, '$pending\n到达');
    expect(find.byIcon(Icons.arrow_downward_rounded), findsNWidgets(2));
    await showStreamingReply(tester, pending, streaming: false);
    expect(
      tester.widget<ReplyCodeBlock>(find.byType(ReplyCodeBlock)).text,
      endsWith('↓'),
    );
  });

  testWidgets('流式追加的相邻组件共享卡片，已展开的说明保持原位且能独立收起', (tester) async {
    const details = '<details><summary>补充说明</summary>带上水</details>';
    const notice = '> [!NOTE]\n> 雨后路滑';
    final sections = find.byType(ReadingSection);
    final titles = find.text('补充说明');
    await showStreamingReply(tester, details);
    await tester.tap(titles);
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(titles);
    expect(find.text('带上水'), findsOneWidget);
    await showStreamingReply(tester, '$details\n\n> [!NOTE]');
    expect(tester.widget<ReadingSection>(sections).blocks, hasLength(1));
    const joined = '$details\n\n$notice\n$details';
    await showStreamingReply(tester, joined);
    expect(tester.widget<ReadingSection>(sections).blocks, hasLength(3));
    expect(tester.getTopLeft(titles.first), before);
    expect(find.text('带上水'), findsOneWidget);
    await tester.tap(titles.last);
    await tester.pumpAndSettle();
    expect(find.text('带上水'), findsNWidgets(2));
    await showStreamingReply(
      tester,
      '$joined\n\n正文\n\n$notice',
      streaming: false,
    );
    expect(
      tester.widgetList<ReadingSection>(sections).map((s) => s.blocks.length),
      [3, 1],
    );
    expect(find.text('带上水'), findsNWidgets(2));
    await tester.tap(titles.first);
    await tester.pumpAndSettle();
    expect(find.text('带上水'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final width in [320.0, 1050.0]) {
    testWidgets('带时间的流程、指标与提醒适配主题和字号 $width', (tester) async {
      final (chat, _) = await mount(
        tester,
        width: width,
        preferences: ChatPreferences(
          textScale: 1.3,
          accent: AppAccent.violet,
          theme: width < 800 ? AppTheme.dark : AppTheme.light,
        ),
        history: [
          Conversation(
            id: 'timeline',
            messages: const [
              ChatMessage(MessageRole.user, '走走'),
              ChatMessage(MessageRole.assistant, '''```text
16:00 从湖边的旧书亭沿着木栈道出发
        ↓
折返
```
```qingxu
{"type":"metrics","items":[["估计里程",12.5,"公里"],["路线难度","轻松"]]}
```
> [!WARNING]
> 地面湿滑'''),
            ],
          ),
        ],
      );
      chat.select('timeline');
      await tester.pumpAndSettle();
      final card = find.byType(ReadingSection);
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.byType(Divider)),
        findsOneWidget,
      );
      final arrow = find.byIcon(Icons.arrow_downward_rounded);
      final scheme = Theme.of(tester.element(arrow)).colorScheme;
      final center = tester.getCenter(arrow);
      expect(center.dx, closeTo(tester.getCenter(card).dx, .01));
      final top = tester
          .getRect(find.text('16:00 从湖边的旧书亭沿着木栈道出发'))
          .bottomCenter;
      final bottom = tester.getRect(find.text('折返')).topCenter;
      expect(center.dx, closeTo(top.dx, .01));
      expect(center.dx, closeTo(bottom.dx, .01));
      expect(center.dy, closeTo((top.dy + bottom.dy) / 2, .01));
      final icon = tester.widget<Icon>(
        find.byIcon(Icons.warning_amber_rounded),
      );
      expect(icon.color, scheme.primary);
      expect(find.text('地面湿滑'), findsOneWidget);
      final first = tester.getTopLeft(find.text('估计里程'));
      final second = tester.getTopLeft(find.text('路线难度'));
      if (width < 800) {
        expect(first.dy, lessThan(second.dy));
      } else {
        expect(first.dy, second.dy);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('同一会话无搜索回复可在表格复用历史图片，图库不会重复', (tester) async {
    final (chat, _) = await mount(
      tester,
      width: 1000,
      history: [
        Conversation(
          id: 'pictures',
          messages: const [
            ChatMessage(MessageRole.user, '查看图片'),
            ChatMessage(
              MessageRole.assistant,
              '![湖](image://1)',
              search: SearchResults(
                images: [SearchImage(url: 'https://example.org/lake.jpg')],
              ),
            ),
            ChatMessage(MessageRole.user, '整理成表格'),
            ChatMessage(MessageRole.assistant, '''| 名称 | 参考 |
| --- | --- |
| 景色 | ![湖](image://1) |'''),
          ],
        ),
      ],
    );
    chat.select('pictures');
    await tester.pumpAndSettle();
    expect(find.byType(SearchFigure), findsNWidgets(2));
    expect(find.byType(SearchReferences), findsOneWidget);
    expect(find.text('[图片：湖]'), findsNothing);
  });

  testWidgets('工具提示按调用位置穿插在回复中', (tester) async {
    final (chat, _) = await mount(
      tester,
      width: 1000,
      history: [
        Conversation(
          id: 'rounds',
          messages: const [
            ChatMessage(MessageRole.user, '查询'),
            ChatMessage(
              MessageRole.assistant,
              '先查一下\n\n再确认\n\n## 结论',
              extras: {
                'toolRounds': [
                  {'offset': 4, 'searches': 2, 'tools': 0},
                  {'offset': 9, 'searches': 0, 'tools': 1},
                ],
              },
            ),
          ],
        ),
      ],
    );
    chat.select('rounds');
    await tester.pumpAndSettle();
    double top(String label) =>
        tester.getTopLeft(find.text(label, findRichText: true)).dy;
    expect(top('先查一下'), lessThan(top('已搜索 2 次')));
    expect(top('已搜索 2 次'), lessThan(top('再确认')));
    expect(top('再确认'), lessThan(top('调用工具 1 次')));
    expect(top('调用工具 1 次'), lessThan(top('结论')));
  });

  testWidgets('正文、表格、裸网址和搜索引用只在点击时交给系统浏览器', (tester) async {
    final opened = browserRequests(tester);
    final (chat, _) = await mount(
      tester,
      width: 1000,
      history: [
        Conversation(
          id: 'links',
          messages: const [
            ChatMessage(MessageRole.user, '查看来源'),
            ChatMessage(
              MessageRole.assistant,
              '''[文档](https://example.org/docs?q=lake&n=1)

https://example.org/news

| 名称 | 来源 |
|---|---|
| 西湖 | [地图](https://example.org/map) |

[1]

[本地](file:///hidden)''',
              search: SearchResults(
                sources: [
                  SearchSource(title: '百科', url: 'https://example.org/lake'),
                ],
              ),
            ),
          ],
        ),
      ],
    );
    chat.select('links');
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    expect(tester.getSize(find.byType(ExpansionTile)).height, 36);
    expect(tester.widget<Text>(find.text('[1]')).style!.fontSize, lessThan(12));
    for (final label in ['文档', 'https://example.org/news', '地图', '[1]', '本地']) {
      // A table cell spans its entire column, only the glyphs are a link.
      await tester.tapAt(
        tester.getTopLeft(find.text(label)) + const Offset(8, 10),
      );
      await tester.pumpAndSettle();
    }
    expect(opened, [
      'https://example.org/docs?q=lake&n=1',
      'https://example.org/news',
      'https://example.org/map',
      'https://example.org/lake',
    ]);
    expect(find.textContaining('仅支持打开'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('内置浏览器缺失时仍可复制、返回，保留草稿和原会话', (tester) async {
    final opened = browserRequests(tester, success: false);
    final clipboard = clipboardWrites(tester);
    final (chat, _) = await mount(
      tester,
      width: 320,
      history: [
        Conversation(
          id: 'links',
          messages: const [
            ChatMessage(MessageRole.user, '看看这篇文章'),
            ChatMessage(
              MessageRole.assistant,
              '[文章](https://example.org/article)',
            ),
          ],
        ),
      ],
      preferences: const ChatPreferences(useInAppBrowser: true),
    );
    chat.select('links');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '等会儿再发');
    await tester.tap(find.text('文章'));
    await tester.pumpAndSettle();
    expect(find.text('example.org'), findsOneWidget);
    expect(find.textContaining('内置浏览器不可用'), findsOneWidget);
    expect(clipboard, isEmpty);
    expect(opened, isEmpty);
    await tester.tap(find.byTooltip('复制网页链接'));
    await tester.pumpAndSettle();
    expect(clipboard, ['https://example.org/article']);
    await tester.tap(find.byTooltip('用系统浏览器打开'));
    await tester.pumpAndSettle();
    expect(opened, ['https://example.org/article']);
    expect(find.text('无法打开系统浏览器。'), findsOneWidget);
    expect(find.text('复制链接'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(chat.selectedId, 'links');
    expect(find.text('等会儿再发'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('代码块可独立换行、复制，保留缩进和行尾空格', (tester) async {
    final clipboard = clipboardWrites(tester);
    const code = '  if (a < b && c > d) {\n    print("保持代码的缩进和行尾空格");  \n  }  ';
    const reply = '正文含有 `行内代码`\n\n~~~dart example\n$code\n~~~';
    final (chat, _) = await mount(
      tester,
      width: 320,
      preferences: const ChatPreferences(textScale: 1.3),
      history: [
        Conversation(
          id: 'code',
          messages: const [
            ChatMessage(MessageRole.user, '示例'),
            ChatMessage(MessageRole.assistant, reply),
          ],
        ),
      ],
    );
    chat.select('code');
    await tester.pumpAndSettle();
    expect(find.text('dart'), findsOneWidget);
    expect(find.byTooltip('复制代码'), findsOneWidget);
    final before = tester.getSize(find.text(code));
    await tester.tap(find.byTooltip('自动换行'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text(code)).height, greaterThan(before.height));
    expect(find.byTooltip('取消自动换行'), findsOneWidget);
    await tester.tap(find.byTooltip('复制代码'));
    await tester.pumpAndSettle();
    expect(clipboard, [code]);
    expect(find.text('已复制代码'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('复制消息').last);
    await tester.tap(find.byTooltip('复制消息').last);
    await tester.pumpAndSettle();
    expect(clipboard, [code, reply]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('离线流程示例分批出现，步骤和指标不会暴露 JSON', (tester) async {
    final (chat, _) = await mount(tester);
    expect(chat.send('流程示例'), isTrue);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(chat.partialReply, contains('qingxu'));
    expect(find.textContaining('"type"', findRichText: true), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(chat.busy, isFalse);
    expect(find.text('整理旅行相册'), findsOneWidget);
    expect(find.text('已整理'), findsOneWidget);
    expect(find.byType(ReadingSteps), findsOneWidget);
    expect(find.text('挑出代表画面'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('相似的照片怎么选？'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  Future<void> showSample(WidgetTester tester, ChatController chat) async {
    expect(chat.send('阅读示例'), isTrue);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 350));
    expect(chat.partialReply, contains('qingxu'));
    expect(find.textContaining('qingxu', findRichText: true), findsNothing);
    expect(find.textContaining('"type"', findRichText: true), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(chat.busy, isFalse);
    expect(find.byType(ReadingTable), findsNWidgets(2));
    expect(find.text('湖畔木桥散步路线'), findsOneWidget);
    expect(find.byType(ReadingSteps), findsOneWidget);
    expect(find.text('16:20'), findsOneWidget);
    expect(find.text('木桥看芦苇'), findsOneWidget);
    expect(find.text('给回程留点天光'), findsOneWidget);
    expect(find.text('提交选择'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  testWidgets('窄屏问卷可跳过，已选内容不会混入自由输入', (tester) async {
    final (chat, store) = await mount(tester, width: 320);
    await showSample(tester, chat);
    await tester.ensureVisible(find.text('下午'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下午'));
    await tester.pumpAndSettle();
    expect(store.history.single.messages, hasLength(2));
    await tester.enterText(find.byType(TextField), '换个话题');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('发送'));
    await tester.pump();
    expect(store.history.single.messages.last.text, '换个话题');
    expect(store.history.single.messages.last.answer, isNull);
    expect(find.text('未提交'), findsOneWidget);
    chat.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('提交选择只发送原题号和答案，每题一行', (tester) async {
    final (chat, store) = await mount(tester);
    await showSample(tester, chat);
    await tester.ensureVisible(find.text('可只选一部分，也可以直接发消息'));
    await tester.pumpAndSettle();
    for (final label in ['下午', '看日落', '拍照', '提交选择']) {
      await tester.tap(find.text(label));
      await tester.pump();
    }
    expect(store.history.single.messages.last.text, '1. 下午\n2. 拍照、看日落');
    chat.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('可只提交一组多选，保留草稿和已提交的选项', (tester) async {
    final (chat, store) = await mount(tester);
    await showSample(tester, chat);
    await tester.enterText(find.byType(TextField), '稍后继续写');
    await tester.ensureVisible(find.text('可只选一部分，也可以直接发消息'));
    await tester.pumpAndSettle();
    for (final label in ['下午', '清晨', '清晨', '看日落', '拍照']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('提交选择'));
    await tester.pump();
    final sent = store.history.single.messages.last;
    expect(sent.text, '2. 拍照、看日落');
    expect(sent.answer!.selections, [
      <int>[],
      [0, 2],
    ]);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '稍后继续写',
    );
    expect(find.text('已提交'), findsOneWidget);
    expect(find.text('提交选择'), findsNothing);
    chat.stop();
    await tester.pumpAndSettle();
    chat.select(null);
    await tester.pumpAndSettle();
    chat.select(store.history.single.id);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_box_rounded), findsNWidgets(2));
    expect(find.text('已提交'), findsOneWidget);
  });

  testWidgets('800 像素断点与中文组词期间的 Ctrl + Enter', (tester) async {
    final (chat, store) = await mount(tester, width: 799);
    expect(find.text('本地对话'), findsNothing);
    tester.view.physicalSize = const Size(800, 640);
    await tester.pumpAndSettle();
    expect(find.text('本地对话'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '测试');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '测试',
        composing: TextRange(start: 0, end: 2),
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(store.history, isEmpty);
    await tester.enterText(find.byType(TextField), '测试完成');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(store.history.single.messages.single.text, '测试完成');
    chat.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('小地球从未配置进入设置，保存后默认开启，跟随主题并保留草稿', (tester) async {
    final (chat, store) = await mount(tester, width: 320);
    await chat.saveSettings(
      chat.settings.copyWith(baseUrl: 'https://model.invalid/v1'),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '草稿');
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(30, 180));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('配置联网搜索'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'fixture');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(store.settings.canSearch, isTrue);
    expect(find.text('草稿'), findsOneWidget);
    final globe = find.byIcon(Icons.language_rounded);
    Color? color() => IconTheme.of(tester.element(globe)).color;
    final initial = color();
    expect(initial, Theme.of(tester.element(globe)).colorScheme.primary);
    tester.view.physicalSize = const Size(800, 760);
    await chat.saveSettings(
      chat.settings.copyWith(
        preferences: const ChatPreferences(
          accent: AppAccent.violet,
          theme: AppTheme.dark,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(color(), isNot(initial));
    expect(color(), Theme.of(tester.element(globe)).colorScheme.primary);
    await tester.longPress(globe);
    await tester.pumpAndSettle();
    expect(find.text('图片搜索'), findsOneWidget);
    await tester.tap(find.text('图片搜索'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(store.settings.canSearch, isTrue);
    expect(store.settings.canSearchImages, isFalse);
    expect(find.text('草稿'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭联网搜索'));
    await tester.pumpAndSettle();
    expect(store.settings.searchEnabled, isFalse);
    expect(
      color(),
      Theme.of(tester.element(globe)).colorScheme.onSurfaceVariant,
    );
    store.failSettingsWrite = true;
    await tester.tap(find.byTooltip('开启联网搜索'));
    await tester.pumpAndSettle();
    expect(chat.settings.canSearch, isFalse);
    expect(find.text('未能保存联网搜索设置，请重试。'), findsOneWidget);
    expect(find.text('草稿'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('对话中开启搜索无需确认，从设置清除搜索密钥不提示缓存', (tester) async {
    final (chat, store) = await mount(tester, width: 1000, history: examples());
    await chat.saveSettings(
      chat.settings.copyWith(
        baseUrl: 'https://model.invalid/v1',
        tavilyApiKey: 'fixture',
        searchEnabled: false,
      ),
    );
    chat.select('b');
    await tester.pumpAndSettle();
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('开启联网搜索'));
    expect(store.settings.canSearchImages, isTrue);
    expect(find.byIcon(Icons.image_rounded), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tap(find.text('设置'));
    await tap(find.text('搜索工具'));
    await tap(find.text('图片搜索'));
    await tap(find.text('保存'));
    expect(store.settings.canSearch, isTrue);
    expect(store.settings.canSearchImages, isFalse);
    expect(find.text('Tavily · 仅网页'), findsOneWidget);
    await tap(find.text('搜索工具'));
    await tap(find.text('清除密钥'));
    await tap(find.text('保存'));
    expect(find.textContaining('上下文缓存'), findsNothing);
    expect(store.settings.hasSearchKey, isFalse);
    expect(store.history, hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索跟随原会话，重试停止或失败保留原来源，关闭后重新生成无搜索版本', (tester) async {
    final search = _DelayedSearch();
    final store = _MemoryStore()
      ..settings = const ApiSettings(
        model: 'example',
        tavilyApiKey: 'fixture',
        autoLoadSearchImages: true,
      );
    final chat = ChatController(
      store,
      ChatEngine(_Model(), const [], search: search),
    );
    addTearDown(chat.dispose);
    await chat.load();
    await tester.pumpWidget(QingxuApp(chat: chat));
    chat.send('西湖');
    await tester.pump();
    expect(find.text('正在联网搜索…'), findsOneWidget);
    final id = chat.selectedId!;
    chat.select(null);
    await tester.pumpAndSettle();
    expect(chat.searching, isFalse);
    expect(chat.searchResults, isNull);
    await tester.pump(const Duration(seconds: 1));
    chat.select(id);
    await tester.pumpAndSettle();
    final original = chat.selected!.messages.last;
    expect(original.search!.sources.single.title, '西湖');
    expect(chat.autoLoadImagesFor(original.search), isFalse);
    for (final stop in [true, false]) {
      search.fail = !stop;
      chat.retry();
      await tester.pump();
      expect(chat.searching, isTrue);
      if (stop) chat.stop();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(chat.responseError, stop ? isNull : '搜索失败');
      expect(chat.selected!.messages.last, same(original));
      expect(store.history.single.messages.last, same(original));
    }
    await tester.tap(find.byTooltip('关闭联网搜索'));
    await tester.pumpAndSettle();
    expect(find.textContaining('上下文缓存'), findsOneWidget);
    await tester.tap(find.text('保持开启'));
    await tester.pumpAndSettle();
    expect(store.settings.canSearch, isTrue);
    await tester.tap(find.byTooltip('关闭联网搜索'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认关闭'));
    await tester.pumpAndSettle();
    expect(store.settings.canSearch, isFalse);
    chat.retry();
    await tester.pumpAndSettle();
    final latest = chat.selected!.messages.last;
    expect(latest.versions.first.search, same(original.search));
    expect(latest.search, isNull);
    expect(search.calls, 3);
  });

  testWidgets('只搜索网页时，即使曾允许自动加载也不请求或自动加载图片', (tester) async {
    final search = _DelayedSearch();
    final store = _MemoryStore()
      ..settings = const ApiSettings(
        model: 'example',
        tavilyApiKey: 'fixture',
        imageSearchEnabled: false,
        autoLoadSearchImages: true,
      );
    final chat = ChatController(
      store,
      ChatEngine(_Model(), const [], search: search),
    );
    addTearDown(chat.dispose);
    await chat.load();
    await tester.pumpWidget(QingxuApp(chat: chat));
    expect(find.byIcon(Icons.image_rounded), findsNothing);
    chat.send('西湖');
    await tester.pumpAndSettle();
    final results = chat.selected!.messages.last.search!;
    expect(search.requestedImages, isFalse);
    expect(results.sources.single.title, '西湖');
    expect(chat.autoLoadImagesFor(results), isFalse);
  });

  testWidgets('新回复默认自动加载配图，重新打开或停止流式生成后只保留引用', (tester) async {
    final store = _MemoryStore()
      ..settings = const ApiSettings(model: 'example', tavilyApiKey: 'fixture');
    final chat = ChatController(
      store,
      ChatEngine(_RetryModel(), const [], search: _DelayedSearch()),
    );
    addTearDown(chat.dispose);
    await chat.load();
    await tester.pumpWidget(QingxuApp(chat: chat));
    chat.send('西湖');
    await tester.pumpAndSettle();
    final id = chat.selectedId;
    final first = chat.selected!.messages.last.search!;
    expect(chat.autoLoadImagesFor(first), isTrue);
    chat.select(null);
    chat.select(id);
    expect(chat.autoLoadImagesFor(first), isFalse);
    chat.send('断桥');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(chat.searchResults!.sources.single.title, '断桥');
    expect(chat.partialReply, '重新生成中');
    chat.stop();
    await tester.pumpAndSettle();
    final partial = store.history.single.messages.last;
    expect(partial.interrupted, isTrue);
    expect(partial.text, '重新生成中');
    expect(partial.search!.sources.single.title, '断桥');
    expect(chat.autoLoadImagesFor(partial.search), isFalse);
  });

  testWidgets('重新生成被停止或失败时原问卷仍可提交', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final store = _MemoryStore()
      ..settings = const ApiSettings(
        baseUrl: ApiSettings.demoUrl,
        model: 'mock',
      );
    final chat = ChatController(store, ChatEngine(_RetryModel(), const []));
    addTearDown(chat.dispose);
    await chat.load();
    await tester.pumpWidget(QingxuApp(chat: chat));
    expect(chat.send('阅读示例'), isTrue);
    await tester.pumpAndSettle();
    final original = store.history.single.messages.last;
    for (final stop in [true, false]) {
      await tester.tap(find.byTooltip('重新生成'));
      await tester.pump();
      expect(chat.partialReply, '重新生成中');
      if (stop) chat.stop();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(chat.selected!.messages.last, same(original));
      expect(store.history.single.messages.last, same(original));
      expect(find.text('提交选择'), findsOneWidget);
      expect(chat.responseError, stop ? isNull : isNotNull);
    }
    await tester.tap(find.text('步行'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('提交选择'));
    await tester.pump();
    expect(store.history.single.messages.last.text, '1. 步行');
    chat.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('手机和桌面预览支持离线聊天', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final (size, preview) in [
      (const Size(390, 844), phoneChatPreview),
      (const Size(1100, 760), desktopChatPreview),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(preview());
      await tester.pumpAndSettle();
      expect(find.byType(ReplyBody), findsOneWidget);
      expect(
        find.text('本地对话'),
        size.width >= 800 ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    }
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpWidget(phoneChatPreview());
    await tester.pumpAndSettle();
    tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('新建对话'));
    await tester.pumpAndSettle();
    expect(find.byType(ReplyBody), findsNothing);
    await tester.enterText(find.byType(TextField), '你好');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('发送'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.byTooltip('停止生成'));
    await tester.pumpAndSettle();
    expect(find.byType(ReplyBody), findsOneWidget);
    expect(find.text('回复未完成'), findsOneWidget);
  });

  Widget streamed(String text, {bool live = true, bool reduced = false}) =>
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: Scaffold(
            body: SingleChildScrollView(
              child: ReplyBody(
                message: ChatMessage(MessageRole.assistant, text),
                streaming: live,
                nextMessage: null,
                onSubmit: null,
                onCopyLink: (_) {},
                onOpenLink: (_) {},
              ),
            ),
          ),
        ),
      );

  testWidgets('流式标题和加粗先排版再淡入，完成时立即显示全文', (tester) async {
    const prefix = '## 提醒\n\n请**保';
    await tester.pumpWidget(streamed(prefix));
    expect(find.text('提醒', findRichText: true), findsOneWidget);
    expect(find.byType(StreamingText), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 80));
    final live = find.descendant(
      of: find.byType(StreamingText),
      matching: find.byType(SelectableText),
    );
    final span = tester.widget<SelectableText>(live).textSpan!;
    expect(span.toPlainText(), '请保');
    expect(span.children!.last.style!.fontWeight, FontWeight.w700);
    expect(span.children!.last.style!.shadows, isNotEmpty);
    await tester.pumpWidget(streamed('$prefix存*'));
    await tester.pumpAndSettle();
    expect(find.text('请保存', findRichText: true), findsOneWidget);
    final burst = '结尾' * 100;
    final full = '$prefix存**。`文件`$burst';
    await tester.pumpWidget(streamed(full));
    await tester.pumpWidget(streamed(full, live: false));
    expect(find.text('请保存。文件$burst', findRichText: true), findsOneWidget);
    expect(find.byType(StreamingText), findsNothing);
  });

  testWidgets('减少动画时仍实时渲染链接、表格和代码，未完成的地址不可点击', (tester) async {
    const url = '[文档](https://example.org/a_(b)';
    await tester.pumpWidget(streamed(url, reduced: true));
    expect(find.text('文档', findRichText: true), findsOneWidget);
    expect(find.byType(StreamingText), findsNothing);
    TextSpan label() =>
        tester.widget<SelectableText>(find.byType(SelectableText)).textSpan!;
    expect(label().recognizer, isNull);
    await tester.pumpWidget(streamed('$url)', reduced: true));
    expect(label().recognizer, isNotNull);
    const header = '[文档](https://example.org)\n\n|项|值|\n|---|';
    await tester.pumpWidget(streamed(header, reduced: true));
    expect(find.textContaining('|项|', findRichText: true), findsNothing);
    const table = '$header---|\n|甲|乙|';
    await tester.pumpWidget(streamed(table, reduced: true));
    expect(find.byType(ReadingTable), findsOneWidget);
    await tester.pumpWidget(
      streamed('$table\n\n```dart\n**原样\n\n## 代码', reduced: true),
    );
    expect(
      tester.widget<ReplyCodeBlock>(find.byType(ReplyCodeBlock)).text,
      '**原样\n\n## 代码',
    );
    expect(find.byType(ReadingTable), findsOneWidget);
  });

  test('流式预览保留转义、代码内容和跨段引用', () {
    expect(streamingMarkdown(r'\*原样\* 和 `**'), [r'\*原样\* 和 `**`']);
    expect(streamingMarkdown('段落\n\n**重点'), ['段落', '**重点**']);
    const reference = '[文档][id]\n\n[id]: https://example.org';
    expect(streamingMarkdown(reference), [reference]);
    expect(streamingMarkdown('正文\n\n|项|值|\n|---|'), ['正文']);
    const link = '[链接](https://example.org/__a_(b))';
    expect(streamingMarkdown(link), [link]);
    expect(streamingMarkdown('**保留**\n\n```dart\n\n**'), [
      '**保留**',
      '```dart\n\n**',
    ]);
  });

  testWidgets('大段文字在两次接收之间继续逐字显示，减少动画时直接显示全文', (tester) async {
    final text = '湖边散步' * 50;
    Widget sample(bool reduced) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Scaffold(body: StreamingText(text, style: null)),
      ),
    );
    String visible() => tester
        .widget<SelectableText>(find.byType(SelectableText))
        .textSpan!
        .toPlainText();
    await tester.pumpWidget(sample(false));
    await tester.pump(const Duration(milliseconds: 60));
    final first = visible();
    await tester.pump(const Duration(milliseconds: 60));
    expect(visible(), startsWith(first));
    expect(visible().length, inExclusiveRange(first.length, text.length));
    await tester.pumpWidget(sample(true));
    expect(find.text(text), findsOneWidget);
  });

  testWidgets('断流时停住，恢复时先显示首字，大批文字快速追上', (tester) async {
    Widget sample(String text) =>
        MaterialApp(home: Scaffold(body: StreamingText(text, style: null)));
    String visible() {
      final text = tester.widget<SelectableText>(find.byType(SelectableText));
      return text.data ?? text.textSpan!.toPlainText();
    }

    await tester.pumpWidget(sample('开头'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(visible(), '开头');
    await tester.pumpWidget(sample('开头继续输出'));
    expect(visible(), '开头继');
    await tester.pump(const Duration(milliseconds: 20));
    expect(visible(), '开头继');
    await tester.pumpAndSettle();

    final burst = '开头继续输出${'文字' * 150}';
    await tester.pumpWidget(sample(burst));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(visible(), burst);

    await tester.pumpAndSettle();
  });

  testWidgets('new glyphs fade and rise without restarting earlier glyphs', (
    tester,
  ) async {
    Widget sample(String text) =>
        MaterialApp(home: Scaffold(body: StreamingText(text, style: null)));
    Shadow glyph(int index) {
      final text = tester.widget<SelectableText>(find.byType(SelectableText));
      return text.textSpan!.children![index].style!.shadows!.single;
    }

    await tester.pumpWidget(sample('甲'));
    await tester.pump(const Duration(milliseconds: 50));
    final first = glyph(0);
    expect(first.color.a, inExclusiveRange(0, 1));
    await tester.pumpWidget(sample('甲乙'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(glyph(0).color.a, greaterThan(first.color.a));
    expect(glyph(0).offset.dy, lessThan(first.offset.dy));
    expect(glyph(1).color.a, lessThan(glyph(0).color.a));
    await tester.pumpAndSettle();
    expect(find.text('甲乙'), findsOneWidget);
  });

  Future<void> addProvider(WidgetTester tester) async {
    for (final label in ['前往设置', '模型设置', '添加供应商']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
  }

  Future<void> saveProvider(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('保存设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存设置'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
  }

  for (final width in [390.0, 960.0]) {
    testWidgets('宽度 $width 有历史消息时只滚动一次展示回复开头', (tester) async {
      final (chat, _) = await mount(
        tester,
        width: width,
        preferences: ChatPreferences(reduceMotion: width == 960),
        history: [
          Conversation(
            id: 'history',
            messages: [
              const ChatMessage(MessageRole.user, '开头'),
              ChatMessage(MessageRole.assistant, '旧消息' * 600),
            ],
          ),
        ],
      );
      chat.select('history');
      await tester.pumpAndSettle();
      final list = find.byType(ListView);
      final scroll = tester.widget<ListView>(list).controller!.position;
      expect(scroll.maxScrollExtent, greaterThan(100));
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      final start = scroll.pixels;
      expect(chat.send('继续'), isTrue);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(chat.partialReply, isNotEmpty);
      final reading = scroll.pixels;
      expect(reading, greaterThan(start));
      expect(
        tester.getTopLeft(find.text('继续').last).dy - tester.getTopLeft(list).dy,
        inInclusiveRange(0, 48),
      );
      expect(
        tester.getTopLeft(find.byType(ReplyBody).last).dy,
        lessThan(tester.getBottomLeft(list).dy),
      );
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(scroll.pixels, reading);
      chat.stop();
      await tester.pumpAndSettle();

      scroll.jumpTo(100);
      await tester.pumpAndSettle();
      expect(chat.send('再继续'), isTrue);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(chat.partialReply, isNotEmpty);
      expect(scroll.pixels, 100);
      chat.stop();
      await tester.pumpAndSettle();
    });
  }

  testWidgets('生成过程中切换会话后恢复原阅读位置', (tester) async {
    final (chat, _) = await mount(tester);
    expect(chat.send('长消息' * 300), isTrue);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final original = chat.selectedId;
    ScrollPosition position() =>
        tester.widget<ListView>(find.byType(ListView)).controller!.position;
    position().jumpTo(280);
    await tester.pump();
    chat.select(null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    chat.select(original);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(chat.generatingHere, isTrue);
    expect(position().pixels, 280);
    chat.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('标题生成时在顶部和侧栏提示，完成后移除', (tester) async {
    final model = _Model()..title = Completer<ModelReply>();
    final (chat, _) = await mount(tester, width: 1000, model: model);
    await chat.saveSettings(
      chat.settings.copyWith(
        profiles: const [
          ApiProfile(
            name: '标题',
            model: 'title',
            baseUrl: 'https://small.invalid/v1',
            apiKey: '',
            titleModel: true,
          ),
        ],
      ),
    );
    expect(chat.send('帮我规划行程'), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip('正在生成标题'), findsNWidgets(2));
    model.title!.complete(const ModelReply('旅行计划', []));
    await tester.pumpAndSettle();
    expect(find.byTooltip('正在生成标题'), findsNothing);
    expect(find.text('旅行计划'), findsNWidgets(2));
  });

  testWidgets('短回复结束后不留占位，回到底部和分支都能定位到末条消息', (tester) async {
    final (chat, _) = await mount(tester, model: _Model());
    expect(chat.send('长消息' * 300), isTrue);
    await tester.pumpAndSettle();
    final list = find.byType(ListView);
    ScrollPosition position() =>
        tester.widget<ListView>(list).controller!.position;
    position().jumpTo(0);
    await tester.pumpAndSettle();
    final button = find.byTooltip('回到底部');
    expect(button, findsNothing);
    await tester.drag(list, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(tester.getCenter(button).dx, greaterThan(300));
    await tester.drag(list, const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    await tester.drag(list, const Offset(0, -100));
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(position().extentAfter, 0);
    expect(find.byTooltip('回到底部'), findsNothing);
    final bottom = position().pixels;
    await tester.drag(list, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(position().pixels, bottom);
    final branch = find.byTooltip('从这里创建分支').last;
    expect(
      tester.getBottomLeft(list).dy - tester.getBottomLeft(branch).dy,
      lessThan(90),
    );
    final original = chat.selectedId;
    await tester.tap(branch);
    await tester.pumpAndSettle();
    expect(chat.selectedId, isNot(original));
    expect(position().pixels, greaterThan(0));
    expect(position().extentAfter, 0);
  });

  testWidgets('连续发送长消息，手动滚动可中断第二次定位', (tester) async {
    final (chat, _) = await mount(tester);
    // The prompt must still overflow after the temporary reply space collapses.
    expect(chat.send('第一条' * 200), isTrue);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    chat.stop();
    await tester.pumpAndSettle();
    final list = find.byType(ListView);
    final scroll = tester.widget<ListView>(list).controller!.position;
    final first = scroll.pixels;
    expect(first, greaterThan(0));
    expect(chat.send('第二条' * 100), isTrue);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(scroll.pixels, greaterThan(first));
    scroll.jumpTo(first);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(scroll.pixels, first);
    chat.stop();
    await tester.pumpAndSettle();
  });

  testWidgets('首条长消息只保留末尾，回复开头保持在上方', (tester) async {
    final (chat, _) = await mount(tester);
    expect(chat.send('长消息' * 300), isTrue);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final list = find.byType(ListView);
    final rect = tester.getRect(list);
    final top = tester.getTopLeft(find.byType(ReplyBody)).dy;
    expect(top - rect.top, closeTo(rect.height * .25 + 16, 2));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.getTopLeft(find.byType(ReplyBody)).dy, top);
    chat.stop();
    await tester.pumpAndSettle();
  });

  testWidgets(
    'offline stream preserves the reading position and can be stopped',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 520);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = _MemoryStore();
      final chat = ChatController(
        store,
        ChatEngine(const OpenAiChatClient(), const []),
      );
      addTearDown(chat.dispose);
      await chat.load();
      await tester.pumpWidget(QingxuApp(chat: chat));
      await addProvider(tester);
      await tester.tap(find.text('填入离线测试地址（无需密钥）'));
      await tester.pump();
      await saveProvider(tester);
      expect(store.settings.baseUrl, ApiSettings.demoUrl);
      expect(chat.send('任意内容'), isTrue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final bubble = find.descendant(
        of: find.byType(ListView),
        matching: find.text('任意内容'),
      );
      final top = tester.getTopLeft(bubble);
      // Advance the display clock as well as the model's delivery timers.
      for (var i = 0; i < 200; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(tester.getTopLeft(bubble), top);
      final list = find.byType(ListView);
      final scroll = tester
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position;
      expect(scroll.maxScrollExtent, greaterThan(100));
      scroll.jumpTo(100);
      await tester.pump();
      final before = chat.partialReply;
      await tester.pump(const Duration(seconds: 2));
      expect(chat.partialReply.length, greaterThan(before.length));
      expect(scroll.pixels, 100);
      final received = chat.partialReply;
      await tester.tap(find.byTooltip('停止生成'));
      await tester.pumpAndSettle();
      expect(store.history.single.messages.last.text, received);
      expect(store.history.single.messages.last.interrupted, isTrue);
      expect(scroll.pixels, 100);
      await chat.saveSettings(
        chat.settings.copyWith(
          preferences: const ChatPreferences(reduceMotion: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .state<ScrollableState>(
              find
                  .descendant(of: list, matching: find.byType(Scrollable))
                  .first,
            )
            .position
            .pixels,
        100,
      );
      chat.retry();
      await tester.pump();
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(store.history.single.messages.last.interrupted, isFalse);
      expect(store.history.single.messages.last.text, startsWith(received));
    },
  );

  testWidgets('configures an API and chats in the narrow layout', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 850);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final store = _MemoryStore();
    final chat = ChatController(store, ChatEngine(_Model(), const []));
    addTearDown(chat.dispose);
    await chat.load();
    await tester.pumpWidget(QingxuApp(chat: chat));
    await tester.pumpAndSettle();

    await addProvider(tester);
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(1), 'http://127.0.0.1:8000/v1');
    await tester.enterText(fields.last, 'mock');
    await saveProvider(tester);
    expect(store.settings.model, 'mock');

    await tester.enterText(find.byType(TextField), '你好');
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '你好',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(store.history.single.messages.map((message) => message.text), [
      '你好',
      '**你好！**',
    ]);
    expect(find.byType(ReplyBody), findsOneWidget);
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(1100, 850);
    await tester.pumpAndSettle();
    expect(find.text('本地对话'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _Sync extends ChangeNotifier implements SyncController {
  @override
  SyncConfig config = const SyncConfig(
    enabled: true,
    url: 'https://dav.example.invalid',
    username: 'demo',
    secret: 'example',
  );
  int pulls = 0, pushes = 0, tests = 0;
  @override
  bool get busy => false;
  @override
  String status = '准备就绪';
  @override
  int get pending => 1;
  @override
  DateTime? get lastPush => null;
  @override
  DateTime? get lastPull => null;
  @override
  List<String> get records => const [];
  @override
  Map<String, int> get devices => const {};
  @override
  String get deviceId => 'local';
  @override
  Future<bool> pull() async {
    pulls++;
    status = '已拉取';
    notifyListeners();
    return true;
  }

  @override
  Future<bool> push() async {
    pushes++;
    return true;
  }

  @override
  Future<bool> testConnection(SyncConfig value) async {
    tests++;
    return true;
  }

  @override
  Future<bool> save(SyncConfig value) async {
    config = value;
    notifyListeners();
    return true;
  }

  @override
  Future<void> start(ChatController chat) async {}
  @override
  void changed({bool upload = true}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestDecisionStore implements DecisionStore {
  final records = <DecisionRecord>[];

  @override
  Future<void> save(DecisionDraft draft, DecisionOutcome outcome) async {
    records.insert(0, (
      summary: (
        id: records.length + 1,
        createdAt: DateTime(2026),
        mode: draft.mode,
        question: draft.question,
        photoCount: draft.photos.length,
      ),
      draft: draft,
      outcome: outcome,
    ));
  }

  @override
  Future<List<DecisionSummary>> list() async =>
      records.map((record) => record.summary).toList();

  @override
  Future<DecisionRecord?> read(int id) async =>
      records.where((record) => record.summary.id == id).firstOrNull;

  @override
  Future<void> delete(int id) async =>
      records.removeWhere((record) => record.summary.id == id);

  @override
  Future<void> clear() async => records.clear();
}

class _TestDrawingService implements DrawingService {
  final records = <Drawing>[];
  bool pause = false;

  @override
  Future<Drawing> generate(
    ApiProfile profile,
    String prompt,
    ChatCancellation cancellation, {
    String aspectRatio = '1:1',
    String quality = 'auto',
  }) async {
    if (pause) await cancellation.whenStopped;
    cancellation.check();
    final record = Drawing(
      id: 'test',
      prompt: prompt,
      createdAt: DateTime(2026),
      model: profile.model,
      aspectRatio: aspectRatio,
      quality: quality,
    );
    records.add(record);
    return record;
  }

  @override
  Future<List<Drawing>> history() async => List.of(records);

  @override
  Future<Uint8List> read(String id) async => base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );

  @override
  Future<void> delete(String id) async =>
      records.removeWhere((drawing) => drawing.id == id);
}

class _TestDecisionClient implements DecisionClient {
  ApiProfile? profile;

  @override
  Future<DecisionOutcome> decide(
    DecisionDraft draft,
    ApiProfile profile,
  ) async {
    this.profile = profile;
    return DecisionOutcome([
      (label: draft.labels[0], probability: .75),
      (label: draft.labels[1], probability: .25),
    ]);
  }
}

class _MemoryStore implements ChatStore {
  var settings = const ApiSettings();
  bool unsupported = false;
  List<Conversation> history = [];
  bool failHistoryWrite = false;
  bool failSettingsWrite = false;

  @override
  Future<ApiSettings> readSettings() async => settings;

  @override
  Future<List<Conversation>> readConversations() async {
    if (unsupported) throw const UnsupportedStorageVersion();
    return history;
  }

  @override
  Future<void> writeSettings(ApiSettings settings) async {
    if (failSettingsWrite) throw StateError('模拟写入失败');
    this.settings = settings;
  }

  @override
  Future<void> writeConversations(List<Conversation> conversations) async {
    if (failHistoryWrite) throw StateError('模拟写入失败');
    history = conversations;
  }
}

ModelReply? _requestSearch(
  List<ModelMessage> messages,
  List<ToolDefinition> tools,
) {
  if (messages.last.role != MessageRole.user ||
      !tools.any((tool) => tool.name == 'web_search')) {
    return null;
  }
  final query = messages.last.text.split('\n').first;
  return ModelReply('', [
    ToolCall(
      'search',
      'web_search',
      jsonEncode({
        'queries': [query],
      }),
    ),
  ]);
}

class _DelayedSearch implements WebSearchClient {
  bool fail = false;
  int calls = 0;
  bool? requestedImages;

  @override
  Future<SearchResults> search({
    required String apiKey,
    required String query,
    required ChatCancellation cancellation,
    bool includeImages = true,
  }) async {
    calls++;
    requestedImages = includeImages;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    cancellation.check();
    if (fail) throw const ChatException('搜索失败');
    return SearchResults(
      sources: [SearchSource(title: query, url: 'https://example.org')],
    );
  }
}

class _RetryModel implements ModelClient {
  var calls = 0;

  @override
  Future<ModelReply> complete({
    required ApiSettings settings,
    required List<ModelMessage> messages,
    required List<ToolDefinition> tools,
    required ChatCancellation cancellation,
    required void Function(String delta) onText,
  }) async {
    final search = _requestSearch(messages, tools);
    if (search != null) return search;
    if (++calls == 1) {
      const text = '''今天适合散步。
```qingxu
{"type":"question","questions":[{"title":"如何出行？","type":"single","options":["步行","骑车"]}]}
```''';
      onText(text);
      return const ModelReply(text, []);
    }
    onText('重新生成中');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    cancellation.check();
    throw const ChatException('请求失败');
  }
}

class _Model implements ModelClient {
  Completer<ModelReply>? title;
  String? lastPrompt;
  List<ModelMessage> lastMessages = const [];
  @override
  Future<ModelReply> complete({
    required ApiSettings settings,
    required List<ModelMessage> messages,
    required List<ToolDefinition> tools,
    required ChatCancellation cancellation,
    required void Function(String delta) onText,
  }) async {
    if (settings.model == 'title') return title!.future;
    final search = _requestSearch(messages, tools);
    if (search != null) return search;
    lastPrompt = messages.last.text;
    lastMessages = messages;
    const text = '**你好！**';
    onText(text);
    return const ModelReply(text, []);
  }
}
