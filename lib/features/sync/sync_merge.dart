import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';

typedef SyncJson = Map<String, dynamic>;

const _fields = {
  'customTitle',
  'pinned',
  'source',
  'createdAtMs',
  'updatedAtMs',
  'extras',
};

// Imported messages need not have IDs, and an importer can reuse the same ID
// at different positions. Compare complete nodes, independent of JSON key order.
bool _same(Object? a, Object? b) {
  if (a == b) return true;
  if (a is List && b is List && a.length == b.length) {
    for (var i = 0; i < a.length; i++) {
      if (!_same(a[i], b[i])) return false;
    }
    return true;
  }
  return a is Map &&
      b is Map &&
      a.length == b.length &&
      a.keys.every((key) => b.containsKey(key) && _same(a[key], b[key]));
}

String _digest(Object value) {
  Object? sort(Object? x) => switch (x) {
    Map m => SplayTreeMap<String, dynamic>.from({
      for (final key in m.keys) key: sort(m[key]),
    }),
    List l => l.map(sort).toList(),
    _ => x,
  };
  return sha256.convert(utf8.encode(jsonEncode(sort(value)))).toString();
}

List _versions(SyncJson node) => node['versions'] as List? ?? [node];

/// [before] is the last materialized sync row, [after] is the local database
/// projection. A regular append transmits just the new nodes. Retrying an
/// assistant sends only the added version, even for a long prior reply.
SyncJson? makeDelta(SyncJson? before, SyncJson? after, String eventId) {
  final deleted = before?['deleted'] == true;
  if (after == null && (before == null || deleted)) return null;
  final create = before == null || deleted;
  final delta = <String, dynamic>{
    'id': before?['root'] ?? before?['id'] ?? after!['id'],
    'event': eventId,
    'clock': (before?['clock'] as int? ?? 0) + 1,
    'parents': before?['tips'] ?? <String>[],
  };
  if (after == null) return delta..['deleted'] = true;
  final fields = {
    for (final key in _fields)
      if (create || !_same(before[key], after[key])) key: after[key],
  };
  if (fields.isNotEmpty) delta['fields'] = fields;
  final old = create ? const [] : before['messages'] as List;
  final next = after['messages'] as List;
  final edits = <String, dynamic>{};
  for (var i = 0; i < old.length && i < next.length; i++) {
    if (_same(old[i], next[i])) continue;
    final versions = _versions(old[i]);
    final incoming = _versions(next[i]);
    if (next[i]['versions'] != null &&
        versions.length <= incoming.length &&
        _same(versions, incoming.sublist(0, versions.length))) {
      edits['$i'] = {
        'extend': {
          ...next[i] as SyncJson,
          'versions': incoming.sublist(versions.length),
        },
      };
    } else {
      edits['$i'] = {'replace': next[i]};
    }
  }
  if (edits.isNotEmpty) delta['edits'] = edits;
  if (create || old.length != next.length || edits.isNotEmpty) {
    delta['length'] = next.length;
    if (next.length > old.length) delta['append'] = next.sublist(old.length);
  } else if (fields.isEmpty) {
    return null;
  }
  return delta;
}

String _stamp(SyncJson delta) =>
    '${delta['clock'].toString().padLeft(16, '0')}:${delta['event']}';

// Only metadata uses last-writer-wins. Logical clocks plus the unique event
// ID give every replica the same tie-break without comparing wall clocks.
class _Fields {
  final values = <String, dynamic>{};
  final stamps = <String, String>{};

  void add(String key, dynamic value, String stamp) {
    if (stamp.compareTo(stamps[key] ?? '') <= 0) return;
    values[key] = value;
    stamps[key] = stamp;
  }

  void absorb(_Fields other) {
    for (final key in other.values.keys) {
      add(key, other.values[key], other.stamps[key]!);
    }
  }
}

class _Line {
  final path = <String>[];
  final tips = <String>[];
  final messages = <dynamic>[];
  final fields = _Fields();
  bool deleted = false;

  _Line copy() {
    final line = _Line()..deleted = deleted;
    line.path.addAll(path);
    line.tips.addAll(tips);
    line.messages.addAll(messages);
    line.fields.absorb(fields);
    return line;
  }

  void advance(String key, SyncJson change) {
    path.add(key);
    tips
      ..clear()
      ..add(key);
    deleted = change['deleted'] == true;
    if (deleted) {
      messages.clear();
      return;
    }
    final edits = change['edits'] as Map? ?? const {};
    for (final entry in edits.entries) {
      final i = int.parse(entry.key);
      final edit = entry.value as SyncJson;
      final extend = edit['extend'] as SyncJson?;
      final node = extend == null
          ? edit['replace']
          : {
              ...extend,
              'versions': [
                ..._versions(messages[i]),
                ...extend['versions'] as List,
              ],
            };
      _checkNode(node);
      messages[i] = node;
    }
    final length = change['length'] as int;
    final append = change['append'] as List? ?? const [];
    messages.addAll(append);
    // Shorter branches are new conversations. A bad length must never
    // truncate accepted history in the middle of a pull.
    if (length != messages.length) throw const FormatException();
  }

  // Exact prefixes can come from two installations of the same backup. A
  // difference at an earlier node means the following context is distinct.
  bool join(_Line other) {
    if (deleted || other.deleted) return false;
    final next = other.messages;
    for (var i = 0; i < messages.length && i < next.length; i++) {
      if (_same(messages[i], next[i])) continue;
      if (i != messages.length - 1 || i != next.length - 1) return false;
      final a = messages[i] as SyncJson;
      final b = next[i] as SyncJson;
      final versions = [..._versions(a)];
      final incoming = _versions(b);
      if ([...versions, ...incoming].any((v) => v['role'] != 'assistant')) {
        return false;
      }
      for (final version in incoming) {
        if (!versions.any((old) => _same(old, version))) versions.add(version);
      }
      final active = incoming[b['selectedIndex'] ?? 0];
      messages[i] = {
        if (a['versions'] != null) ...a,
        if (b['versions'] != null) ...b,
        'versions': versions,
        'selectedIndex': versions.indexWhere((v) => _same(v, active)),
      };
    }
    if (next.length > messages.length) {
      messages.addAll(next.skip(messages.length));
    }
    tips.addAll(other.tips);
    fields.absorb(other.fields);
    return true;
  }
}

int _shared(_Line a, _Line b) {
  var i = 0;
  while (i < a.path.length && i < b.path.length && a.path[i] == b.path[i]) {
    i++;
  }
  return i;
}

int _compare(_Line a, _Line b) {
  final i = _shared(a, b);
  return a.path[i].compareTo(b.path[i]);
}

/// Keep the reader on their branch even if its ID changed during a fork.
/// An unseen continuation might have moved the old tips into the ancestry.
String? branchForTips(
  Map<String, SyncJson> history,
  String root,
  List<String> oldTips,
) {
  final log = history[root]?['log'] as Map?;
  if (log == null || oldTips.isEmpty) return null;
  final descendants = oldTips.toSet();
  for (final item in log.values) {
    if ((item['change']['parents'] as List).any(descendants.contains)) {
      descendants.add(item['key']);
    }
  }
  String? continuation;
  for (final row in history.values) {
    if (row['root'] != root || row['deleted'] == true) continue;
    final tips = row['tips'] as List;
    if (tips.any(oldTips.contains)) return row['id'];
    if (tips.any(descendants.contains)) continuation ??= row['id'];
  }
  return continuation;
}

void _checkNode(SyncJson node) {
  final versions = _versions(node);
  if (node.containsKey('versions')) {
    final index = node['selectedIndex'] as int;
    if (index < 0 || index >= versions.length) throw const FormatException();
  }
  for (final version in versions) {
    if (version is! SyncJson ||
        version['text'] is! String ||
        !const {
          'user',
          'assistant',
          'system',
          'tool',
        }.contains(version['role'])) {
      throw const FormatException();
    }
  }
}

/// Rebuild just this family from its compact edit log. The graph, not arrival
/// order, determines which branch keeps the original ID. Parent IDs remain
/// meaningful even if the sender continued editing before seeing another
/// device's fork, or a delete reached the receiver before an offline edit.
void applyDelta(Map<String, SyncJson> history, SyncJson delta) =>
    applyDeltas(history, [delta]);

/// A single replay for a pulled batch avoids repeatedly rebuilding a long
/// conversation one turn at a time. All deltas must share a family root.
void applyDeltas(Map<String, SyncJson> history, List<SyncJson> deltas) {
  if (deltas.isEmpty) return;
  try {
    final id = deltas.first['id'] as String;
    final root = history[id];
    final log = root?['log'] as Map? ?? const {};
    final events = <String, dynamic>{...log};
    for (final delta in deltas) {
      if (delta['id'] != id) throw const FormatException();
      final key = _checkChange(delta);
      final event = delta['event'] as String;
      if (events.containsKey(event)) {
        if (!_same(events[event]['change'], delta)) {
          throw const FormatException();
        }
        continue;
      }
      events[event] = {'key': key, 'change': delta};
    }
    if (events.length == log.length) return;
    final result = _render(id, events);
    for (final branch in result.keys) {
      if (history[branch] != null && history[branch]!['root'] != id) {
        throw const FormatException();
      }
    }
    history.removeWhere((_, row) => row['root'] == id);
    history.addAll(result);
  } on TypeError {
    throw const FormatException();
  } on RangeError {
    throw const FormatException();
  }
}

/// Do not trust the cached view (or its internal keys) of a downloaded
/// snapshot. Replay each family once, then check every derived branch.
void validateSyncSnapshot(Map<String, SyncJson> history) {
  try {
    var total = 0;
    for (final row in history.values) {
      final id = row['id'] as String;
      if (id != row['root']) continue;
      final events = row['log'] as SyncJson;
      for (final entry in events.entries) {
        final item = entry.value as SyncJson;
        final change = item['change'] as SyncJson;
        if (change['event'] != entry.key ||
            change['id'] != id ||
            _checkChange(change) != item['key']) {
          throw const FormatException();
        }
      }
      for (final entry in _render(id, events).entries) {
        if (!_same(entry.value, history[entry.key])) {
          throw const FormatException();
        }
        total++;
      }
    }
    if (total != history.length) throw const FormatException();
  } on TypeError {
    throw const FormatException();
  } on RangeError {
    throw const FormatException();
  }
}

String _checkChange(SyncJson delta) {
  final id = delta['id'] as String;
  final event = delta['event'] as String;
  final clock = delta['clock'] as int;
  final parents = List<String>.from(delta['parents']);
  final length = delta['length'] as int?;
  final deleted = delta['deleted'] as bool? ?? false;
  final fields = delta['fields'] as Map? ?? const {};
  if (id.isEmpty ||
      id.length > 1024 ||
      event.isEmpty ||
      event.length > 256 ||
      clock < 1 ||
      clock > 9007199254740991 ||
      !fields.keys.every(_fields.contains) ||
      fields['source'] is! String? ||
      fields['customTitle'] is! String? ||
      fields['pinned'] is! bool? ||
      fields['extras'] is! SyncJson? ||
      fields['createdAtMs'] is! int? ||
      fields['updatedAtMs'] is! int? ||
      parents.toSet().length != parents.length ||
      parents.isEmpty && length == null ||
      delta.containsKey('length') &&
          (length == null || length < 0 || deleted) ||
      length == null &&
          (delta.containsKey('edits') || delta.containsKey('append')) ||
      length == null && !deleted && fields.isEmpty) {
    throw const FormatException();
  }
  final append = delta['append'] as List? ?? const [];
  if (parents.isEmpty &&
      (length != append.length || delta.containsKey('edits'))) {
    throw const FormatException();
  }
  for (final node in append) {
    _checkNode(node);
  }
  // Equal imported histories have a shared starting point, even if their
  // titles or pin states differ. Their later deletes therefore work too.
  return parents.isEmpty
      ? 'i${_digest(append)}'
      : deleted
      ? 'd${_digest(parents..sort())}'
      : 'e$event';
}

Map<String, SyncJson> _render(String id, SyncJson events) {
  var clock = 0;
  final remaining = <String, int>{};
  final metadata = <String, _Fields>{};
  final changes = <String, SyncJson>{};
  for (final item in events.values) {
    final change = item['change'] as SyncJson;
    final prev = change['parents'] as List;
    final revision = change['clock'] as int;
    if (revision > clock) clock = revision;
    if (prev.any((p) => !changes.containsKey(p))) throw const FormatException();
    final action = change.containsKey('length') || change['deleted'] == true;
    if (action && !changes.containsKey(item['key'])) {
      changes[item['key']] = change;
      for (final parent in prev) {
        remaining[parent] = (remaining[parent] ?? 0) + 1;
      }
    }
    for (final target in action ? [item['key']] : prev) {
      final state = metadata.putIfAbsent(target, _Fields.new);
      final stamp = _stamp(change);
      final patch = change['fields'] as Map? ?? const {};
      for (final entry in patch.entries) {
        state.add(entry.key, entry.value, stamp);
      }
    }
  }
  final frontier = <String, _Line>{};
  for (final entry in changes.entries) {
    final change = entry.value;
    final bases = <_Line>[];
    for (final parent in change['parents'] as List) {
      final line = frontier[parent];
      if (line == null) throw const FormatException();
      // Linear histories own their prefix. Copy only at actual forks.
      if (remaining[parent] == 1) {
        frontier.remove(parent);
        bases.add(line);
      } else {
        remaining[parent] = remaining[parent]! - 1;
        bases.add(line.copy());
      }
    }
    bases.sort(_compare);
    final line = bases.firstOrNull ?? _Line();
    for (final other in bases.skip(1)) {
      if (!line.join(other)) throw const FormatException();
    }
    line.advance(entry.key, change);
    line.fields.absorb(metadata[entry.key]!);
    frontier[entry.key] = line;
  }
  final lines = <_Line>[];
  for (final line in frontier.values.toList()..sort(_compare)) {
    if (!lines.any((old) => old.join(line))) lines.add(line);
  }
  final result = <String, SyncJson>{};
  for (final (i, line) in lines.indexed) {
    final fork = i == 0 ? null : line.path[_shared(lines[i - 1], line)];
    final branch = fork == null ? id : 'fork:${_digest([id, fork])}';
    final values = line.fields.values;
    if (fork != null &&
        !line.deleted &&
        (line.fields.stamps['customTitle'] ?? '').compareTo(
              _stamp(changes[fork]!),
            ) <=
            0) {
      final restored = lines.any(
        (other) =>
            other.deleted && _shared(other, line) == other.path.length - 1,
      );
      final title =
          values['customTitle'] ?? line.messages.firstOrNull?['text'] ?? '对话';
      final prefix = String.fromCharCodes((title as String).runes.take(30));
      values['customTitle'] = restored ? '$prefix（已恢复）' : '$prefix（冲突副本）';
    }
    result[branch] = {
      ...values,
      'id': branch,
      'root': id,
      'clock': clock,
      'tips': line.tips,
      'messages': line.messages,
      if (line.deleted) 'deleted': true,
      if (i == 0) 'log': events,
    };
  }
  return result;
}
