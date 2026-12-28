import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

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
import 'package:qingxu/features/chat/presentation/settings_page.dart';
import 'package:qingxu/features/decision/domain/decision.dart';
import 'package:qingxu/previews/chat_preview.dart';

void main() {
  Future<void> tap(WidgetTester tester, Finder item) async {
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  Future<void> tapOutside(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
  }

  Future<_Store> mount(
    WidgetTester tester, {
    double width = 1000,
    ModelListLoader listModels = fetchProviderModels,
    DecisionModelListLoader? listDecisionModels,
    ModelCapabilityLoader? loadCapabilities,
    ApiSettings settings = const ApiSettings(),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 800);
    addTearDown(tester.view.reset);
    final store = _Store()..settings = settings;
    final chat = ChatController(
      store,
      ChatEngine(_UnusedClient(), const []),
      listModels: listModels,
      listDecisionModels: listDecisionModels,
      loadCapabilities: loadCapabilities,
    );
    addTearDown(chat.dispose);
    await chat.load();
    await tester.pumpWidget(QingxuApp(chat: chat));
    if (width < 800) {
      tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
      await tester.pumpAndSettle();
    }
    await tap(tester, find.text('设置'));
    expect(find.byType(SettingsPage), findsOneWidget);
    return store;
  }

  testWidgets('可独立选择标题模型并切回直接使用问题', (tester) async {
    final store = await mount(
      tester,
      width: 390,
      settings: const ApiSettings(
        model: 'main',
        profiles: [
          ApiProfile(
            name: '小模型',
            baseUrl: 'https://small.invalid/v1',
            model: 'title-8b',
            apiKey: '',
          ),
        ],
      ),
    );
    await tap(tester, find.text('对话设置'));
    await tap(tester, find.text('自动命名标题模型'));
    await tap(tester, find.text('title-8b'));
    expect(store.settings.titleProfile?.model, 'title-8b');
    expect(store.settings.model, 'main');
    await tap(tester, find.text('自动命名标题模型'));
    await tap(tester, find.text('直接使用用户问题'));
    expect(store.settings.titleProfile, isNull);
  });

  testWidgets('关于展示项目介绍和 GitHub 入口', (tester) async {
    await mount(tester, width: 360);
    await tap(tester, find.text('关于'));
    expect(find.text('轻叙 · Qingxu'), findsOneWidget);
    expect(find.textContaining('WebDAV 云同步'), findsOneWidget);
    expect(find.text('在 GitHub 查看'), findsOneWidget);
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    MethodCall? request;
    messenger.setMockMethodCallHandler(channel, (call) async {
      request = call;
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tap(tester, find.text('在 GitHub 查看'));
    expect(request?.arguments['url'], 'https://github.com/jedzqer/qingxu');
    expect(request?.arguments['useWebView'], isFalse);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('通过统一入口添加画图模型，选择后才在对话中启用，切回对话类型后自动关闭工具', (tester) async {
    final store = await mount(tester, width: 390);
    await tap(tester, find.text('模型设置'));
    expect(find.text('添加画图模型'), findsNothing);
    await tap(tester, find.text('添加供应商'));
    await tap(tester, find.byType(DropdownButton<ModelKind>));
    await tap(tester, find.text('画图模型').last);
    await tester.enterText(find.byType(TextFormField).last, 'art-test');
    await tap(tester, find.text('保存设置'));
    expect(store.settings.profiles.single.canDraw, isTrue);
    expect(store.settings.hasChatModels, isFalse);
    expect(store.settings.hasDecisionModels, isFalse);
    expect(store.settings.isConfigured, isFalse);
    expect(store.settings.drawingEnabled, isFalse);
    await back(tester);
    await tap(tester, find.text('对话画图工具'));
    await tap(tester, find.text('art-test'));
    expect(store.settings.drawingProfile?.model, 'art-test');
    await tap(tester, find.text('对话画图工具'));
    await tap(tester, find.text('关闭画图工具'));
    expect(store.settings.drawingEnabled, isFalse);
    await tap(tester, find.text('对话画图工具'));
    await tap(tester, find.text('art-test'));
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('art-test'));
    await tap(tester, find.byTooltip('添加模型'));
    await tap(tester, find.text('art-test'));
    await tap(tester, find.byType(DropdownButtonFormField<ModelKind>));
    await tap(tester, find.text('对话模型').last);
    await tap(tester, find.text('保存设置'));
    expect(store.settings.model, 'art-test');
    expect(store.settings.drawingEnabled, isFalse);
    expect(store.settings.hasDrawingModels, isFalse);
    await tap(tester, find.text('art-test'));
    await tap(tester, find.byTooltip('添加模型'));
    await tap(tester, find.text('art-test'));
    await tap(tester, find.byType(DropdownButtonFormField<ModelKind>));
    await tap(tester, find.text('画图模型').last);
    await tap(tester, find.text('保存设置'));
    expect(store.settings.hasChatModels, isFalse);
    expect(store.settings.hasDrawingModels, isTrue);
    expect(store.settings.isConfigured, isFalse);
    expect(store.settings.drawingEnabled, isFalse);
  });

  testWidgets('同一供应商可手动添加对话模型，再从统一列表批量添加画图模型', (tester) async {
    final store = await mount(
      tester,
      listModels: (_, _) async => const {
        'art-one': ModelCapabilities(),
        'art-two': ModelCapabilities(),
      },
    );
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('添加供应商'));
    await tester.enterText(find.byType(TextFormField).last, 'chat-one');
    await tap(tester, find.byTooltip('添加模型'));
    await tap(tester, find.byType(DropdownButton<ModelKind>).first);
    await tap(tester, find.text('画图模型').last);
    await tap(tester, find.text('获取模型列表'));
    await tap(tester, find.text('全选当前结果'));
    await tap(tester, find.text('添加所选（2）'));
    await tap(tester, find.text('保存设置'));
    expect(store.settings.model, 'chat-one');
    expect(
      store.settings.profiles.where((p) => p.canDraw).map((p) => p.model),
      unorderedEquals(['art-one', 'art-two']),
    );
  });

  testWidgets('决策页无可用模型时可直接添加，保存后可切换', (tester) async {
    final store = await mount(tester);
    await tap(tester, find.text('模型设置'));
    expect(find.text('添加决策模型'), findsNothing);
    await back(tester);
    await back(tester);
    await tap(tester, find.text('决策模型'));
    await tap(tester, find.text('添加决策模型'));
    await back(tester);
    expect(find.text('保存供应商设置？'), findsNothing);
    await tap(tester, find.text('添加决策模型'));
    final key = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.obscureText,
    );
    await tester.ensureVisible(key);
    await tester.enterText(key, 'fixture');
    await tap(tester, find.text('保存设置'));
    expect(store.settings.model, isEmpty);
    expect(store.settings.profiles.single.kind, ModelKind.decision);
    expect(store.settings.profiles.single.model, defaultDecisionModel);
    expect(find.text('添加决策模型'), findsNothing);
    await back(tester);
    await tap(tester, find.byTooltip('选择对话模型'));
    expect(find.text('暂无可用模型'), findsOneWidget);
    await tap(tester, find.text('取消'));
    await tap(tester, find.text('决策模型'));
    expect(find.text(defaultDecisionModel), findsOneWidget);
    await tap(tester, find.text(defaultDecisionModel));
    expect(find.text('选择决策模型'), findsOneWidget);
  });

  testWidgets('无需先填密钥即可查询决策模型目录，保存后保留模型类型和图片能力', (tester) async {
    var calls = 0;
    final store = await mount(
      tester,
      listDecisionModels: (_) async {
        calls++;
        return const {
          'example/text': ModelCapabilities(decisionImageInput: false),
          'example/image': ModelCapabilities(decisionImageInput: true),
        };
      },
    );
    await back(tester);
    await tap(tester, find.text('决策模型'));
    await tap(tester, find.text('添加决策模型'));
    await tap(tester, find.text('在线获取决策模型'));
    expect(calls, 1);
    expect(find.text('OpenRouter 决策模型目录'), findsOneWidget);
    expect(find.text('不支持图片输入'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '搜索模型 ID'), 'text');
    await tester.pumpAndSettle();
    expect(find.text('example/image'), findsNothing);
    await tap(tester, find.widgetWithText(CheckboxListTile, 'example/text'));
    await tap(tester, find.text('添加所选（1）'));
    expect(store.settings.profiles, isEmpty);
    final key = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.obscureText,
    );
    await tester.ensureVisible(key);
    await tester.enterText(key, 'fixture');
    await tap(tester, find.text('保存设置'));
    final profile = store.settings.profiles.singleWhere(
      (profile) => profile.model == 'example/text',
    );
    expect(profile.canDecide, isTrue);
    expect(profile.capabilities.decisionImageInput, isFalse);
    await tap(tester, find.byTooltip('模型设置'));
    await tap(tester, find.text(profile.name));
    await tester.scrollUntilVisible(
      find.text(profile.model),
      180,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('不支持图片输入'), findsOneWidget);
    await tap(tester, find.text(profile.model));
    expect(find.text('不支持图片输入'), findsOneWidget);
    expect(calls, 1);
  });

  testWidgets('编辑已有供应商只切换新模型类型也保护草稿，恢复原值后直接退出', (tester) async {
    final store = await mount(
      tester,
      width: 390,
      settings: const ApiSettings(model: 'sample'),
    );
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('sample'));
    expect(find.text('编辑供应商'), findsOneWidget);
    final selector = find.byType(DropdownButton<ModelKind>);
    await tap(tester, selector);
    await tap(tester, find.text('画图模型').last);
    await tap(tester, find.byType(BackButton));
    expect(find.text('保存供应商设置？'), findsOneWidget);
    await tap(tester, find.text('继续编辑'));
    expect(
      tester.widget<DropdownButton<ModelKind>>(selector).value,
      ModelKind.drawing,
    );
    await back(tester);
    await tap(tester, find.text('保存并返回'));
    expect(find.text('请输入画图模型 ID 或从列表中添加模型。'), findsOneWidget);
    await tap(tester, selector);
    await tap(tester, find.text('对话模型').last);
    await back(tester);
    expect(find.text('保存供应商设置？'), findsNothing);
    expect(find.text('添加供应商'), findsOneWidget);
    expect(store.settings.model, 'sample');
  });

  testWidgets('编辑已有供应商的名称和模型类型，返回时可以放弃或保存', (tester) async {
    final store = await mount(
      tester,
      settings: const ApiSettings(model: 'sample'),
    );
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('sample'));
    await tester.enterText(find.byType(TextFormField).first, '临时名称');
    await tester.pumpAndSettle();
    await back(tester);
    await tap(tester, find.text('放弃更改'));
    expect(find.text('临时名称'), findsNothing);
    await tap(tester, find.text('sample'));
    await tap(tester, find.byTooltip('添加模型'));
    await tap(tester, find.text('sample'));
    await tap(tester, find.byType(DropdownButtonFormField<ModelKind>));
    await tap(tester, find.text('画图模型').last);
    await back(tester);
    await tap(tester, find.text('保存并返回'));
    expect(store.settings.profiles.single.canDraw, isTrue);
  });

  testWidgets('供应商返回时保留未添加的模型名，写入失败可重试，能力恢复原值不再提示', (tester) async {
    final store = await mount(tester, width: 320);
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('添加供应商'));
    await tester.enterText(find.byType(TextFormField).last, 'sample');
    await tester.pumpAndSettle();
    await back(tester);
    await tap(tester, find.text('继续编辑'));
    expect(find.text('sample'), findsOneWidget);
    await tap(tester, find.byType(BackButton));
    store.fail = true;
    await tap(tester, find.text('保存并返回'));
    expect(find.textContaining('无法保存到系统安全存储'), findsOneWidget);
    expect(find.text('sample'), findsOneWidget);
    store.fail = false;
    await back(tester);
    await tap(tester, find.text('保存并返回'));
    expect(store.settings.model, 'sample');
    await tap(tester, find.text('sample'));
    await tester.ensureVisible(find.byTooltip('添加模型'));
    await tester.pumpAndSettle();
    await tap(tester, find.text('sample'));
    await tap(tester, find.widgetWithText(FilterChip, '视觉'));
    await back(tester);
    await tap(tester, find.text('继续编辑'));
    await tap(tester, find.widgetWithText(FilterChip, '视觉'));
    await back(tester);
    expect(find.text('添加供应商'), findsOneWidget);
    expect(find.text('保存供应商设置？'), findsNothing);
  });

  testWidgets('Windows 人设 Esc 保护草稿，取消时可放弃，恢复原值直接关闭', (tester) async {
    final store = await mount(tester);
    await tap(tester, find.text('回复设置'));
    await tap(tester, find.text('人设提示词'));
    await tester.enterText(find.byType(TextFormField), '简要回答');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tap(tester, find.text('继续编辑'));
    expect(find.text('简要回答'), findsOneWidget);
    await tap(tester, find.text('取消'));
    await tap(tester, find.text('放弃更改'));
    expect(store.settings.preferences.customPrompt, isEmpty);
    await tap(tester, find.text('人设提示词'));
    await tester.enterText(find.byType(TextFormField), '临时输入');
    await tester.enterText(find.byType(TextFormField), '');
    await tester.pumpAndSettle();
    await tapOutside(tester);
    expect(find.byType(AlertDialog), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('搜索弹窗点外部可关闭，有改动才确认，继续编辑后能恢复原值', (tester) async {
    final store = await mount(tester);
    final search = find.text('搜索工具');
    await tap(tester, search);
    await tapOutside(tester);
    expect(find.byType(AlertDialog), findsNothing);
    await tap(tester, search);
    await tester.enterText(find.byType(TextFormField), 'fixture');
    await tapOutside(tester);
    expect(find.text('保存搜索设置？'), findsOneWidget);
    await tap(tester, find.text('继续编辑'));
    final field = find.byType(TextFormField);
    expect(tester.widget<TextFormField>(field).controller!.text, 'fixture');
    await tester.enterText(field, '');
    await tapOutside(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(store.settings.hasSearchKey, isFalse);
  });

  testWidgets('搜索开关恢复原值直接退出，退出时保存仍校验密钥', (tester) async {
    final store = await mount(tester);
    await tap(tester, find.text('搜索工具'));
    await tap(tester, find.text('图片搜索'));
    await back(tester);
    await tap(tester, find.text('保存并返回'));
    expect(find.text('请输入 Tavily API Key。'), findsOneWidget);
    await tap(tester, find.text('图片搜索'));
    await back(tester);
    expect(find.byType(AlertDialog), findsNothing);
    await tap(tester, find.text('搜索工具'));
    await tester.enterText(find.byType(TextFormField), 'search-placeholder');
    await tester.pumpAndSettle();
    await back(tester);
    await tap(tester, find.text('保存并返回'));
    expect(store.settings.hasSearchKey, isTrue);
  });

  testWidgets('窄屏时间感知可选每条、自定义间隔，关闭保留设置', (tester) async {
    final store = await mount(tester, width: 320);
    await tap(tester, find.text('对话设置'));
    expect(find.text('30 分钟'), findsOneWidget);
    await tap(tester, find.text('发送间隔'));
    await tap(tester, find.text('每条消息'));
    expect(store.settings.preferences.timeIntervalMinutes, 0);
    await tap(tester, find.text('发送间隔'));
    await tap(tester, find.text('自定义'));
    final editor = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(editor).focusNode.hasFocus, isTrue);
    await tester.enterText(find.byType(TextFormField), '0');
    await tap(tester, find.text('确定'));
    expect(find.text('请输入 1 到 1440 的整数'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '17');
    await tapOutside(tester);
    expect(find.text('保存发送间隔？'), findsOneWidget);
    await tap(tester, find.text('保存并返回'));
    await tap(tester, find.text('时间感知'));
    expect(store.settings.preferences.timeAwareness, isFalse);
    expect(find.text('发送间隔'), findsNothing);
    await tap(tester, find.text('时间感知'));
    expect(find.text('17 分钟'), findsOneWidget);
  });

  testWidgets('窄屏深色主题可配置搜索，修改和清除需保存才生效', (tester) async {
    final store = await mount(
      tester,
      width: 320,
      settings: const ApiSettings(
        model: 'alpha',
        apiKey: 'model-placeholder',
        preferences: ChatPreferences(theme: AppTheme.dark),
      ),
    );
    final card = find.text('搜索工具');
    final save = find.text('保存');
    final field = find.byType(TextFormField);
    await tap(tester, card);
    expect(find.textContaining('可能包含对话信息'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).obscureText,
      isTrue,
    );
    await tap(tester, save);
    expect(find.text('请输入 Tavily API Key。'), findsOneWidget);
    await tester.enterText(field, store.settings.apiKey);
    await tap(tester, save);
    expect(store.settings.hasSearchKey, isFalse);
    expect(find.textContaining('不能使用模型服务的密钥'), findsOneWidget);
    expect(field, findsOneWidget);
    await tester.enterText(field, '  search-placeholder  ');
    await tap(tester, find.text('图片搜索'));
    expect(tester.widget<Switch>(find.byType(Switch).last).onChanged, isNull);
    await tap(tester, find.text('图片搜索'));
    expect(tester.widget<Switch>(find.byType(Switch).last).value, isTrue);
    await tap(tester, find.text('自动加载新回复配图'));
    await tap(tester, find.text('启用联网搜索'));
    final images = tester.widget<Switch>(find.byType(Switch).last);
    expect(images.value, isFalse);
    expect(images.onChanged, isNull);
    store.fail = true;
    await tap(tester, save);
    expect(find.text('未能保存搜索设置，请重试。'), findsOneWidget);
    expect(store.settings.hasSearchKey, isFalse);
    store.fail = false;
    await tap(tester, save);
    expect(store.settings.tavilyApiKey, 'search-placeholder');
    expect(store.settings.imageSearchEnabled, isTrue);
    expect(store.settings.autoLoadSearchImages, isFalse);
    expect(store.settings.searchEnabled, isFalse);
    expect(find.text('Tavily · 已关闭'), findsOneWidget);
    await tap(tester, card);
    await tester.enterText(field, 'new-placeholder');
    await tap(tester, save);
    expect(store.settings.tavilyApiKey, 'new-placeholder');
    expect(store.settings.searchEnabled, isFalse);
    await tap(tester, card);
    await tap(tester, find.text('清除密钥'));
    await tap(tester, find.text('取消'));
    await tap(tester, find.text('放弃更改'));
    expect(store.settings.hasSearchKey, isTrue);
    await tap(tester, card);
    await tap(tester, find.text('清除密钥'));
    await tap(tester, save);
    expect(store.settings.hasSearchKey, isFalse);
    expect(store.settings.autoLoadSearchImages, isFalse);
    expect(store.settings.apiKey, 'model-placeholder');
    expect(find.text('Tavily · 未配置'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('填写搜索密钥后禁止向模型服务发送同一密钥', (tester) async {
    var requested = false;
    final store = await mount(
      tester,
      settings: const ApiSettings(tavilyApiKey: 'search-placeholder'),
      listModels: (_, _) async {
        requested = true;
        return {};
      },
    );
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('添加供应商'));
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(2), store.settings.tavilyApiKey);
    await tap(tester, find.text('获取模型列表'));
    expect(requested, isFalse);
    expect(find.textContaining('这是 Tavily 搜索密钥'), findsOneWidget);
    await tester.enterText(fields.last, 'alpha');
    await tap(tester, find.text('保存设置'));
    expect(store.settings.isConfigured, isFalse);
  });

  testWidgets('未配置模型时也能调整主题、字号和聊天偏好，切换主题不丢路由', (tester) async {
    final store = await mount(tester, width: 320);
    BuildContext context() => tester.element(find.byType(SettingsPage));
    expect(find.text('深色'), findsNothing);
    await tap(tester, find.text('外观设置'));
    await tap(tester, find.text('深色'));
    expect(Theme.of(context()).brightness, Brightness.dark);
    final original = Theme.of(context()).colorScheme.primary;
    await tap(tester, find.byTooltip('海蓝'));
    expect(Theme.of(context()).colorScheme.primary, isNot(original));
    await tap(tester, find.byType(Slider).first);
    expect(store.settings.preferences.textScale, greaterThan(1));
    await tap(tester, find.text('消息气泡'));
    await tap(tester, find.text('减少动画'));
    expect(MediaQuery.disableAnimationsOf(context()), isTrue);
    await tap(tester, find.text('对话设置'));
    await tap(tester, find.text('Enter 发送'));
    expect(find.textContaining('用系统默认浏览器打开'), findsOneWidget);
    await tap(tester, find.text('使用内置浏览器'));
    expect(find.textContaining('在轻叙内打开'), findsOneWidget);
    final prefs = store.settings.preferences;
    expect(prefs.useInAppBrowser, isTrue);
    expect(prefs.showBubbles, isFalse);
    expect(prefs.enterToSend, isTrue);
    expect(store.settings.isConfigured, isFalse);
    tester.view.physicalSize = const Size(800, 640);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsNothing);
  });

  testWidgets('模型配置保留回复偏好，恢复默认需确认且保留模型', (tester) async {
    final store = await mount(tester);
    await tap(tester, find.text('回复设置'));
    await tap(tester, find.text('HTML 卡片渲染'));
    expect(store.settings.preferences.renderHtmlCards, isTrue);
    await tap(tester, find.text('HTML 卡片渲染'));
    expect(store.settings.preferences.renderHtmlCards, isFalse);
    expect(find.textContaining('上下文缓存'), findsNothing);
    await tap(tester, find.byType(Slider).last);
    expect(store.settings.preferences.contextTurns, 25);
    await tap(tester, find.text('自定义温度'));
    await tap(tester, find.byType(Slider).last);
    expect(store.settings.preferences.temperature, 1);
    await tap(tester, find.text('自定义温度'));
    expect(store.settings.preferences.temperature, isNull);
    await tap(tester, find.text('人设提示词'));
    expect(find.text(ChatPreferences.defaultPersona), findsWidgets);
    await tester.enterText(find.byType(TextFormField), '  简明回答  ');
    await tap(tester, find.text('保存'));
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('添加供应商'));
    await tap(tester, find.text('填入离线测试地址（无需密钥）'));
    await tester.ensureVisible(find.text('获取模型列表'));
    await tester.pumpAndSettle();
    expect(find.text('工具调用'), findsNothing);
    expect(find.text('启用工具调用'), findsNothing);
    await tap(tester, find.text('保存设置'));
    expect(store.settings.preferences.customPrompt, '简明回答');
    expect(find.text('mock'), findsOneWidget);
    await tap(tester, find.byType(BackButton));
    await tap(tester, find.text('恢复默认偏好'));
    await tap(tester, find.text('取消'));
    expect(store.settings.preferences.contextTurns, 25);
    await tap(tester, find.text('恢复默认偏好'));
    await tap(tester, find.text('恢复默认'));
    expect(store.settings.preferences.customPrompt, isEmpty);
    expect(store.settings.preferences.contextTurns, 0);
    expect(store.settings.baseUrl, ApiSettings.demoUrl);
  });

  testWidgets('同一供应商内按模型保存视觉和思考能力，切换后仅作用于选中模型', (tester) async {
    final store = await mount(tester, width: 320);
    await tap(tester, find.text('模型设置'));
    expect(find.byType(TextFormField), findsNothing);
    await tap(tester, find.text('添加供应商'));
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, '服务甲');
    await tester.enterText(fields.last, 'alpha\nbeta\nalpha');
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('添加模型'));
    await tap(tester, find.text('视觉'));
    await tap(tester, find.text('beta'));
    await tap(tester, find.text('思考'));
    await tap(tester, find.text('Low'));
    await tap(tester, find.text('High'));
    await tap(tester, find.text('Max'));
    await tap(tester, find.text('保存设置'));
    expect(find.text('服务甲'), findsOneWidget);
    expect(find.text('2 个模型'), findsOneWidget);
    expect(store.settings.profiles, hasLength(2));
    expect(store.settings.model, 'alpha');
    expect(store.settings.capabilities.vision, isTrue);
    expect(store.settings.useThinking, isFalse);
    await tap(tester, find.byType(BackButton));
    await tap(tester, find.byType(BackButton));
    await tap(tester, find.text('alpha'));
    expect(find.text('服务甲'), findsOneWidget);
    expect(find.byTooltip('支持视觉'), findsOneWidget);
    expect(find.byTooltip('已启用思考'), findsOneWidget);
    await tap(tester, find.text('beta'));
    expect(store.settings.model, 'beta');
    expect(store.settings.thinkingLevels, [
      ThinkingEffort.low,
      ThinkingEffort.high,
      ThinkingEffort.max,
    ]);
    expect(store.settings.capabilities.vision, isFalse);
    expect(store.settings.useThinking, isTrue);
  });

  testWidgets('模型输入单行时不增高，批量粘贴按行或逗号去重，移除只影响指定模型', (tester) async {
    final store = await mount(tester);
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('添加供应商'));
    final field = find.byType(TextFormField).last;
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    final height = tester.getSize(field).height;
    expect(tester.widget<TextField>(find.byType(TextField).last).minLines, 1);
    await tester.enterText(field, 'mock');
    await tester.pumpAndSettle();
    expect(tester.getSize(field).height, height);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tap(tester, find.text('视觉'));
    await tester.enterText(field, 'mock, plus，text\nplus');
    await tester.pumpAndSettle();
    expect(tester.getSize(field).height, greaterThan(height));
    await tap(tester, find.byTooltip('添加模型'));
    await tap(tester, find.byTooltip('移除模型 plus'));
    await tap(tester, find.text('保存设置'));
    expect(store.settings.profiles.map((p) => p.model), ['mock', 'text']);
    expect(store.settings.profiles.first.capabilities.vision, isTrue);
    expect(store.settings.profiles.last.capabilities.vision, isFalse);
  });

  testWidgets('预设不带凭据，公开目录按需补全，支持手动调整和清空限制', (tester) async {
    var loads = 0;
    final store = await mount(
      tester,
      width: 320,
      listModels: (settings, _) async {
        expect(settings.baseUrl, 'https://api.deepseek.com/v1');
        expect(settings.apiKey, isEmpty);
        expect(settings.format, ApiFormat.chatCompletions);
        return const {'sample': ModelCapabilities(contextLength: 8000)};
      },
      loadCapabilities: (_) async {
        loads++;
        return const {
          'deepseek': {
            'sample': ModelCapabilities(
              contextLength: 12000,
              maxOutputTokens: 4096,
              reasoning: true,
            ),
            'other': ModelCapabilities(vision: true),
          },
        };
      },
    );
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('DeepSeek'));
    await tap(tester, find.text('获取模型列表'));
    await tap(tester, find.text('sample'));
    await tap(tester, find.text('添加所选（1）'));
    expect(loads, 0);
    final supplement = find.text('从 models.dev 补全能力');
    await tap(tester, supplement);
    expect(loads, 1);
    expect(find.text('启用思考'), findsOneWidget);
    expect(store.settings.profiles, isEmpty);
    await tap(tester, find.text('上下文与输出限制'));
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextFormField),
    );
    await tester.enterText(fields.at(1), '9999');
    await tapOutside(tester);
    expect(find.text('应用上下文与输出限制？'), findsOneWidget);
    await tap(tester, find.text('应用并返回'));
    expect(find.text('不能超过上下文窗口。'), findsOneWidget);
    await tester.enterText(fields.at(1), '6400');
    await tester.enterText(fields.at(2), '');
    await tap(tester, find.text('应用'));
    await tap(tester, find.text('保存设置'));
    expect(store.settings.profiles.single.name, 'DeepSeek');
    expect(find.text('DeepSeek'), findsOneWidget);
    final model = store.settings.capabilities;
    expect(model.vision, isFalse);
    expect(model.contextLength, 8000);
    expect(model.maxOutputTokens, isNull);
    expect(model.maxInputTokens, 6400);
    expect(model.reasoning, isTrue);
    expect(store.settings.useThinking, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('自定义服务直接按模型匹配，地址和密钥保持原样', (tester) async {
    const address = 'https://proxy.invalid/v1';
    var loaded = false;
    final store = await mount(
      tester,
      width: 390,
      listModels: (_, _) async => const {'sample': ModelCapabilities()},
      loadCapabilities: (_) async {
        loaded = true;
        return const {
          'extra': {'sample': ModelCapabilities(vision: true)},
        };
      },
    );
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('添加供应商'));
    await tester.enterText(find.byType(TextFormField).at(1), address);
    await tester.enterText(find.byType(TextFormField).at(2), 'fixture');
    await tap(tester, find.text('获取模型列表'));
    await tap(tester, find.text('sample'));
    await tap(tester, find.text('添加所选（1）'));
    await tap(tester, find.text('从 models.dev 补全能力'));
    expect(loaded, isTrue);
    await tap(tester, find.text('保存设置'));
    expect(store.settings.baseUrl, address);
    expect(store.settings.apiKey, 'fixture');
    expect(store.settings.capabilities.vision, isTrue);
  });

  testWidgets('同一自定义地址一次补全多个来源，未匹配的模型保持原样', (tester) async {
    final store = await mount(
      tester,
      width: 390,
      loadCapabilities: (_) async => const {
        'extra': {'alpha': ModelCapabilities(contextLength: 4096)},
        'openai': {'beta': ModelCapabilities(vision: true)},
      },
    );
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('添加供应商'));
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'https://proxy.invalid/v1',
    );
    await tester.enterText(find.byType(TextFormField).at(2), 'fixture');
    await tester.enterText(
      find.byType(TextFormField).last,
      '渠道/ALPHA:free,openai/beta,unknown',
    );
    await tap(tester, find.byTooltip('添加模型'));
    await tap(tester, find.text('从 models.dev 补全能力'));
    expect(find.text('extra · alpha'), findsOneWidget);
    await tap(tester, find.text('应用所选'));
    expect(find.textContaining('已补全 2 个模型'), findsOneWidget);
    await tap(tester, find.text('保存设置'));
    final models = {
      for (final profile in store.settings.profiles)
        profile.model: profile.capabilities,
    };
    expect(models['渠道/ALPHA:free']!.contextLength, 4096);
    expect(models['openai/beta']!.vision, isTrue);
    expect(models['unknown']!.vision, isFalse);
    expect(models['unknown']!.contextLength, isNull);
  });

  testWidgets('离线获取模型列表支持搜索、多选、保留原能力和提交前取消', (tester) async {
    final store = await mount(tester, width: 320);
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('添加供应商'));
    await tap(tester, find.text('填入离线测试地址（无需密钥）'));
    await tap(tester, find.text('获取模型列表'));
    expect(find.text('已添加'), findsOneWidget);
    await tap(tester, find.text('全选当前结果'));
    await tap(tester, find.byType(CloseButton));
    await tap(tester, find.text('放弃更改'));
    expect(find.text('模型（1）'), findsOneWidget);
    await tap(tester, find.text('获取模型列表'));
    final search = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(search, 'VISION');
    await tester.pumpAndSettle();
    await tap(tester, find.text('全选当前结果'));
    await tester.enterText(search, 'reason');
    await tester.pumpAndSettle();
    await tap(tester, find.text('mock-reasoning'));
    await tapOutside(tester);
    expect(find.text('添加所选模型？'), findsOneWidget);
    await tap(tester, find.text('添加所选'));
    expect(find.text('模型（3）'), findsOneWidget);
    expect(store.settings.profiles, isEmpty);
    await tap(tester, find.text('保存设置'));
    final models = store.settings.profiles;
    expect(models.map((p) => p.model), [
      'mock',
      'mock-vision',
      'mock-reasoning',
    ]);
    expect(models[1].capabilities.vision, isTrue);
    expect(models.last.capabilities.reasoning, isTrue);
    expect(models.last.capabilities.thinkingEnabled, isTrue);
  });

  testWidgets('切换 Responses 保留密钥、去掉旧接口路径，换域名后需重新输入', (tester) async {
    final store = await mount(
      tester,
      settings: const ApiSettings(
        baseUrl: 'https://first.invalid/v1/chat/completions',
        model: 'old',
        apiKey: 'test-only',
      ),
    );
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('old'));
    await tap(tester, find.text('OpenAI Chat Completions'));
    await tap(tester, find.text('OpenAI Responses').last);
    final fields = find.byType(TextFormField);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(2)).controller!.text,
      'test-only',
    );
    expect(
      tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
      'https://first.invalid/v1',
    );
    await tester.enterText(fields.at(1), 'https://custom.invalid/v1');
    await tap(tester, find.text('保存设置'));
    expect(find.textContaining('API 服务地址已更换'), findsOneWidget);
    await tester.enterText(fields.at(2), '');
    await tester.enterText(fields.at(2), 'test-only');
    await tap(tester, find.text('保存设置'));
    expect(store.settings.format, ApiFormat.responses);
    expect(store.settings.apiKey, 'test-only');
    expect(store.settings.profiles.single.model, 'old');
  });

  testWidgets('移除供应商后可在其他地址重新添加同一密钥', (tester) async {
    final store = await mount(tester);
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('添加供应商'));
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(2), 'test-only');
    await tester.enterText(fields.last, 'alpha,beta');
    await tap(tester, find.text('保存设置'));
    await tap(tester, find.text('alpha'));
    await tester.drag(
      find.byType(CustomScrollView).last,
      const Offset(0, -650),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('移除供应商'));
    await tap(tester, find.text('移除'));
    expect(store.settings.apiKey, isEmpty);
    expect(store.settings.profiles, isEmpty);
    await tap(tester, find.text('添加供应商'));
    await tap(tester, find.text('OpenAI Chat Completions'));
    await tap(tester, find.text('OpenAI Responses').last);
    expect(
      tester.widget<TextField>(find.byType(TextField).at(2)).controller!.text,
      isEmpty,
    );
    await tester.enterText(fields.at(1), 'https://custom.invalid/v1');
    await tester.enterText(fields.at(2), 'test-only');
    await tester.enterText(fields.last, 'gamma');
    await tap(tester, find.text('保存设置'));
    expect(store.settings.model, 'gamma');
    expect(store.settings.format, ApiFormat.responses);
  });

  testWidgets('获取列表前阻止跨服务复用密钥，关闭弹窗取消在途请求', (tester) async {
    ChatCancellation? token;
    final request = Completer<Map<String, ModelCapabilities>>();
    await mount(
      tester,
      settings: const ApiSettings(model: 'old', apiKey: 'test-only'),
      listModels: (settings, cancellation) {
        token = cancellation;
        expect(settings.apiKey, isEmpty);
        return request.future;
      },
    );
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('old'));
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(1), 'https://elsewhere.invalid/v1');
    await tap(tester, find.text('获取模型列表'));
    expect(token, isNull);
    expect(find.textContaining('API 服务地址已更换'), findsOneWidget);
    await tester.enterText(fields.at(2), '');
    final fetch = find.text('获取模型列表');
    await tester.ensureVisible(fetch);
    await tester.pumpAndSettle();
    await tester.tap(fetch);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(token!.isStopped, isFalse);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(token!.isStopped, isTrue);
    request.complete({'delayed': const ModelCapabilities()});
    await tester.pumpAndSettle();
    expect(find.text('模型（1）'), findsOneWidget);
  });

  testWidgets('停用当前供应商清空当前模型和密钥，启用恢复，保存失败保留原值', (tester) async {
    final store = await mount(tester);
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('添加供应商'));
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(2), 'test-only');
    await tester.enterText(fields.last, 'alpha');
    await tap(tester, find.text('保存设置'));
    store.fail = true;
    await tap(tester, find.byType(Switch));
    expect(find.textContaining('未能更改供应商状态'), findsOneWidget);
    expect(store.settings.isConfigured, isTrue);
    store.fail = false;
    await tap(tester, find.byType(Switch));
    expect(store.settings.isConfigured, isFalse);
    expect(store.settings.apiKey, isEmpty);
    expect(store.settings.profiles.single.enabled, isFalse);
    await tap(tester, find.byType(BackButton));
    await tap(tester, find.byType(BackButton));
    await tap(tester, find.text('选择模型').first);
    expect(find.text('暂无可用模型'), findsOneWidget);
    await tap(tester, find.text('前往模型设置'));
    await tap(tester, find.byType(Switch));
    expect(store.settings.model, 'alpha');
    expect(store.settings.apiKey.isNotEmpty, isTrue);
  });

  // Like the preview host, the outer navigator has no SDK Material delegates.
  Widget embedded(Widget app) => WidgetsApp(
    color: const Color(0xffeeeeee),
    pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
      settings: settings,
      pageBuilder: (context, _, _) => builder(context),
    ),
    home: Center(child: SizedBox(width: 390, height: 560, child: app)),
  );

  testWidgets('嵌入式预览在自己的导航器内打开和关闭选择模型弹窗', (tester) async {
    await tester.pumpWidget(embedded(phoneChatPreview()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('选择对话模型'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byType(QingxuApp),
        matching: find.byType(Dialog),
      ),
      findsOneWidget,
    );
    await tap(tester, find.byType(CloseButton));
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('嵌入式预览未配置模型时可从弹窗进入供应商列表', (tester) async {
    final chat = ChatController(
      _Store(),
      ChatEngine(_UnusedClient(), const []),
    );
    addTearDown(chat.dispose);
    await chat.load();
    await tester.pumpWidget(embedded(QingxuApp(chat: chat)));
    await tester.pumpAndSettle();
    await tap(tester, find.text('选择模型'));
    expect(
      find.descendant(
        of: find.byType(QingxuApp),
        matching: find.byType(AlertDialog),
      ),
      findsOneWidget,
    );
    await tap(tester, find.text('前往模型设置'));
    expect(find.text('添加供应商'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Windows 鼠标打开多供应商模型选择器并切换模型', (tester) async {
    final store = await mount(
      tester,
      width: 1280,
      settings: ApiSettings(
        profiles: [
          for (var i = 0; i < 17; i++)
            ApiProfile(
              name: '服务商 ${i ~/ 4}',
              model: 'demo-$i',
              baseUrl: 'https://demo.invalid/v1',
              apiKey: '',
              capabilities: const ModelCapabilities(
                vision: true,
                reasoning: true,
              ),
            ),
        ],
      ),
    );
    await tap(tester, find.byType(BackButton));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    addTearDown(mouse.removePointer);
    Future<void> click(Finder target) async {
      final point = tester.getCenter(target);
      await mouse.moveTo(point);
      await tester.pumpAndSettle();
      await mouse.down(point);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await click(find.byTooltip('选择对话模型'));
    await click(find.text('demo-1'));
    expect(store.settings.model, 'demo-1');
    await click(find.byTooltip('选择对话模型'));
    await click(find.byType(CloseButton));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('搜索模型只显示已启用供应商，切换后仍保留旧版手动配置', (tester) async {
    final store = await mount(
      tester,
      width: 320,
      settings: ApiSettings(
        model: 'legacy',
        baseUrl: 'https://old.invalid/v1',
        profiles: [
          for (var i = 0; i < 10; i++)
            ApiProfile(
              name: i == 9 ? '未启用的服务' : '新服务',
              model: 'demo-$i',
              enabled: i != 9,
              baseUrl: 'https://demo.invalid/v1',
              apiKey: '',
            ),
        ],
      ),
    );
    await tap(tester, find.byType(BackButton));
    await tap(tester, find.text('legacy'));
    final search = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(search, 'demo-9');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的模型'), findsOneWidget);
    await tester.enterText(search, 'DEMO-8');
    await tester.pumpAndSettle();
    expect(find.text('新服务'), findsOneWidget);
    await tap(tester, find.text('demo-8'));
    expect(store.settings.model, 'demo-8');
    expect(
      store.settings.profiles.where((p) => p.model == 'legacy'),
      hasLength(1),
    );
    expect(store.settings.profiles.where((p) => !p.enabled), hasLength(1));
  });

  testWidgets('偏好写入失败保留原值，编辑失败保留草稿', (tester) async {
    final store = await mount(tester);
    store.fail = true;
    await tap(tester, find.text('外观设置'));
    await tap(tester, find.text('深色'));
    expect(store.settings.preferences.theme, AppTheme.system);
    expect(find.textContaining('未能保存偏好'), findsOneWidget);
    await tap(tester, find.text('回复设置'));
    await tap(tester, find.text('人设提示词'));
    await tester.enterText(find.byType(TextFormField), '使用中文');
    await tap(tester, find.text('保存'));
    expect(find.text('使用中文'), findsOneWidget);
    expect(find.text('未能保存，请重试。'), findsOneWidget);
    store.fail = false;
    await tap(tester, find.text('保存'));
    expect(store.settings.preferences.customPrompt, '使用中文');
    await tap(tester, find.text('人设提示词'));
    await tester.enterText(find.byType(TextFormField), '   ');
    await tap(tester, find.text('保存'));
    expect(store.settings.preferences.persona, ChatPreferences.defaultPersona);
    expect(find.text(ChatPreferences.defaultPersona), findsOneWidget);
  });
}

class _UnusedClient extends Fake implements ModelClient {}

class _Store implements ChatStore {
  var settings = const ApiSettings();
  bool fail = false;

  @override
  Future<ApiSettings> readSettings() async => settings;

  @override
  Future<void> writeSettings(ApiSettings settings) async {
    if (fail) throw StateError('保存失败');
    this.settings = settings;
  }

  @override
  Future<List<Conversation>> readConversations() async => [];

  @override
  Future<void> writeConversations(List<Conversation> conversations) async =>
      throw UnimplementedError();
}
