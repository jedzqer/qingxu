import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../sync/sync_merge.dart';
import '../../sync/sync_pack.dart';
import '../domain/chat_models.dart';
import '../domain/web_search.dart';
import 'extra_fields.dart';

part 'sync_database.dart';
part 'model_turns.dart';

/// Synchronous operations run in a worker isolate owned by LocalChatStore.
class ConversationDatabase {
  ConversationDatabase(this.directory);
  static final _roles = MessageRole.values.asNameMap();
  final String directory;

  T _use<T>(T Function(Database db) action) {
    Directory(directory).createSync(recursive: true);
    final db = sqlite3.open('$directory/conversations.sqlite');
    try {
      db.execute('PRAGMA busy_timeout = 5000');
      db.execute('PRAGMA foreign_keys = ON');
      if (db.userVersion < 2) _migrate(db);
      if (db.userVersion != 2) throw const UnsupportedStorageVersion();
      // Keep private model transcripts out of the body projected into WebDAV.
      db.execute('''CREATE TABLE IF NOT EXISTS conversation_replay (
        conversation_id TEXT PRIMARY KEY REFERENCES conversations(id) ON DELETE CASCADE,
        payload TEXT NOT NULL
      ) WITHOUT ROWID''');
      return action(db);
    } finally {
      db.close();
    }
  }

  void _migrate(Database db) {
    final legacy = File('$directory/conversations.json');
    var migratedFile = false;
    _transaction(db, () {
      if (db.userVersion == 2) return;
      if (db.userVersion == 0) {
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
        db.execute(
          'CREATE INDEX conversation_order ON conversations(position)',
        );
      }
      db.execute('''CREATE TABLE attachments (
        hash TEXT PRIMARY KEY NOT NULL,
        bytes BLOB NOT NULL
      ) WITHOUT ROWID''');
      db.execute('''CREATE TABLE conversation_attachments (
        conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
        hash TEXT NOT NULL REFERENCES attachments(hash),
        PRIMARY KEY(conversation_id, hash)
      ) WITHOUT ROWID''');
      db.execute(
        'CREATE INDEX attachment_refs ON conversation_attachments(hash)',
      );
      if (db.userVersion == 0 && legacy.existsSync()) {
        final json = jsonDecode(legacy.readAsStringSync());
        if (json['version'] != 1) throw const UnsupportedStorageVersion();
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
        migratedFile = true;
      }
      db.userVersion = 2;
    });
    try {
      if (migratedFile) legacy.deleteSync();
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
    final blobs = <String, Uint8List>{
      for (final row in db.select('SELECT hash, bytes FROM attachments'))
        row['hash'] as String: row['bytes'] as Uint8List,
    };
    final query = db.prepare(
      '''SELECT c.*, r.payload FROM conversations c
      LEFT JOIN conversation_replay r ON r.conversation_id = c.id ORDER BY c.position''',
    );
    final result = <Conversation>[];
    try {
      final cursor = query.selectCursor();
      while (cursor.moveNext()) {
        final row = cursor.current;
        final body = jsonDecode(row['body'] as String);
        if (body['version'] != 1 && body['version'] != 2) {
          throw const UnsupportedStorageVersion();
        }
        result.add(
          Conversation(
            extras: extraFields(body, const {'version', 'messages'}),
            id: row['id'] as String,
            customTitle: row['title'] as String?,
            pinned: row['pinned'] == 1,
            source: row['source'] as String?,
            createdAtMs: row['created_at_ms'] as int?,
            updatedAtMs: row['updated_at_ms'] as int?,
            messages: _messages(
              body['messages'] as List,
              blobs,
              _readReplay(row['payload']),
            ),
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
    int? expectedRevision, [
    String? target,
  ]) => _use(
    (db) => _transaction(db, () {
      // A second app window may have imported or deleted conversations.
      // Never let a stale snapshot silently undo those changes.
      final current = _revision(db);
      // A fresh writer, e.g. after a failed read, must never replace an
      // existing history with an empty or only partially restored snapshot.
      if (expectedRevision == null &&
          db.select('SELECT 1 FROM conversations LIMIT 1').isNotEmpty) {
        throw StateError('请先读取已有会话。');
      }
      if (expectedRevision != null && current != expectedRevision) {
        throw StateError('会话已在其他窗口更改');
      }
      final removed = _update(db, order, changes);
      if (target != null) {
        _markDirty(db, target, {...changes.keys, ...removed}, current + 1);
      }
      db.execute('UPDATE history_state SET revision = revision + 1');
      return current + 1;
    }),
  );

  Iterable<String> _update(
    Database db,
    List<String> order,
    Map<String, Conversation> changes,
  ) {
    final old = {
      for (final row in db.select('SELECT id, position FROM conversations'))
        row['id'] as String: row['position'] as int,
    };
    final save = db.prepare('''INSERT INTO conversations
      (id, position, title, pinned, source, created_at_ms, updated_at_ms, body)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        position=excluded.position, title=excluded.title, pinned=excluded.pinned,
        source=excluded.source, created_at_ms=excluded.created_at_ms,
        updated_at_ms=excluded.updated_at_ms, body=excluded.body''');
    final hashes = Map<Uint8List, String>.identity();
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
          final references = <String>{};
          String persist(Uint8List bytes) {
            final hash = hashes.putIfAbsent(bytes, () {
              final digest = sha256.convert(bytes).toString();
              if (db.select('SELECT 1 FROM attachments WHERE hash = ?', [
                digest,
              ]).isEmpty) {
                db.execute('INSERT INTO attachments VALUES (?, ?)', [
                  digest,
                  bytes,
                ]);
              }
              return digest;
            });
            references.add(hash);
            return hash;
          }

          final replay = <String, Object?>{};
          // An update must not delete other features' child rows by cascade.
          save.execute([
            id,
            position,
            item.customTitle,
            item.pinned ? 1 : 0,
            item.source,
            item.createdAtMs,
            item.updatedAtMs,
            _encode(item, persist, replay),
          ]);
          if (replay.isNotEmpty) {
            db.execute(
              '''INSERT INTO conversation_replay (conversation_id, payload)
              VALUES (?, ?) ON CONFLICT(conversation_id) DO UPDATE SET payload=excluded.payload''',
              [id, jsonEncode(replay)],
            );
          } else if (previous != null) {
            db.execute(
              'DELETE FROM conversation_replay WHERE conversation_id = ?',
              [id],
            );
          }
          db.execute(
            'DELETE FROM conversation_attachments WHERE conversation_id = ?',
            [id],
          );
          for (final hash in references) {
            db.execute('INSERT INTO conversation_attachments VALUES (?, ?)', [
              id,
              hash,
            ]);
          }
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
      db.execute('''DELETE FROM attachments WHERE NOT EXISTS (
        SELECT 1 FROM conversation_attachments WHERE hash = attachments.hash
      )''');
      return old.keys;
    } finally {
      save.close();
    }
  }

  List<ChatMessage> _messages(
    List<dynamic> entries, [
    Map<String, Uint8List> blobs = const {},
    Map<String, dynamic> replay = const {},
  ]) => [
    for (final (i, message) in entries.indexed)
      if (message['versions'] case final List versions)
        ChatMessage.fromVersions(
          [
            for (final (v, version) in versions.indexed)
              _message(version, blobs, _readTurn(replay, i, v, version)),
          ],
          message['selectedIndex'] as int,
          versionExtras: extraFields(message, const {
            'versions',
            'selectedIndex',
          }),
        )
      else
        _message(message, blobs, _readTurn(replay, i, 0, message)),
  ];

  ChatMessage _message(
    Map message,
    Map<String, Uint8List> blobs,
    ModelTurn? turn,
  ) => ChatMessage(
    _roles[message['role']] ?? (throw const UnsupportedStorageVersion()),
    message['text'] as String,
    modelTurn: turn,
    extras: extraFields(message, const {
      'role',
      'text',
      'id',
      'modelId',
      'createdAt',
      'interrupted',
      'search',
      'attachments',
      'answer',
      'compactedTurns',
      'tokenUsage',
      'timeContextOffsetMinutes',
    }),
    timeContextOffsetMinutes: message['timeContextOffsetMinutes'] as int?,
    usage: _readUsage(message['tokenUsage']),
    compactedTurns: switch (message['compactedTurns']) {
      int value when value > 0 => value,
      _ => 0,
    },
    id: message['id'] as String?,
    modelId: message['modelId'] as String?,
    createdAt: message['createdAt'] as String?,
    interrupted: message['interrupted'] as bool? ?? false,
    search: switch (message['search']) {
      {'sources': List sources, 'images': List images} => SearchResults(
        imageOffset: _readCount(message['search']['imageOffset'], 0),
        requestCount: message['search']['requestCount'] == 0
            ? 0
            : _readCount(message['search']['requestCount'], 1),
        failedCount: _readCount(message['search']['failedCount'], 0),
        sources: List.unmodifiable([
          for (final item in sources)
            if (item case {'title': String title, 'url': String url})
              SearchSource(title: title, url: url),
        ]),
        images: List.unmodifiable([
          for (final item in images)
            if (item case {
              'url': String url,
              'description': String description,
            })
              SearchImage(url: url, description: description),
        ]),
      ),
      _ => null,
    },
    attachments: List.unmodifiable([
      for (final file in message['attachments'] as List? ?? const [])
        ChatAttachment(
          extras: extraFields(file, const {'name', 'mimeType', 'hash'}),
          name: file['name'] as String,
          mimeType: file['mimeType'] as String,
          bytes: blobs[file['hash']],
          remoteHash: file['hash'] as String?,
        ),
    ]),
    answer: switch (message['answer']) {
      {'block': int block, 'selections': List choices} => (
        block: block,
        selections: [for (final row in choices) List<int>.from(row as List)],
      ),
      _ => null,
    },
  );

  TokenUsage? _readUsage(Object? value) {
    if (value is! Map) return null;
    int? count(Object? n) => n is int && n >= 0 ? n : null;
    final speed = value['speed'];
    return TokenUsage(
      inputTokens: count(value['input']),
      outputTokens: count(value['output']),
      cachedTokens: count(value['cached']),
      tokensPerSecond: speed is num && speed.isFinite && speed >= 0
          ? speed.toDouble()
          : null,
    );
  }

  int _readCount(Object? value, int fallback) =>
      value is int && value >= fallback ? value : fallback;

  String _encode(
    Conversation conversation,
    String Function(Uint8List) persist,
    Map<String, Object?> replay,
  ) {
    Map<String, Object?> encode(int index, int version, ChatMessage message) {
      final row = _encodeMessage(message, persist);
      if (message.role == MessageRole.assistant &&
          !message.interrupted &&
          message.modelTurn != null) {
        replay[_turnKey(index, version, row)] = _encodeTurn(
          message.modelTurn!,
          message.text,
        );
      }
      return row;
    }

    return jsonEncode({
      ...conversation.extras,
      'version': 2,
      'messages': [
        for (final (i, message) in conversation.messages.indexed)
          if (message.versions.length > 1 || message.versionExtras.isNotEmpty)
            {
              ...message.versionExtras,
              'versions': [
                for (final (v, version) in message.versions.indexed)
                  encode(i, v, version),
              ],
              'selectedIndex': message.selectedIndex,
            }
          else
            encode(i, 0, message),
      ],
    });
  }

  Map<String, Object?> _encodeMessage(
    ChatMessage message,
    String Function(Uint8List) persist,
  ) => {
    ...message.extras,
    if (message.usage case final usage?)
      'tokenUsage': {
        'input': ?usage.inputTokens,
        'output': ?usage.outputTokens,
        'cached': ?usage.cachedTokens,
        'speed': ?usage.tokensPerSecond,
      },
    if (message.compactedTurns > 0) 'compactedTurns': message.compactedTurns,
    'id': ?message.id,
    'role': message.role.name,
    'text': message.text,
    'modelId': ?message.modelId,
    'createdAt': ?message.createdAt,
    'timeContextOffsetMinutes': ?message.timeContextOffsetMinutes,
    if (message.interrupted) 'interrupted': true,
    if (message.search case final search?)
      'search': {
        if (search.imageOffset > 0) 'imageOffset': search.imageOffset,
        if (search.requestCount != 1) 'requestCount': search.requestCount,
        if (search.failedCount > 0) 'failedCount': search.failedCount,
        'sources': [
          for (final source in search.sources)
            {'title': source.title, 'url': source.url},
        ],
        'images': [
          for (final image in search.images)
            {'url': image.url, 'description': image.description},
        ],
      },
    if (message.attachments.isNotEmpty)
      'attachments': [
        for (final file in message.attachments)
          {
            ...file.extras,
            'name': file.name,
            'mimeType': file.mimeType,
            if (file.bytes case final bytes?)
              'hash': persist(bytes)
            else
              'hash': ?file.remoteHash,
          },
      ],
    if (message.answer case final answer?)
      'answer': {'block': answer.block, 'selections': answer.selections},
  };
}
