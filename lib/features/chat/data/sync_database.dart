part of 'conversation_database.dart';

// Additive to history v2. The target is a digest of server, path and account.
extension SyncDatabase on ConversationDatabase {
  void _schema(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS sync_meta (
        target TEXT PRIMARY KEY, device TEXT NOT NULL, seen TEXT NOT NULL DEFAULT '{}',
        published INTEGER DEFAULT 0, snapshot INTEGER DEFAULT 0, revision INTEGER DEFAULT -1,
        last_push INTEGER, last_pull INTEGER);
      CREATE TABLE IF NOT EXISTS sync_dirty (
        target TEXT, id TEXT, PRIMARY KEY(target,id));
      CREATE TABLE IF NOT EXISTS sync_outbox (
        target TEXT, seq INTEGER, payload BLOB NOT NULL, PRIMARY KEY(target,seq));
      CREATE TABLE IF NOT EXISTS sync_mirror (
        target TEXT, id TEXT, root TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY(target,id));
      CREATE INDEX IF NOT EXISTS sync_family ON sync_mirror(target,root);
      CREATE TABLE IF NOT EXISTS sync_refs (
        target TEXT, id TEXT, hash TEXT, mime TEXT, PRIMARY KEY(target,id,hash));
      CREATE TABLE IF NOT EXISTS sync_known (
        target TEXT, hash TEXT, PRIMARY KEY(target,hash));
    ''');
  }

  SyncPlan _plan(Database db, String target) {
    final row = db.select('SELECT * FROM sync_meta WHERE target=?', [
      target,
    ]).single;
    DateTime? time(dynamic value) => value == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(value as int);
    final seen = readClock(jsonDecode(row['seen'] as String));
    final device = row['device'] as String;
    final published = row['published'] as int;
    final dirty =
        db.select('SELECT COUNT(*) AS n FROM sync_dirty WHERE target=?', [
              target,
            ]).single['n']
            as int;
    return SyncPlan(
      device,
      seen,
      published,
      row['snapshot'] as int,
      dirty + (seen[device] ?? 0) - published,
      time(row['last_push']),
      time(row['last_pull']),
    );
  }

  SyncPlan inspect(String target) => _use((db) => _plan(db, target));

  void _markDirty(Database db, String target, Set<String> ids, int revision) {
    final insert = db.prepare('INSERT OR IGNORE INTO sync_dirty VALUES (?,?)');
    try {
      for (final id in ids) {
        insert.execute([target, id]);
      }
    } finally {
      insert.close();
    }
    db.execute(
      'UPDATE sync_meta SET revision=? WHERE target=? AND revision=?',
      [revision, target, revision - 1],
    );
  }

  SyncJson? _project(Database db, String id) {
    final row = db.select('SELECT * FROM conversations WHERE id=?', [
      id,
    ]).firstOrNull;
    if (row == null) return null;
    final body = jsonDecode(row['body'] as String) as SyncJson;
    return {
      'id': id,
      'customTitle': row['title'],
      'pinned': row['pinned'] == 1,
      'createdAtMs': row['created_at_ms'],
      'updatedAtMs': row['updated_at_ms'],
      'source': row['source'],
      'messages': body['messages'],
      'extras': extraFields(body, const {'version', 'messages'}),
    };
  }

  Map<String, SyncJson> _family(Database db, String target, String id) => {
    for (final row in db.select(
      '''SELECT id,value FROM sync_mirror WHERE target=?
      AND root=COALESCE((SELECT root FROM sync_mirror WHERE target=? AND id=?),?)''',
      [target, target, id, id],
    ))
      row['id'] as String: jsonDecode(row['value'] as String) as SyncJson,
  };

  void _saveFamily(
    Database db,
    String target,
    Map<String, SyncJson> rows,
    Set<String> old,
  ) {
    for (final id in {...old, ...rows.keys}) {
      db.execute('DELETE FROM sync_refs WHERE target=? AND id=?', [target, id]);
      final row = rows[id];
      if (row == null) {
        db.execute('DELETE FROM sync_mirror WHERE target=? AND id=?', [
          target,
          id,
        ]);
        continue;
      }
      if (row['id'] != id || id.isEmpty || row['root'] is! String) {
        throw const FormatException();
      }
      db.execute(
        '''INSERT INTO sync_mirror VALUES (?,?,?,?)
        ON CONFLICT(target,id) DO UPDATE SET value=excluded.value WHERE root=excluded.root''',
        [target, id, row['root'], jsonEncode(row)],
      );
      if (db.updatedRows == 0) throw const FormatException();
      for (final f in fileRefs(row['messages'])) {
        db.execute('INSERT OR IGNORE INTO sync_refs VALUES (?,?,?,?)', [
          target,
          id,
          f.hash,
          f.mime,
        ]);
      }
    }
  }

  // A dirty conversation is coalesced until the next transfer. Once assigned
  // a sequence its exact bytes survive failed PUTs, crashes and later edits.
  SyncPlan prepare(String target) => _use(
    (db) => _transaction(db, () {
      _schema(db);
      db.execute(
        'INSERT OR IGNORE INTO sync_meta (target,device) VALUES (?,lower(hex(randomblob(16))))',
        [target],
      );
      final revision = _revision(db);
      if (db.select('SELECT revision FROM sync_meta WHERE target=?', [
            target,
          ]).single['revision'] !=
          revision) {
        // First use, older app versions and edits made with sync off.
        db.execute(
          '''INSERT OR IGNORE INTO sync_dirty SELECT ?,id FROM conversations
        UNION SELECT ?,id FROM sync_mirror WHERE target=?''',
          [target, target, target],
        );
        db.execute('UPDATE sync_meta SET revision=? WHERE target=?', [
          revision,
          target,
        ]);
      }
      _flush(db, target);
      return _plan(db, target);
    }),
  );

  void _flush(Database db, String target) {
    final plan = _plan(db, target);
    final clock = plan.seen;
    final device = plan.device;
    final changes = <SyncJson>[];
    var size = 0;
    void seal() {
      if (changes.isEmpty) return;
      final seq = plan.sequence + 1;
      final payload = pack({
        'v': 1,
        'device': device,
        'seq': seq,
        'parents': clock,
        'changes': changes,
      });
      db.execute('INSERT INTO sync_outbox VALUES (?,?,?)', [
        target,
        seq,
        payload,
      ]);
      clock[device] = seq;
      changes.clear();
      size = 0;
    }

    for (final row in db.select(
      'SELECT id FROM sync_dirty WHERE target=? ORDER BY id',
      [target],
    )) {
      final id = row['id'] as String;
      final family = _family(db, target, id);
      final seq = plan.sequence + 1;
      final index = changes.length;
      final delta = makeDelta(
        family[id],
        _project(db, id),
        '$device:$seq:$index',
      );
      if (delta == null) continue;
      final old = family.keys.toSet();
      applyDelta(family, delta);
      _saveFamily(db, target, family, old);
      changes.add(delta);
      size += jsonEncode(delta).length;
      if (size >= 512 * 1024 || changes.length >= 100) seal();
    }
    seal();
    db.execute('UPDATE sync_meta SET seen=? WHERE target=?', [
      jsonEncode(clock),
      target,
    ]);
    db.execute('DELETE FROM sync_dirty WHERE target=?', [target]);
  }

  Uint8List outgoing(String target, int seq) => _use(
    (db) =>
        db.select('SELECT payload FROM sync_outbox WHERE target=? AND seq=?', [
              target,
              seq,
            ]).single['payload']
            as Uint8List,
  );

  Uint8List? file(String hash) => _use(
    (db) =>
        db.select('SELECT bytes FROM attachments WHERE hash=?', [
              hash,
            ]).firstOrNull?['bytes']
            as Uint8List?,
  );

  Map<String, String> transfers(String target, {required bool upload}) =>
      _use((db) {
        final filter = upload
            ? 'a.hash IS NOT NULL AND k.hash IS NULL'
            : 'a.hash IS NULL';
        return {
          for (final row in db.select(
            '''SELECT DISTINCT r.hash,r.mime FROM sync_refs r
      LEFT JOIN attachments a ON r.hash=a.hash
      LEFT JOIN sync_known k ON k.target=r.target AND k.hash=r.hash
      WHERE r.target=? AND $filter''',
            [target],
          ))
            row['hash'] as String: row['mime'] as String,
        };
      });

  Set<String> presentFiles() => _use(
    (db) => {
      for (final row in db.select('SELECT hash FROM attachments'))
        row['hash'] as String,
    },
  );

  Uint8List? snapshot(String target, int seq) => _use(
    (db) => _transaction(db, () {
      final plan = _plan(db, target);
      if (plan.sequence != seq) return null;
      final size =
          db
                  .select(
                    '''SELECT COALESCE(SUM(length(CAST(value AS BLOB))),0) AS n
        FROM sync_mirror WHERE target=?''',
                    [target],
                  )
                  .single['n']
              as int;
      if (size > 120 * 1024 * 1024) return null;
      final history = [
        for (final row in db.select(
          'SELECT value FROM sync_mirror WHERE target=?',
          [target],
        ))
          jsonDecode(row['value'] as String),
      ];
      return pack({'v': 1, 'seen': plan.seen, 'history': history});
    }, readOnly: true),
  );

  void acknowledge(String target, int seq, int snapshot, Set<String> blobs) =>
      _use(
        (db) => _transaction(db, () {
          db.execute(
            '''UPDATE sync_meta SET published=max(published,?),snapshot=max(snapshot,?),last_push=?
      WHERE target=?''',
            [seq, snapshot, DateTime.now().millisecondsSinceEpoch, target],
          );
          db.execute('DELETE FROM sync_outbox WHERE target=? AND seq<=?', [
            target,
            seq,
          ]);
          for (final hash in blobs) {
            db.execute('INSERT OR IGNORE INTO sync_known VALUES (?,?)', [
              target,
              hash,
            ]);
          }
        }),
      );

  // Called only while the chat is idle. Commit materialized rows, blobs,
  // history revision and read cursors together. No remote edit is enqueued.
  SyncCommit receive(String target, SyncDownload input, int expected) => _use(
    (db) => _transaction(db, () {
      if (_revision(db) != expected) throw StateError('本地对话已变更，请重试。');
      _flush(db, target);
      final plan = _plan(db, target);
      if (plan.seen.entries.any(
        (e) => e.key != plan.device && (input.seen[e.key] ?? 0) < e.value,
      )) {
        throw StateError('同步进度已变更。');
      }
      final touched = <String>{};
      final redirects = <String, String>{};
      final groups = <String, List<SyncJson>>{};
      for (final delta in input.deltas) {
        (groups[delta['id'] as String] ??= []).add(delta);
      }
      if (input.seed.isNotEmpty) {
        // A local message could have been saved during bootstrap. Replaying
        // the seed log against it is necessary to detect concurrent branches.
        if (plan.seen.isNotEmpty) {
          for (final row in input.seed.values) {
            if (row['log'] case final Map log) {
              (groups[row['id'] as String] ??= []).insertAll(0, [
                for (final item in log.values) item['change'] as SyncJson,
              ]);
            }
          }
        } else {
          _saveFamily(db, target, input.seed, {});
          touched.addAll(input.seed.keys);
        }
      }
      for (final entry in groups.entries) {
        final family = _family(db, target, entry.key);
        final old = {...family};
        applyDeltas(family, entry.value);
        for (final row in old.values) {
          if (row['deleted'] == true) continue;
          final id = row['id'] as String;
          final branch = branchForTips(
            family,
            entry.key,
            List<String>.from(row['tips']),
          );
          if (branch != null && branch != id) redirects[id] = branch;
        }
        _saveFamily(db, target, family, old.keys.toSet());
        touched.addAll([...old.keys, ...family.keys]);
      }
      for (final hash in input.blobs.keys) {
        db.execute('INSERT OR IGNORE INTO sync_known VALUES (?,?)', [
          target,
          hash,
        ]);
        for (final row in db.select(
          'SELECT id FROM sync_refs WHERE target=? AND hash=?',
          [target, hash],
        )) {
          touched.add(row['id'] as String);
        }
      }
      final updates = <String, Conversation>{};
      final blobs = {...input.blobs};
      var forks = 0;
      for (final id in touched) {
        final stored = db.select(
          'SELECT value FROM sync_mirror WHERE target=? AND id=?',
          [target, id],
        ).firstOrNull;
        if (stored == null) continue;
        final row = jsonDecode(stored['value'] as String) as SyncJson;
        if (row['deleted'] == true) continue;
        if (row['root'] != id && _project(db, id) == null) forks++;
        for (final f in fileRefs(row['messages'])) {
          final value = db.select(
            'SELECT bytes FROM attachments WHERE hash=?',
            [f.hash],
          ).firstOrNull;
          if (value != null) blobs[f.hash] = value['bytes'] as Uint8List;
        }
        // Restore only this device's matching reply versions after a merge.
        final replay = db.select(
          'SELECT payload FROM conversation_replay WHERE conversation_id=?',
          [id],
        ).firstOrNull?['payload'];
        updates[id] = Conversation(
          id: id,
          customTitle: row['customTitle'] as String?,
          pinned: row['pinned'] as bool,
          source: row['source'] as String?,
          extras: row['extras'] as SyncJson,
          createdAtMs: row['createdAtMs'] as int?,
          updatedAtMs: row['updatedAtMs'] as int?,
          messages: _messages(
            row['messages'] as List,
            blobs,
            _readReplay(replay),
          ),
        );
      }
      final removed = touched.difference(updates.keys.toSet());
      List<String>? sorted;
      if (touched.isNotEmpty) {
        final order = {
          for (final row in db.select(
            'SELECT id,updated_at_ms FROM conversations ORDER BY position',
          ))
            if (!removed.contains(row['id']))
              row['id'] as String: row['updated_at_ms'] as int? ?? 0,
          for (final item in updates.values) item.id: item.updatedAtMs ?? 0,
        };
        final index = {for (final (i, id) in order.keys.indexed) id: i};
        sorted = order.keys.toList()
          ..sort((a, b) {
            final recency = order[b]!.compareTo(order[a]!);
            return recency != 0 ? recency : index[a]!.compareTo(index[b]!);
          });
        _update(db, sorted, updates);
        db.execute('UPDATE history_state SET revision=revision+1');
      }
      final seen = {
        ...input.seen,
        if (plan.sequence > 0) plan.device: plan.sequence,
      };
      final revision = _revision(db);
      db.execute(
        'UPDATE sync_meta SET seen=?,revision=?,last_pull=? WHERE target=?',
        [
          jsonEncode(seen),
          revision,
          DateTime.now().millisecondsSinceEpoch,
          target,
        ],
      );
      return SyncCommit(sorted, updates, revision, touched, redirects, forks);
    }),
  );
}

class SyncCommit {
  const SyncCommit(
    this.order,
    this.updates,
    this.revision,
    this.touched,
    this.redirects,
    this.forks,
  );
  final List<String>? order;
  final Map<String, Conversation> updates;
  final int revision, forks;
  final Set<String> touched;
  final Map<String, String> redirects;
}
