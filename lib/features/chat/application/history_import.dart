import '../domain/chat_models.dart';

typedef HistoryImport = ({List<Conversation> history, int added, int updated});

HistoryImport mergeHistory(
  List<Conversation> local,
  List<Conversation> incoming,
) {
  final history = {for (final item in local) item.id: item};
  final seen = <String>{};
  var updated = 0;
  for (final item in incoming) {
    if (!seen.add(item.id)) continue;
    final original = history[item.id];
    if (original == null) {
      history[item.id] = item;
    } else if (original.source == 'rikkahub' && item.source == 'rikkahub') {
      final enriched = _restoreVersions(original, item);
      if (enriched != null) {
        history[item.id] = enriched;
        updated++;
      }
    }
  }
  return (
    history: List.unmodifiable(history.values),
    added: history.length - local.length,
    updated: updated,
  );
}

// The old reader skipped nodes with no visible selected body, even when
// other versions had content. Match the imported prefix in order because
// RikkaHub can reuse a message id in more than one node.
Conversation? _restoreVersions(Conversation original, Conversation incoming) {
  final local = original.messages;
  final restored = <ChatMessage>[];
  var matched = 0;
  var changed = false;
  for (final node in incoming.messages) {
    final old = local.elementAtOrNull(matched);
    final first = old?.versions.first;
    if (node.interrupted &&
        old?.versions.any((v) => v.interrupted && v.id == node.id) != true) {
      restored.add(node);
      changed = true;
      continue;
    }
    if (old == null || first == null || first.id == null) return null;
    final versions = node.versions;
    bool same(ChatMessage v) =>
        v.id == first.id &&
        v.role == first.role &&
        _plainText(v.text) == _plainText(first.text);
    final match = same(node) ? node.selectedIndex : versions.indexWhere(same);
    if (match < 0) return null;
    matched++;
    // Preserve all local retries, selections and attachments. New locally
    // generated replies have no RikkaHub id.
    final localReplies = old.versions.skip(1);
    if (first.attachments.isNotEmpty ||
        localReplies.any((v) => v.id != null) ||
        versions.length == 1 && versions[match].attachments.isEmpty) {
      restored.add(old);
      continue;
    }
    final active = old.selectedIndex == 0
        ? match
        : versions.length + old.selectedIndex - 1;
    restored.add(
      ChatMessage.fromVersions(
        [...versions, ...localReplies],
        active,
        versionExtras: old.versionExtras,
      ),
    );
    changed = true;
  }
  if (!changed ||
      matched == 0 ||
      local.elementAtOrNull(matched)?.versions.first.id != null) {
    return null;
  }
  return original.withMessages([...restored, ...local.skip(matched)]);
}

final _placeholder = RegExp(r'\[(图片|文档|音频|视频)\]\n?');
String _plainText(String value) => value.replaceAll(_placeholder, '').trim();
