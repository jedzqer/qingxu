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
import 'package:qingxu/features/chat/presentation/reply_body.dart';
import 'package:qingxu/features/chat/presentation/reading_table.dart';
import 'package:qingxu/features/chat/presentation/streaming_text.dart';
import 'package:qingxu/previews/chat_preview.dart';

void main() {
  Future<(ChatController, _MemoryStore)> mount(
    WidgetTester tester, {
    double width = 390,
  }) async {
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
    await chat.load();
    await tester.pumpWidget(QingxuApp(chat: chat));
    return (chat, store);
  }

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
    expect(sent.text, '沿途想做什么？ 拍照、看日落');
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
    expect(store.history.single.messages.last.text, '如何出行？ 步行');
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
    await tester.tap(find.text('新对话'));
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
    Widget sample(String text, {bool done = false}) => MaterialApp(
      home: Scaffold(
        body: StreamingText(
          text,
          style: null,
          finished: done ? const Text('已完成') : null,
        ),
      ),
    );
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

    final more = burst + '结尾' * 100;
    await tester.pumpWidget(sample(more));
    await tester.pumpWidget(sample(more, done: true));
    await tester.pump(const Duration(milliseconds: 150));
    expect(visible(), more);
    await tester.pumpAndSettle();
    expect(find.text('已完成'), findsOneWidget);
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
    expect(find.byType(ReplyBody), findsOneWidget);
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
