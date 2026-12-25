import '../domain/chat_models.dart';

// Only stamped messages store an offset. Use UTC arithmetic so replay never
// depends on the device's current zone or its daylight saving rules.
int? messageTimeOffset(
  List<ChatMessage> history,
  ChatPreferences prefs,
  DateTime instant,
  int offset,
) {
  if (!prefs.timeAwareness) return null;
  if (prefs.timeIntervalMinutes == 0) return offset;
  for (final message in history.reversed) {
    if (message.role != MessageRole.user ||
        message.timeContextOffsetMinutes == null) {
      continue;
    }
    if (message.timeContextOffsetMinutes != offset) return offset;
    final previous = DateTime.tryParse(message.createdAt ?? '')?.toUtc();
    if (previous == null) return offset;
    final elapsed = instant.difference(previous);
    if (elapsed.isNegative || elapsed.inMinutes >= prefs.timeIntervalMinutes) {
      return offset;
    }
    final shift = Duration(minutes: offset);
    return previous.add(shift).day == instant.toUtc().add(shift).day
        ? null
        : offset;
  }
  return offset;
}

String? messageTimeLabel(ChatMessage message) {
  final offset = message.timeContextOffsetMinutes;
  if (message.role != MessageRole.user ||
      offset == null ||
      offset.abs() > 840) {
    return null;
  }
  final instant = DateTime.tryParse(message.createdAt ?? '');
  if (instant == null) return null;
  final local = instant.toUtc().add(Duration(minutes: offset));
  final date = local.toIso8601String().substring(0, 16).replaceFirst('T', ' ');
  final weekday = '一二三四五六日'[local.weekday - 1];
  final minutes = offset.abs() % 60;
  final suffix = minutes == 0 ? '' : ':${minutes.toString().padLeft(2, '0')}';
  return '[消息时间：$date 周$weekday UTC${offset < 0 ? '-' : '+'}${offset.abs() ~/ 60}$suffix]';
}
