// Preserve additive fields across read-modify-write, including nested values.
// Never merge a whole old record: removed keys (e.g. credentials) must stay gone.
Map<String, Object?> extraFields(Map record, Set<String> known) {
  final extra = <String, Object?>{};
  for (final key in record.keys) {
    if (key is String && !known.contains(key)) extra[key] = record[key];
  }
  return extra.isEmpty ? const {} : Map.unmodifiable(extra);
}
