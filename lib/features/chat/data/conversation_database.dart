import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:sqlite3/sqlite3.dart';

import '../domain/chat_models.dart';

/// Synchronous operations run in a worker isolate owned by LocalChatStore.
class ConversationDatabase {
  ConversationDatabase(this.directory);
  final String directory;

  T _use<T>(T Function(Database db) action) {
    Directory(directory).createSync(recursive: true);
    final db = sqlite3.open('$directory/conversations.sqlite');
    try {
      db.execute('PRAGMA busy_timeout = 5000');
      if (db.userVersion == 0) _migrate(db);
      if (db.userVersion != 1) throw const FormatException('不支持的会话数据库版本');
      return action(db);
    } finally {
      db.close();
    }
  }

  void _migrate(Database db) {
    final legacy = File('$directory/conversations.json');
    _transaction(db, () {
      if (db.userVersion != 0) return;
      db.execute('CREATE TABLE history_state (revision INTEGER NOT NULL)');
      db.execute('INSERT INTO history_state VALUES (0)');
      db.execute('''CREATE TABLE conversations (
        id TEXT PRIMARY KEY NOT NULL,
        position INTEGER NOT NULL,
        title TEXT,
        pinned INTEGER NOT NULL,
        source TEXT,
        created_at_ms INTEGER,
        updated_at_ms INTEGER,
        body TEXT NOT NULL
      )''');
      db.execute('CREATE INDEX conversation_order ON conversations(position)');
      if (legacy.existsSync()) {
        final json = jsonDecode(legacy.readAsStringSync());
        if (json['version'] != 1) throw const FormatException();
        final history = <String, Conversation>{};
        for (final item in json['conversations'] as List) {
          final id = item['id'] as String;
          if (history.containsKey(id)) throw const FormatException();
          history[id] = Conversation(
            id: id,
            customTitle: item['customTitle'] as String?,
            pinned: item['pinned'] as bool? ?? false,
            messages: _messages(item['messages'] as List),
          );
        }
        _update(db, history.keys.toList(), history);
      }
      db.userVersion = 1;
    });
    try {
      if (legacy.existsSync()) legacy.deleteSync();
    } on FileSystemException {
      // The committed database is authoritative, even if cleanup fails.
    }
  }

  T _transaction<T>(Database db, T Function() action, {bool readOnly = false}) {
    db.execute(readOnly ? 'BEGIN' : 'BEGIN IMMEDIATE');
    try {
      final result = action();
      db.execute('COMMIT');
      return result;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  int _revision(Database db) =>
      db.select('SELECT revision FROM history_state').single['revision'] as int;

  (List<Conversation>, int) read() => _use(
    (db) =>
        _transaction(db, () => (_readRows(db), _revision(db)), readOnly: true),
  );

  List<Conversation> _readRows(Database db) {
    final query = db.prepare('SELECT * FROM conversations ORDER BY position');
    final result = <Conversation>[];
    try {
      final cursor = query.selectCursor();
      while (cursor.moveNext()) {
        final row = cursor.current;
        final body = jsonDecode(row['body'] as String);
        if (body['version'] != 1) throw const FormatException();
        result.add(
          Conversation(
            id: row['id'] as String,
            customTitle: row['title'] as String?,
            pinned: row['pinned'] == 1,
            source: row['source'] as String?,
            createdAtMs: row['created_at_ms'] as int?,
            updatedAtMs: row['updated_at_ms'] as int?,
            messages: _messages(body['messages'] as List),
          ),
        );
      }
    } finally {
      query.close();
    }
    return result;
  }

  int write(
    List<String> order,
    Map<String, Conversation> changes,
    int? expectedRevision,
  ) => _use(
    (db) => _transaction(db, () {
      // A second app window may have imported or deleted conversations.
      // Never let a stale snapshot silently undo those changes.
      final current = _revision(db);
      if (expectedRevision != null && current != expectedRevision) {
        throw StateError('会话已在其他窗口更改');
      }
      _update(db, order, changes);
      db.execute('UPDATE history_state SET revision = revision + 1');
      return current + 1;
    }),
  );

  void _update(
    Database db,
    List<String> order,
    Map<String, Conversation> changes,
  ) {
    final old = {
      for (final row in db.select('SELECT id, position FROM conversations'))
        row['id'] as String: row['position'] as int,
    };
    final save = db.prepare('''INSERT OR REPLACE INTO conversations
      (id, position, title, pinned, source, created_at_ms, updated_at_ms, body)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)''');
    try {
      // Walk backwards, keeping gaps. A move to the top gets a smaller
      // position without rewriting all the other conversations.
      var next = old.values.fold<int>(0, math.max) + order.length + 1;
      for (final id in order.reversed) {
        final previous = old.remove(id);
        final position = math.min(previous ?? next - 1, next - 1);
        next = position;
        final item = changes[id];
        if (item != null) {
          save.execute([
            id,
            position,
            item.customTitle,
            item.pinned ? 1 : 0,
            item.source,
            item.createdAtMs,
            item.updatedAtMs,
            _encode(item.messages),
          ]);
        } else if (previous == null) {
          throw StateError('会话已在其他窗口更改');
        } else if (position != previous) {
          db.execute('UPDATE conversations SET position = ? WHERE id = ?', [
            position,
            id,
          ]);
        }
      }
      for (final id in old.keys) {
        db.execute('DELETE FROM conversations WHERE id = ?', [id]);
      }
    } finally {
      save.close();
    }
  }

  List<ChatMessage> _messages(List<dynamic> entries) => [
    for (final message in entries)
      ChatMessage(
        MessageRole.values.byName(message['role'] as String),
        message['text'] as String,
        id: message['id'] as String?,
        modelId: message['modelId'] as String?,
        createdAt: message['createdAt'] as String?,
        interrupted: message['interrupted'] as bool? ?? false,
        answer: switch (message['answer']) {
          {'block': int block, 'selections': List choices} => (
            block: block,
            selections: [
              for (final row in choices) List<int>.from(row as List),
            ],
          ),
          _ => null,
        },
      ),
  ];

  String _encode(List<ChatMessage> messages) => jsonEncode({
    'version': 1,
    'messages': [
      for (final message in messages)
        {
          'id': ?message.id,
          'role': message.role.name,
          'text': message.text,
          'modelId': ?message.modelId,
          'createdAt': ?message.createdAt,
          if (message.interrupted) 'interrupted': true,
          if (message.answer case final answer?)
            'answer': {'block': answer.block, 'selections': answer.selections},
        },
    ],
  });
}
