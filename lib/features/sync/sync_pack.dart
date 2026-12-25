import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'sync_merge.dart';

final devicePattern = RegExp(r'^[a-f0-9]{32}$');
final hashPattern = RegExp(r'^[a-f0-9]{64}$');

// Untrusted compressed responses must be bounded after decompression too.
class _LimitedSink implements Sink<List<int>> {
  final bytes = BytesBuilder(copy: false);
  @override
  void add(List<int> data) {
    if (bytes.length + data.length > 128 * 1024 * 1024) {
      throw const FormatException();
    }
    bytes.add(data);
  }

  @override
  void close() {}
}

Uint8List pack(SyncJson value) =>
    Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(value))));

SyncJson unpack(Uint8List data) {
  final sink = _LimitedSink();
  final decoder = gzip.decoder.startChunkedConversion(sink);
  for (var i = 0; i < data.length; i += 8192) {
    decoder.add(
      Uint8List.sublistView(data, i, (i + 8192).clamp(0, data.length)),
    );
  }
  decoder.close();
  final value = jsonDecode(utf8.decode(sink.bytes.takeBytes())) as SyncJson;
  if (value['v'] != 1) throw const FormatException();
  return value;
}

Map<String, int> readClock(dynamic json) {
  final clock = Map<String, int>.from(json as Map);
  for (final e in clock.entries) {
    if (!devicePattern.hasMatch(e.key) || e.value < 0 || e.value > 2147483647) {
      throw const FormatException();
    }
  }
  return clock;
}

class SyncPlan {
  SyncPlan(
    this.device,
    this.seen,
    this.published,
    this.snapshot,
    this.pending,
    this.lastPush,
    this.lastPull,
  );
  final String device;
  final Map<String, int> seen;
  final int published, snapshot, pending;
  final DateTime? lastPush, lastPull;
  int get sequence => seen[device] ?? 0;
}

// A snapshot can seed an empty replica only. Every subsequent operation is
// replayed once, after its observed parents, independently of listing order.
class SyncDownload {
  final List<SyncJson> deltas = [];
  final Map<String, SyncJson> seed = {};
  final Map<String, Uint8List> blobs = {};
  bool moreFiles = false;
  final Map<String, int> seen;
  SyncDownload(SyncPlan plan) : seen = {...plan.seen};

  void restore(
    SyncJson snapshot,
    String device,
    int sequence,
    Map<String, int> heads,
  ) {
    final clock = readClock(snapshot['seen']);
    if (seen.isNotEmpty ||
        clock[device] != sequence ||
        clock.entries.any((e) => (heads[e.key] ?? 0) < e.value)) {
      throw const FormatException();
    }
    for (final item in snapshot['history'] as List) {
      final id = item['id'] as String;
      if (id.isEmpty || seed.containsKey(id)) throw const FormatException();
      seed[id] = item as SyncJson;
    }
    validateSyncSnapshot(seed);
    seen.addAll(clock);
  }

  bool accept(SyncJson change, String device, int sequence) {
    final parents = readClock(change['parents']);
    if (change['device'] != device ||
        change['seq'] != sequence ||
        (parents[device] ?? 0) != sequence - 1 ||
        (seen[device] ?? 0) != sequence - 1) {
      throw const FormatException();
    }
    if (parents.entries.any((e) => (seen[e.key] ?? 0) < e.value)) return false;
    final changes = change['changes'] as List;
    if (changes.isEmpty) throw const FormatException();
    for (final (i, delta) in changes.indexed) {
      if (delta['event'] != '$device:$sequence:$i') {
        throw const FormatException();
      }
      deltas.add(delta as SyncJson);
    }
    seen[device] = sequence;
    return true;
  }
}

Iterable<({String hash, String mime})> fileRefs(Object? value) sync* {
  if (value is List) {
    for (final child in value) {
      yield* fileRefs(child);
    }
  } else if (value is Map) {
    if (value case {'hash': String hash, 'mimeType': String mime}) {
      if (!hashPattern.hasMatch(hash)) throw const FormatException();
      yield (hash: hash, mime: mime);
    }
    for (final child in value.values) {
      yield* fileRefs(child);
    }
  }
}
