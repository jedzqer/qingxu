import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/app/qingxu_app.dart';
import 'package:qingxu/features/chat/application/chat_controller.dart';
import 'package:qingxu/features/chat/application/chat_engine.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';
import 'package:qingxu/features/chat/presentation/import_history_dialog.dart';

const _first = ApiProfile(
  name: '测试',
  model: 'alpha',
  baseUrl: 'https://one.invalid/v1',
  apiKey: 'placeholder-a',
);
const _second = ApiProfile(
  name: '测试',
  model: 'beta',
  baseUrl: 'https://two.invalid/v1',
  apiKey: 'placeholder-b',
  format: ApiFormat.responses,
  enabled: false,
);
final _sample = Conversation(
  id: 'example',
  messages: const [ChatMessage(MessageRole.user, '示例')],
);

void main() {
  Future<ChatController> mount(
    WidgetTester tester,
    _Store store,
    BackupPicker pick, {
    double width = 1000,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 760);
    addTearDown(tester.view.reset);
    final chat = ChatController(store, ChatEngine(_UnusedClient(), const []));
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      QingxuApp(chat: chat, showOnboarding: true, pickBackup: pick),
    );
    expect(find.text('欢迎使用轻叙'), findsNothing);
    await chat.load();
    await tester.pumpAndSettle();
    return chat;
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final item = find.text(label);
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();
  }

  testWidgets('切换协议带入默认地址并清空密钥，也可使用自定义服务地址', (tester) async {
    final store = _Store()
      ..settings = const ApiSettings(
        model: 'alpha',
        apiKey: 'placeholder',
        toolsEnabled: true,
      );
    await mount(tester, store, ({required bool includeProfiles}) async => null);
    await tap(tester, '设置');
    await tap(tester, '模型设置');
    await tap(tester, 'alpha');
    var previous = 'OpenAI Chat Completions';
    for (final (next, address) in [
      ('Anthropic Messages', 'https://api.anthropic.com/v1'),
      ('Google Gemini', 'https://generativelanguage.googleapis.com/v1beta'),
      ('OpenAI Responses', 'https://api.openai.com/v1'),
    ]) {
      await tap(tester, previous);
      await tap(tester, next);
      final fields = find.byType(TextField);
      expect(tester.widget<TextField>(fields.at(1)).controller!.text, address);
      expect(
        tester.widget<TextField>(fields.at(2)).controller!.text.isEmpty,
        isTrue,
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.widgetWithText(SwitchListTile, '启用工具调用'),
            )
            .value,
        isFalse,
      );
      previous = next;
    }
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'https://custom.invalid/v1',
    );
    await tester.enterText(find.byType(TextFormField).last, 'beta');
    await tester.pumpAndSettle();
    await tap(tester, '保存设置');
    expect(store.settings.format, ApiFormat.responses);
    expect(store.settings.baseUrl, 'https://custom.invalid/v1');
    expect(store.settings.toolsEnabled, isFalse);
  });

  testWidgets('首次引导可跳过，两步完成后重新打开不重复', (tester) async {
    final store = _Store();
    Future<ImportedBackup?> pick({required bool includeProfiles}) async => null;
    await mount(tester, store, pick, width: 320);
    await tap(tester, '跳过');
    expect(find.text('配置 API'), findsOneWidget);
    expect(find.text('Tavily · 可选'), findsOneWidget);
    await tap(tester, '稍后设置');
    expect(store.settings.hasSearchKey, isFalse);
    expect(store.settings.onboardingCompleted, isTrue);
    await tester.pumpWidget(const SizedBox());
    await mount(tester, store, pick);
    expect(find.text('欢迎使用轻叙'), findsNothing);
  });

  testWidgets('首次引导可独立配置 Tavily，默认开启联网搜索', (tester) async {
    final store = _Store();
    await mount(
      tester,
      store,
      ({required bool includeProfiles}) async => null,
      width: 320,
    );
    await tap(tester, '跳过');
    await tap(tester, '配置联网搜索');
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);
    expect(tester.widget<Switch>(find.byType(Switch).last).value, isFalse);
    expect(find.textContaining('前 400 字'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'search-placeholder');
    await tap(tester, '保存');
    expect(find.text('Tavily · 网页和图片'), findsOneWidget);
    expect(store.settings.onboardingCompleted, isFalse);
    await tap(tester, '稍后设置');
    expect(store.settings.onboardingCompleted, isTrue);
    expect(store.settings.hasSearchKey, isTrue);
    expect(store.settings.searchEnabled, isTrue);
    expect(store.settings.imageSearchEnabled, isTrue);
    expect(store.settings.autoLoadSearchImages, isFalse);
    expect(store.settings.isConfigured, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('仅导入 API，检查已选模型并切换配置，防止跨服务复用密钥', (tester) async {
    final store = _Store();
    await mount(tester, store, ({required bool includeProfiles}) async {
      expect(includeProfiles, isTrue);
      return const ImportedBackup(
        conversations: [],
        profiles: [_second, _first],
      );
    });
    await tap(tester, '选择 ZIP 文件');
    expect(find.textContaining('API 配置新增 2 个'), findsOneWidget);
    await tap(tester, '下一步');
    expect(find.text('检查 API 配置'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('alpha'),
      ),
      findsOneWidget,
    );
    await tap(tester, '模型设置');
    expect(find.textContaining('OpenAI Responses'), findsOneWidget);
    await tap(tester, 'beta');
    expect(
      tester
          .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, '启用工具调用'))
          .value,
      isFalse,
    );
    expect(
      tester.widget<TextField>(find.byType(TextField).at(2)).obscureText,
      isTrue,
    );
    final url = find.byType(TextFormField).at(1);
    await tester.enterText(url, 'https://unexpected.invalid/v1');
    await tap(tester, '保存设置');
    expect(find.textContaining('API 服务地址已更换'), findsOneWidget);
    await tester.enterText(url, _second.baseUrl);
    await tap(tester, '启用供应商');
    await tap(tester, '保存设置');
    expect(store.settings.model, _first.model);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tap(tester, '进入轻叙');
    await tap(tester, 'alpha');
    await tap(tester, 'beta');
    expect(store.settings.model, _second.model);
    expect(store.settings.format, ApiFormat.responses);
    expect(store.settings.baseUrl, _second.baseUrl);
    expect(store.settings.apiKey == _second.apiKey, isTrue);
    expect(store.settings.profiles, hasLength(2));
    await tap(tester, '设置');
    await tap(tester, '模型设置');
    await tap(tester, 'alpha');
    await tester.drag(
      find.byType(CustomScrollView).last,
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();
    await tap(tester, '移除供应商');
    expect(store.settings.profiles, hasLength(2));
    await tap(tester, '移除');
    expect(store.settings.profiles, hasLength(1));
    expect(store.settings.model, _second.model);
  });

  testWidgets('取消 API 导入后只处理历史，重复项不会覆盖，进度中不可重复点击', (tester) async {
    final store = _Store();
    final result = Completer<ImportedBackup>();
    bool? selected;
    await mount(tester, store, ({required bool includeProfiles}) async {
      selected = includeProfiles;
      return result.future;
    }, width: 320);
    await tap(tester, '同时导入兼容的 API 配置和密钥');
    await tester.tap(find.text('选择 ZIP 文件'));
    await tester.pump();
    expect(selected, isFalse);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton).last).onPressed,
      isNull,
    );
    result.complete(
      ImportedBackup(
        conversations: [_sample, _sample],
        profiles: const [_first],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('对话新增 1 个，跳过重复 1 个'), findsOneWidget);
    expect(store.history, hasLength(1));
    expect(store.settings.profiles, isEmpty);
    await tap(tester, '下一步');
    await tap(tester, '稍后设置');
  });

  testWidgets('已有用户从设置导入，取消、读取错误、部分写入失败都有反馈', (tester) async {
    final store = _Store()..settings = const ApiSettings(model: 'current');
    var calls = 0;
    await mount(tester, store, ({required bool includeProfiles}) async {
      calls++;
      if (calls == 1) return null;
      if (calls == 2) throw const FormatException('sensitive-detail');
      return ImportedBackup(conversations: [_sample], profiles: const [_first]);
    });
    expect(find.text('欢迎使用轻叙'), findsNothing);
    await tap(tester, '设置');
    await tap(tester, '导入对话历史');
    await tap(tester, '选择 ZIP 文件');
    expect(find.textContaining('无法读取备份'), findsNothing);
    await tap(tester, '选择 ZIP 文件');
    expect(find.textContaining('无法读取备份'), findsOneWidget);
    expect(find.textContaining('sensitive-detail'), findsNothing);
    store.fail = true;
    await tap(tester, '选择 ZIP 文件');
    expect(find.textContaining('对话新增 1 个'), findsOneWidget);
    expect(find.textContaining('API 配置未保存'), findsOneWidget);
    expect(store.settings.model, 'current');
    expect(store.history, hasLength(1));
  });
}

class _UnusedClient extends Fake implements ModelClient {}

class _Store implements ChatStore {
  var settings = const ApiSettings();
  List<Conversation> history = [];
  bool fail = false;
  @override
  Future<ApiSettings> readSettings() async => settings;
  @override
  Future<void> writeSettings(ApiSettings settings) async {
    if (fail) throw StateError('模拟保存失败');
    this.settings = settings;
  }

  @override
  Future<List<Conversation>> readConversations() async => history;
  @override
  Future<void> writeConversations(List<Conversation> conversations) async =>
      history = conversations;
}
