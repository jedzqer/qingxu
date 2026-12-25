// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/app/qingxu_app.dart';
import 'package:qingxu/features/chat/application/chat_controller.dart';
import 'package:qingxu/features/chat/application/chat_engine.dart';
import 'package:qingxu/features/chat/data/openai_chat_client.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';
import 'package:qingxu/features/chat/presentation/streaming_text.dart';

void main() {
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
      await tester.tap(find.text('配置模型'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('填入离线测试地址（无需密钥）'));
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存设置'));
      await tester.pumpAndSettle();
      expect(store.settings.baseUrl, ApiSettings.demoUrl);
      expect(chat.send('任意内容'), isTrue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final top = tester.getTopLeft(find.text('你'));
      await tester.pump(const Duration(seconds: 10));
      expect(tester.getTopLeft(find.text('你')), top);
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

    await tester.tap(find.text('配置模型'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'http://127.0.0.1:8000/v1');
    await tester.enterText(fields.at(1), 'mock');
    await tester.ensureVisible(find.text('保存设置'));
    await tester.tap(find.text('保存设置'));
    await tester.pumpAndSettle();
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
    expect(find.text('AI 助手'), findsOneWidget);
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(1100, 850);
    await tester.pumpAndSettle();
    expect(find.text('本地对话'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _MemoryStore implements ChatStore {
  var settings = const ApiSettings();
  List<Conversation> history = [];

  @override
  Future<ApiSettings> readSettings() async => settings;

  @override
  Future<List<Conversation>> readConversations() async => history;

  @override
  Future<void> writeSettings(ApiSettings settings) async {
    this.settings = settings;
  }

  @override
  Future<void> writeConversations(List<Conversation> conversations) async {
    history = conversations;
  }
}

class _Model implements ModelClient {
  @override
  Future<ModelReply> complete({
    required ApiSettings settings,
    required List<ModelMessage> messages,
    required List<ToolDefinition> tools,
    required ChatCancellation cancellation,
    required void Function(String delta) onText,
  }) async {
    const text = '**你好！**';
    onText(text);
    return const ModelReply(text, []);
  }
}
