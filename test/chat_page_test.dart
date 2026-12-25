// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/app/qingxu_app.dart';
import 'package:qingxu/features/chat/application/chat_controller.dart';
import 'package:qingxu/features/chat/application/chat_engine.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/chat/domain/model_client.dart';

void main() {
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
