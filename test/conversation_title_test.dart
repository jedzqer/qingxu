import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';

void main() {
  test('未命名时直接显示首条问题，保留手动标题', () {
    final chat = Conversation(
      id: 'test',
      messages: [
        ChatMessage(MessageRole.user, '你好！'),
        ChatMessage(MessageRole.assistant, '需要什么帮助？'),
        ChatMessage(MessageRole.user, '请帮我规划杭州三日游。想去西湖。'),
      ],
    );
    expect(chat.title, '你好！');
    expect(chat.copyWith(customTitle: '假期').title, '假期');
  });
}
