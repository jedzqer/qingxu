import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:sqlite3/sqlite3.dart';

import '../domain/chat_models.dart';

const _databaseName = 'rikka_hub.db';
const _settingsName = 'settings.json';
const _maxSettingsBytes = 8 * 1024 * 1024;
const _maxDatabaseBytes = 512 * 1024 * 1024;
const _maxNodeBytes = 16 * 1024 * 1024;
const _maxConversations = 20000;
const _maxNodes = 200000;
const _maxCharacters = 48 * 1024 * 1024;

/// Reads the selected message branches. Neither the original ZIP nor the
/// application's own database is opened for writing.
Future<ImportedBackup> readRikkaHubBackup(
  String path, {
  bool includeProfiles = true,
}) => Isolate.run(() => _readBackup(path, includeProfiles));

ImportedBackup _readBackup(String path, bool includeProfiles) {
  try {
    final temp = Directory.systemTemp.createTempSync('qingxu-rikka-');
    try {
      final file = File.fromUri(temp.uri.resolve(_databaseName));
      final profiles = _extract(path, file, includeProfiles);
      if (!file.existsSync()) {
        return ImportedBackup(conversations: const [], profiles: profiles);
      }
      final db = sqlite3.open(
        file.uri.replace(query: 'immutable=1').toString(),
        uri: true,
        mode: OpenMode.readOnly,
      );
      try {
        db.execute('PRAGMA trusted_schema = OFF');
        db.execute('PRAGMA query_only = ON');
        return ImportedBackup(
          conversations: _readHistory(db),
          profiles: profiles,
        );
      } finally {
        db.close();
      }
    } finally {
      temp.deleteSync(recursive: true);
    }
  } catch (_) {
    // Parser exceptions may contain a message excerpt, file name or SQL data.
    throw const FormatException('无法读取 RikkaHub 备份，请检查备份格式和大小。');
  }
}

List<ApiProfile> _extract(String path, File destination, bool includeProfiles) {
  final input = InputFileStream(path);
  try {
    if (input.totalLength > 2 * 1024 * 1024 * 1024) {
      throw const FormatException();
    }
    // The directory reads local entries lazily. Only open the exact root files,
    // never an attachment, a symbolic link or a path chosen by the archive.
    final entries = <String, ZipFileHeader>{};
    var foundSettings = false;
    var count = 0;
    for (final header in ZipDirectory().headers(input, verify: true)) {
      if (++count > 50000) throw const FormatException();
      final name = header.filename;
      if (name != _databaseName && name != _settingsName) continue;
      if (name == _settingsName) {
        foundSettings = true;
        if (!includeProfiles) continue;
      }
      final database = name == _databaseName;
      if (entries.containsKey(name) ||
          header.externalFileAttributes >> 16 & 0xf000 == 0xa000 ||
          header.generalPurposeBitFlag & 1 != 0 ||
          header.compressionMethod != 0 && header.compressionMethod != 8 ||
          header.uncompressedSize < (database ? 512 : 2) ||
          header.uncompressedSize >
              (database ? _maxDatabaseBytes : _maxSettingsBytes)) {
        throw const FormatException();
      }
      entries[name] = header;
    }
    if (entries.isEmpty && !foundSettings) throw const FormatException();
    if (entries[_databaseName] case final header?) {
      final output = OutputFileStream(destination.path);
      try {
        _decodeEntry(header, output);
      } finally {
        output.closeSync();
      }
    }
    // Settings may contain credentials. Never extract them to a file.
    final settings = entries[_settingsName];
    if (settings == null) return const [];
    final memory = OutputMemoryStream();
    _decodeEntry(settings, memory);
    return _readProfiles(jsonDecode(utf8.decode(memory.getBytes())) as Map);
  } finally {
    input.closeSync();
  }
}

void _decodeEntry(ZipFileHeader header, OutputStream output) {
  final entry = header.file;
  if (entry == null || entry.flags & 1 != 0) throw const FormatException();
  // archive checks the streamed size against the declared bound and CRC.
  entry
    ..verify = true
    ..throwOnError = true
    ..decompress(output);
}

String _string(Object? value) => value is String ? value.trim() : '';

Iterable<Map> _objects(Object? value) =>
    value is List ? value.whereType<Map>() : const [];

bool _hasOverrides(Map value) =>
    value['providerOverwrite'] != null ||
    value['providerOverride'] != null ||
    ['customHeaders', 'customBodies', 'headers'].any((field) {
      final items = value[field];
      return items != null && !(items is List && items.isEmpty);
    });

ApiFormat? _providerFormat(Map provider) {
  if (_hasOverrides(provider)) return null;
  switch (provider['type']) {
    case 'openai':
      final responses =
          provider['useResponseApi'] == true ||
          provider['useResponsesApi'] == true;
      final path =
          provider[responses ? 'responsesPath' : 'chatCompletionsPath'];
      final standard = responses ? 'responses' : 'chat/completions';
      if (path != null && path != '/$standard' && path != standard) return null;
      return responses ? ApiFormat.responses : ApiFormat.chatCompletions;
    case 'google':
      if (provider['vertexAI'] == true ||
          provider['useServiceAccount'] == true ||
          provider['useInteractionsApi'] == true) {
        return null;
      }
      return ApiFormat.gemini;
    case 'claude':
      return ApiFormat.anthropic;
    default:
      return null;
  }
}

List<ApiProfile> _readProfiles(Map settings) {
  final assistantId = settings['assistantId'];
  final active = _objects(settings['assistants'])
      .where((a) => assistantId != null && a['id'] == assistantId)
      .firstOrNull?['chatModelId'];
  final global = settings['chatModelId'];
  final candidates = <({int rank, int order, ApiProfile profile})>[];
  for (final provider in _objects(settings['providers'])) {
    final format = _providerFormat(provider);
    if (format == null) continue;
    final raw = _string(provider['baseUrl']);
    if (raw.length > 2048 || RegExp(r'[\s\\]').hasMatch(raw)) continue;
    final base = raw.replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(base);
    final key = _string(provider['apiKey']);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.port > 65535 ||
        uri.port == 0 ||
        !ApiSettings.isValidBaseUrl(base) ||
        key.isEmpty ||
        key.length > 4096 ||
        RegExp(r'[^!-~]|[,|]').hasMatch(key)) {
      continue;
    }
    final name = _string(provider['name']);
    final enabled = (provider['enabled'] ?? true) == true;
    for (final model in _objects(provider['models'])) {
      final modelId = _string(model['modelId']);
      if (model['type'] != 'CHAT' ||
          modelId.isEmpty ||
          modelId.length > 512 ||
          _hasOverrides(model) ||
          model['baseUrl'] != null) {
        continue;
      }
      final id = model['id'];
      final priority = id != null && id == active
          ? 0
          : id != null && id == global
          ? 1
          : 2;
      final profile = ApiProfile(
        name: name.isEmpty || name.length > 256 || name.contains(key)
            ? uri.host
            : name,
        baseUrl: base,
        model: modelId,
        apiKey: key,
        format: format,
        enabled: enabled,
      );
      if (candidates.length >= 2000) throw const FormatException();
      candidates.add((
        rank: (enabled ? 0 : 3) + priority,
        order: candidates.length,
        profile: profile,
      ));
    }
  }
  candidates.sort(
    (a, b) => a.rank == b.rank
        ? a.order.compareTo(b.order)
        : a.rank.compareTo(b.rank),
  );
  final seen = <(ApiFormat, Uri, String)>{};
  return [
    for (final profile in candidates.map((item) => item.profile))
      if (seen.add((profile.format, Uri.parse(profile.baseUrl), profile.model)))
        profile,
  ];
}

typedef _Node = ({int index, ChatMessage message});

List<Conversation> _readHistory(Database db) {
  // Reject views and virtual tables before querying untrusted objects.
  final tables = db.select('''
    SELECT name FROM sqlite_schema WHERE type = 'table' AND rootpage > 0
      AND name IN ('ConversationEntity', 'message_node')
  ''');
  if (tables.length != 2) throw const FormatException();
  final groups = <String, List<_Node>>{};
  var chars = 0;
  var count = 0;
  // Stream individual nodes. Sorting small records in Dart avoids writing
  // temporary copies of the original JSON and embedded images to disk.
  final statement = db.prepare('''
    SELECT CASE WHEN length(id) <= 256 THEN id END AS id,
      CASE WHEN length(conversation_id) <= 256 THEN conversation_id END AS conversation_id,
      node_index, select_index,
      CASE WHEN length(CAST(messages AS BLOB)) <= $_maxNodeBytes
           THEN messages END AS messages
    FROM message_node
  ''');
  try {
    final cursor = statement.selectCursor();
    while (cursor.moveNext()) {
      if (++count > _maxNodes) throw const FormatException();
      final row = cursor.current;
      final message = _readMessage(row);
      if (message == null) continue;
      chars +=
          message.text.length +
          (message.id?.length ?? 0) +
          (message.modelId?.length ?? 0) +
          (message.createdAt?.length ?? 0);
      if (chars > _maxCharacters) throw const FormatException();
      final id = row['conversation_id'] as String;
      final group = groups.putIfAbsent(id, () => []);
      group.add((index: row['node_index'] as int, message: message));
    }
  } finally {
    statement.close();
  }

  final conversations = <Conversation>[];
  final rows = db.select('''
    SELECT CASE WHEN length(id) <= 256 THEN id END AS id,
      substr(title, 1, 1024) AS title, is_pinned, create_at, update_at
    FROM ConversationEntity ORDER BY update_at DESC LIMIT $_maxConversations + 1
  ''');
  if (rows.length > _maxConversations) throw const FormatException();
  for (final row in rows) {
    final id = row['id'] as String;
    final nodes = groups.remove(id);
    if (nodes == null) continue;
    nodes.sort((a, b) => a.index.compareTo(b.index));
    conversations.add(
      Conversation(
        id: 'rikkahub:$id',
        source: 'rikkahub',
        customTitle: row['title'] as String?,
        pinned: row['is_pinned'] == 1,
        createdAtMs: row['create_at'] as int?,
        updatedAtMs: row['update_at'] as int?,
        messages: nodes.map((node) => node.message),
      ),
    );
  }
  return conversations;
}

ChatMessage? _readMessage(Row row) {
  final messages = jsonDecode(row['messages'] as String) as List;
  final message = messages[row['select_index'] as int] as Map;
  final role = switch (message['role']) {
    'user' => MessageRole.user,
    'assistant' => MessageRole.assistant,
    _ => null,
  };
  if (role == null) return null;
  final text = <String>[];
  for (final part in message['parts'] as List) {
    switch (part) {
      case {'type': 'text', 'text': String value}:
        text.add(value.replaceAll(_inlineImage, '[图片]'));
      case {'type': 'image'}:
        text.add('[图片]');
      case {'type': 'document'}:
        text.add('[文档]');
      case {'type': 'audio'}:
        text.add('[音频]');
      case {'type': 'video'}:
        text.add('[视频]');
    }
  }
  final content = text.join('\n');
  if (content.trim().isEmpty) return null;
  return ChatMessage(
    role,
    content,
    id: message['id'] as String? ?? row['id'] as String,
    modelId: message['modelId'] as String?,
    createdAt: message['createdAt'] as String?,
  );
}

// Drop both Markdown image targets and standalone data URLs. Embedded images
// can dwarf the actual conversation and must not enter future model requests.
const _imageData = r'data:image/[-+.\w]+;base64,[\w+/=-]+';
final _inlineImage = RegExp(
  r'!\[[^\]\r\n]{0,1024}\]\(' + _imageData + r'\)|' + _imageData,
  caseSensitive: false,
);
