import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/data/conversation_database.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';

List<ChatMessage> reloadAndContinue(List<ChatMessage> history) {
  final dir = Directory.systemTemp.createTempSync('qingxu-replay-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final item = Conversation(id: 'same', messages: history);
  ConversationDatabase(dir.path).write([item.id], {item.id: item}, null);
  final restored = ConversationDatabase(dir.path).read().$1.single;
  return [...restored.messages, const ChatMessage(MessageRole.user, '继续')];
}
