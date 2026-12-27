import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../chat/domain/chat_models.dart';
import '../domain/decision.dart';

class LocalDecisionStore implements DecisionStore {
  const LocalDecisionStore({this.directory});

  final String? directory;

  Future<T> _run<T>(T Function(Database db) operation) async {
    final path = directory ?? (await getApplicationSupportDirectory()).path;
    return Isolate.run(() {
      Directory(path).createSync(recursive: true);
      final db = sqlite3.open('$path/decision-history.sqlite3');
      try {
        db.execute('PRAGMA busy_timeout = 5000');
        db.execute('PRAGMA foreign_keys = ON');
        db.execute('PRAGMA secure_delete = ON');
        db.execute('''
          CREATE TABLE IF NOT EXISTS decisions (
            id INTEGER PRIMARY KEY AUTOINCREMENT, created_at INTEGER NOT NULL,
            question TEXT NOT NULL, mode TEXT NOT NULL,
            draft TEXT NOT NULL, results TEXT NOT NULL
          )
        ''');
        db.execute('''
          CREATE TABLE IF NOT EXISTS decision_photos (
            decision_id INTEGER NOT NULL REFERENCES decisions(id) ON DELETE CASCADE,
            position INTEGER NOT NULL, name TEXT NOT NULL, mime_type TEXT NOT NULL,
            data BLOB NOT NULL, PRIMARY KEY (decision_id, position)
          )
        ''');
        return operation(db);
      } finally {
        db.close();
      }
    });
  }

  static const _summaryColumns = '''
    id, created_at, question, mode,
      (SELECT count(*) FROM decision_photos WHERE decision_id = decisions.id) AS photo_count
  ''';

  @override
  Future<void> save(DecisionDraft draft, DecisionOutcome outcome) {
    final createdAt = DateTime.now().millisecondsSinceEpoch;
    final results = [
      for (final result in outcome.results)
        {'label': result.label, 'probability': result.probability},
    ];
    return _run(
      (db) => _transaction(db, () {
        db.execute(
          'INSERT INTO decisions (created_at, question, mode, draft, results) VALUES (?, ?, ?, ?, ?)',
          [
            createdAt,
            draft.question,
            draft.mode.name,
            jsonEncode({
              'situation': draft.situation,
              'yes': draft.yes,
              'no': draft.no,
              'items': [
                for (final item in draft.items)
                  {
                    'id': item.id,
                    'label': item.label,
                    'when': item.when,
                    'whenNot': item.whenNot,
                  },
              ],
            }),
            jsonEncode(
              outcome.score == null
                  ? results
                  : {'score': outcome.score, 'results': results},
            ),
          ],
        );
        final id = db.lastInsertRowId;
        for (final (index, photo) in draft.photos.indexed) {
          db.execute(
            'INSERT INTO decision_photos (decision_id, position, name, mime_type, data) VALUES (?, ?, ?, ?, ?)',
            [id, index, photo.name, photo.mimeType, photo.bytes],
          );
        }
      }),
    );
  }

  @override
  Future<List<DecisionSummary>> list() => _run(
    (db) => [
      for (final row in db.select(
        'SELECT $_summaryColumns FROM decisions ORDER BY created_at DESC, id DESC',
      ))
        _summary(row),
    ],
  );

  @override
  Future<DecisionRecord?> read(int id) => _run(
    (db) => _transaction(db, () {
      final row = db.select(
        'SELECT $_summaryColumns, draft, results FROM decisions WHERE id = ?',
        [id],
      ).firstOrNull;
      if (row == null) return null;
      final summary = _summary(row);
      final input = jsonDecode(row['draft'] as String) as Map;
      final output = jsonDecode(row['results'] as String);
      // Older records stored just the list of probabilities.
      final results = (output is Map ? output['results'] : output) as List;
      return (
        summary: summary,
        draft: DecisionDraft(
          mode: summary.mode,
          question: summary.question,
          situation: input['situation'] as String,
          yes: input['yes'] as String,
          no: input['no'] as String,
          items: [
            for (final item in input['items'] as List)
              (
                id: item['id'] as int,
                label: item['label'] as String,
                when: item['when'] as String,
                whenNot: item['whenNot'] as String,
              ),
          ],
          photos: [
            for (final photo in db.select(
              'SELECT name, mime_type, data FROM decision_photos WHERE decision_id = ? ORDER BY position',
              [id],
            ))
              ChatAttachment(
                name: photo['name'] as String,
                mimeType: photo['mime_type'] as String,
                bytes: photo['data'] as Uint8List,
              ),
          ],
        ),
        outcome: DecisionOutcome([
          for (final result in results)
            (
              label: result['label'] as String,
              probability: (result['probability'] as num).toDouble(),
            ),
        ], score: output is Map ? (output['score'] as num?)?.toDouble() : null),
      );
    }),
  );

  @override
  Future<void> delete(int id) =>
      _run((db) => db.execute('DELETE FROM decisions WHERE id = ?', [id]));

  @override
  Future<void> clear() => _run((db) => db.execute('DELETE FROM decisions'));

  static DecisionSummary _summary(Row row) => (
    id: row['id'] as int,
    createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
    mode: DecisionMode.values.byName(row['mode'] as String),
    question: row['question'] as String,
    photoCount: row['photo_count'] as int,
  );

  static T _transaction<T>(Database db, T Function() operation) {
    db.execute('BEGIN');
    try {
      final result = operation();
      db.execute('COMMIT');
      return result;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }
}
