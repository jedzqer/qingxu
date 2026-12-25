import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:qingxu/features/chat/data/local_chat_store.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('旧版会话可读，选择记录随用户消息保存并恢复', () async {
    final directory = await Directory.systemTemp.createTemp('qingxu-test-');
    addTearDown(() => directory.delete(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => directory.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect((await getApplicationSupportDirectory()).path, directory.path);
    final file = File('${directory.path}/conversations.json');
    await file.writeAsString(
      '''{"version":1,"conversations":[{"id":"sample","messages":[{"role":"user","text":"你好"}]}]}''',
    );
    final store = LocalChatStore();
    final old = (await store.readConversations()).single;
    expect(old.messages.single.answer, isNull);
    const reply = ChatMessage(
      MessageRole.user,
      '偏好？ 轻便、舒适',
      answer: (
        block: 2,
        selections: [
          [],
          [0, 2],
        ],
      ),
    );
    await store.writeConversations([
      old.withMessages([...old.messages, reply]),
    ]);
    final messages =
        (await LocalChatStore().readConversations()).single.messages;
    expect(messages.first.text, '你好');
    expect(messages.last.text, reply.text);
    expect(messages.last.answer!.block, 2);
    expect(messages.last.answer!.selections, reply.answer!.selections);
  });
}
