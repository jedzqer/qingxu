import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qingxu/features/chat/data/conversation_database.dart';
import 'package:qingxu/features/chat/domain/chat_models.dart';
import 'package:qingxu/features/sync/sync_pack.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  const target = 'a';
  ConversationDatabase open() {
    final dir = Directory.systemTemp.createTempSync('sync-database-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final db = ConversationDatabase(dir.path);
    db.prepare(target);
    return db;
  }

  void write(ConversationDatabase db, List<Conversation> history) {
    db.write(
      [for (final row in history) row.id],
      {for (final row in history) row.id: row},
      db.read().$2,
      target,
    );
  }

  void copy(ConversationDatabase from, ConversationDatabase to) {
    final state = from.prepare(target);
    final download = SyncDownload(to.prepare(target));
    for (
      var i = (download.seen[state.device] ?? 0) + 1;
      i <= state.sequence;
      i++
    ) {
      expect(
        download.accept(unpack(from.outgoing(target, i)), state.device, i),
        isTrue,
      );
    }
    to.receive(target, download, to.read().$2);
  }

  final item = Conversation(
    id: 'one',
    messages: const [
      ChatMessage(MessageRole.user, '旧问题'),
      ChatMessage(MessageRole.assistant, '旧回答'),
    ],
  );
  Conversation extend(String text) => item.withMessages([
    ...item.messages,
    ChatMessage(MessageRole.user, text),
  ]);

  test('未发出的增量可重启恢复，单次追加不携带历史；重复拉取不产生上传', () {
    final a = open(), b = open();
    write(a, [item]);
    copy(a, b);
    final again = ConversationDatabase(a.directory);
    expect(again.prepare(target).pending, 1);
    write(again, [extend('新问题')]);
    copy(again, b);
    expect(jsonEncode(unpack(a.outgoing(target, 2))), isNot(contains('旧问题')));
    copy(a, b);
    expect(b.prepare(target).pending, 0);
    expect(b.read().$1.single.messages.map((m) => m.text), [
      '旧问题',
      '旧回答',
      '新问题',
    ]);
    a.acknowledge(target, 1, 0, {});
    expect(a.prepare(target).pending, 1);
    expect(a.prepare('another').device, isNot(a.prepare(target).device));
  });

  test('未读回复随会话同步，已读仅更新元数据并保留另一端的置顶', () {
    final a = open(), b = open();
    const at = '2026-12-27T14:01:00Z';
    final unread = Conversation(
      id: 'unread',
      extras: const {'other': 1},
      updatedAtMs: 25,
      messages: const [
        ChatMessage(MessageRole.user, '提问'),
        ChatMessage(MessageRole.assistant, '收到的回复', createdAt: at),
      ],
    ).copyWith(unreadReply: true);
    write(a, [unread]);
    copy(a, b);
    final pulled = b.read().$1.single;
    expect(pulled.unreadReplyAt, at);
    write(a, [unread.copyWith(pinned: true)]);
    write(b, [pulled.copyWith(unreadReply: false)]);
    expect(b.prepare(target).pending, 1);
    expect(jsonEncode(unpack(b.outgoing(target, 1))), isNot(contains('收到的回复')));
    copy(b, a);
    copy(a, b);
    for (final db in [a, b]) {
      final merged = db.read().$1.single;
      expect(merged.unreadReplyAt, isNull);
      expect(merged.extras, {'other': 1});
      expect(merged.updatedAtMs, 25);
      expect(merged.pinned, isTrue);
      expect(merged.messages.last.text, '收到的回复');
    }
  });

  test('同步增量和快照不携带回放记录，远端改标题保留本机回放', () {
    final a = open(), b = open();
    final local = item.withMessages([
      item.messages.first,
      const ChatMessage(
        MessageRole.assistant,
        '旧回答',
        modelTurn: ModelTurn('local-scope', [
          ModelMessage(
            MessageRole.assistant,
            '旧回答',
            reasoning: 'private-reasoning',
          ),
        ], directSearch: 'private-excerpt'),
      ),
    ]);
    write(a, [local]);
    copy(a, b);
    for (final data in [a.outgoing(target, 1), a.snapshot(target, 1)!]) {
      final wire = jsonEncode(unpack(data));
      expect(wire, isNot(contains('private-')));
      expect(wire, isNot(contains('local-scope')));
    }
    final received = b.read().$1.single;
    expect(received.messages.last.modelTurn, isNull);
    write(b, [received.copyWith(customTitle: '新标题')]);
    copy(b, a);
    final merged = a.read().$1.single;
    expect(merged.customTitle, '新标题');
    expect(merged.messages.last.modelTurn?.directSearch, 'private-excerpt');
    expect(
      merged.messages.last.modelTurn?.messages.single.reasoning,
      'private-reasoning',
    );
  });

  test('并行续聊保留双方，快照和事件重放得到相同分支', () {
    final a = open(), b = open(), c = open();
    write(a, [item]);
    copy(a, b);
    write(a, [extend('桌面')]);
    write(b, [extend('手机')]);
    copy(a, b);
    copy(b, a);
    List<String> summary(ConversationDatabase db) =>
        [for (final row in db.read().$1) row.id + row.messages.last.text]
          ..sort();
    expect(summary(a), hasLength(2));
    expect(summary(b), summary(a));
    final p = a.prepare(target);
    final input = SyncDownload(c.prepare(target));
    input.restore(
      unpack(a.snapshot(target, p.sequence)!),
      p.device,
      p.sequence,
      p.seen,
    );
    c.receive(target, input, c.read().$2);
    expect(summary(c), summary(a));
    expect(c.prepare(target).pending, 0);
  });

  test('删除遇到离线新增，恢复副本在两端一致且能继续对话', () {
    final a = open(), b = open();
    write(a, [item]);
    copy(a, b);
    write(a, []);
    write(b, [extend('离线')]);
    copy(a, b);
    copy(b, a);
    final row = b.read().$1.single;
    expect(row.title, contains('已恢复'));
    expect(row.messages.last.text, '离线');
    write(b, [row.copyWith(customTitle: '新标题')]);
    copy(b, a);
    expect(a.read().$1.single.title, '新标题');
    write(b, []);
    copy(b, a);
    expect(a.read().$1, isEmpty);
  });

  test('写入失败不留下待上传标记，损坏的下载不推进进度', () {
    final a = open(), b = open();
    final db = sqlite3.open('${a.directory}/conversations.sqlite');
    addTearDown(db.close);
    db.execute(
      "CREATE TRIGGER reject BEFORE INSERT ON sync_dirty BEGIN SELECT RAISE(ABORT, 'test'); END",
    );
    expect(() => write(a, [item]), throwsA(isA<SqliteException>()));
    expect(a.read().$1, isEmpty);
    db.execute('DROP TRIGGER reject');
    write(a, [item]);
    final state = a.prepare(target);
    final input = SyncDownload(b.prepare(target));
    input.accept(unpack(a.outgoing(target, 1)), state.device, 1);
    input.deltas.single['length'] = 1000;
    expect(() => b.receive(target, input, 0), throwsFormatException);
    expect(b.prepare(target).seen, isEmpty);
    expect(b.read().$1, isEmpty);
  });
}
