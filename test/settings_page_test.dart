// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/app/qingxu_app.dart';
import 'package:qingxu/features/chat/application/chat_controller.dart';
import 'package:qingxu/features/chat/application/chat_engine.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';
import 'package:qingxu/features/chat/presentation/settings_page.dart';

void main() {
  Future<void> tap(WidgetTester tester, Finder item) async {
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();
  }

  Future<_Store> mount(WidgetTester tester, {double width = 1000}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 800);
    addTearDown(tester.view.reset);
    final store = _Store();
    final chat = ChatController(store, ChatEngine(_UnusedClient(), const []));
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

  testWidgets('未配置模型时也能调整主题、字号和聊天偏好，切换主题不丢路由', (tester) async {
    final store = await mount(tester, width: 320);
    BuildContext context() => tester.element(find.byType(SettingsPage));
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
    await tap(tester, find.text('快捷建议'));
    await tap(tester, find.text('Enter 发送'));
    final prefs = store.settings.preferences;
    expect(prefs.showBubbles, isFalse);
    expect(prefs.enterToSend, isTrue);
    expect(prefs.showSuggestions, isFalse);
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
    await tap(tester, find.byType(Slider).last);
    expect(store.settings.preferences.contextTurns, 25);
    await tap(tester, find.text('自定义温度'));
    await tap(tester, find.byType(Slider).last);
    expect(store.settings.preferences.temperature, 1);
    await tap(tester, find.text('自定义温度'));
    expect(store.settings.preferences.temperature, isNull);
    await tap(tester, find.text('自定义指令'));
    await tester.enterText(find.byType(TextFormField), '  简明回答  ');
    await tap(tester, find.text('保存'));
    await tap(tester, find.text('模型设置'));
    await tap(tester, find.text('填入离线测试地址（无需密钥）'));
    await tap(tester, find.text('启用工具调用'));
    await tap(tester, find.text('保存设置'));
    expect(store.settings.preferences.customPrompt, '简明回答');
    expect(find.text('mock'), findsOneWidget);
    await tap(tester, find.text('恢复默认偏好'));
    await tap(tester, find.text('取消'));
    expect(store.settings.preferences.contextTurns, 25);
    await tap(tester, find.text('恢复默认偏好'));
    await tap(tester, find.text('恢复默认'));
    expect(store.settings.preferences.customPrompt, isEmpty);
    expect(store.settings.preferences.contextTurns, 0);
    expect(store.settings.baseUrl, ApiSettings.demoUrl);
    expect(store.settings.toolsEnabled, isTrue);
  });

  testWidgets('偏好写入失败保留原值，编辑失败保留草稿', (tester) async {
    final store = await mount(tester);
    store.fail = true;
    await tap(tester, find.text('深色'));
    expect(store.settings.preferences.theme, AppTheme.system);
    expect(find.textContaining('未能保存偏好'), findsOneWidget);
    await tap(tester, find.text('自定义指令'));
    await tester.enterText(find.byType(TextFormField), '使用中文');
    await tap(tester, find.text('保存'));
    expect(find.text('使用中文'), findsOneWidget);
    expect(find.text('未能保存，请重试。'), findsOneWidget);
    store.fail = false;
    await tap(tester, find.text('保存'));
    expect(store.settings.preferences.customPrompt, '使用中文');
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
