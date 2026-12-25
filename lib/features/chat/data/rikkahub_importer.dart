import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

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
const _maxFileBytes = 32 * 1024 * 1024;
const _maxAttachmentBytes = 128 * 1024 * 1024;

/// Reads all message versions and their attachments. Neither the ZIP nor the
/// application's own database is opened for writing.
Future<ImportedBackup> readRikkaHubBackup(
  String path, {
  bool includeProfiles = true,
}) => Isolate.run(() => _readBackup(path, includeProfiles));

ImportedBackup _readBackup(String path, bool includeProfiles) {
  try {
    final temp = Directory.systemTemp.createTempSync('qingxu-rikka-');
    InputFileStream? input;
    try {
      input = InputFileStream(path);
      final attachments = _Attachments();
      final file = File.fromUri(temp.uri.resolve(_databaseName));
      final profiles = _extract(input, file, includeProfiles, attachments);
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
          conversations: _readHistory(db, attachments),
          profiles: profiles,
        );
      } finally {
        db.close();
      }
    } finally {
      input?.closeSync();
      temp.deleteSync(recursive: true);
    }
  } catch (_) {
    // Parser exceptions may contain a message excerpt, file name or SQL data.
    throw const FormatException('无法读取 RikkaHub 备份，请检查备份格式和大小。');
  }
}

List<ApiProfile> _extract(
  InputFileStream input,
  File destination,
  bool includeProfiles,
  _Attachments attachments,
) {
  if (input.totalLength > 2 * 1024 * 1024 * 1024) {
    throw const FormatException();
  }
  // Only the database is extracted to disk, under our own fixed name.
  // Uploads stay lazy until a message references the exact archive entry.
  final entries = <String, ZipFileHeader>{};
  var foundSettings = false;
  var count = 0;
  for (final header in ZipDirectory().headers(input, verify: true)) {
    if (++count > 50000) throw const FormatException();
    final name = header.filename;
    final upload = name.startsWith('upload/') && _safeName(name.substring(7));
    if (name != _databaseName && name != _settingsName && !upload) continue;
    if (name == _settingsName) {
      foundSettings = true;
      if (!includeProfiles) continue;
    }
    final database = name == _databaseName;
    final unsafe =
        header.externalFileAttributes >> 16 & 0xf000 == 0xa000 ||
        header.generalPurposeBitFlag & 1 != 0 ||
        header.compressionMethod != 0 && header.compressionMethod != 8;
    if (upload) {
      if (!unsafe &&
          header.uncompressedSize >= 0 &&
          header.uncompressedSize <= _maxFileBytes) {
        if (attachments.uploads.containsKey(name)) {
          throw const FormatException();
        }
        attachments.uploads[name] = header;
      }
      continue;
    }
    if (entries.containsKey(name) ||
        unsafe ||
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
      final inputs = model['inputModalities'];
      final abilities = model['abilities'];
      final profile = ApiProfile(
        name: name.isEmpty || name.length > 256 || name.contains(key)
            ? uri.host
            : name,
        baseUrl: base,
        model: modelId,
        apiKey: key,
        format: format,
        enabled: enabled,
        capabilities: ModelCapabilities(
          contextLength: ModelCapabilities.tokenLimit(model['contextLength']),
          vision: inputs is List && inputs.contains('IMAGE'),
          reasoning: abilities is List && abilities.contains('REASONING'),
          tools: abilities is List && abilities.contains('TOOL'),
        ),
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

List<Conversation> _readHistory(Database db, _Attachments attachments) {
  // Reject views and virtual tables before querying untrusted objects.
  final tables = db.select('''
    SELECT name FROM sqlite_schema WHERE type = 'table' AND rootpage > 0
      AND name IN ('ConversationEntity', 'message_node', 'managed_files')
  ''');
  final names = tables.map((row) => row['name']).toSet();
  if (!names.containsAll(['ConversationEntity', 'message_node'])) {
    throw const FormatException();
  }
  if (names.contains('managed_files')) attachments.readNames(db);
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
      final row = cursor.current;
      final messages = jsonDecode(row['messages'] as String) as List;
      count += messages.length;
      final selected = row['select_index'] as int;
      if (count > _maxNodes || selected < 0 || selected >= messages.length) {
        throw const FormatException();
      }
      final versions = <ChatMessage>[];
      var selectedIndex = 0;
      for (final (index, value) in messages.indexed) {
        final version = _readMessage(value as Map, row, attachments);
        if (version == null) continue;
        if (index == selected) selectedIndex = versions.length;
        versions.add(version);
        chars +=
            version.text.length +
            (version.id?.length ?? 0) +
            (version.modelId?.length ?? 0) +
            (version.createdAt?.length ?? 0);
        if (chars > _maxCharacters) throw const FormatException();
      }
      if (versions.isEmpty) continue;
      final message = ChatMessage.fromVersions(versions, selectedIndex);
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
    final nodes = groups.remove(id) ?? <_Node>[];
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

ChatMessage? _readMessage(Map message, Row row, _Attachments attachments) {
  final role = switch (message['role']) {
    'user' => MessageRole.user,
    'assistant' => MessageRole.assistant,
    _ => null,
  };
  if (role == null) return null;
  final text = <String>[];
  final files = <ChatAttachment>[];
  for (final part in message['parts'] as List) {
    switch (part) {
      case {'type': 'text', 'text': String value}:
        text.add(
          value.replaceAllMapped(_inlineImage, (match) {
            final data = match[1] ?? match[2]!;
            files.add(attachments.read({'url': data}, 'image'));
            return '[图片]';
          }),
        );
      case {'type': 'image' || 'document' || 'audio' || 'video'}:
        final type = part['type'] as String;
        final file = attachments.read(part, type);
        files.add(file);
        if (file.bytes == null) text.add('[${_labels[type]}]');
    }
  }
  final content = text.join('\n');
  return ChatMessage(
    role,
    content,
    interrupted: content.trim().isEmpty && files.isEmpty,
    attachments: List.unmodifiable(files),
    id: message['id'] as String? ?? row['id'] as String,
    modelId: message['modelId'] as String?,
    createdAt: message['createdAt'] as String?,
  );
}

const _imageData = r'(data:image/[-+.\w]+;base64,[\w+/=-]+)';
final _inlineImage = RegExp(
  r'!\[[^\]\r\n]{0,1024}\]\(' + _imageData + r'\)|' + _imageData,
  caseSensitive: false,
);
const _labels = {'image': '图片', 'document': '文档', 'audio': '音频', 'video': '视频'};

bool _safeName(String name) =>
    name.isNotEmpty &&
    name.length <= 256 &&
    name != '.' &&
    name != '..' &&
    !RegExp(r'[/\\:\u0000-\u001f]').hasMatch(name);

// Use only the basename of a RikkaHub upload. Never dereference URIs or
// resolve user-supplied paths against the local filesystem.
String? _uploadKey(String value) {
  if (value.length > 4096 || value.contains(r'\') || value.contains('..')) {
    return null;
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.host.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.scheme.isNotEmpty && uri.scheme != 'file') {
    return null;
  }
  final parts = uri.pathSegments;
  if (parts.length < 2 ||
      parts[parts.length - 2] != 'upload' ||
      !_safeName(parts.last)) {
    return null;
  }
  return 'upload/${parts.last}';
}

class _Attachments {
  final uploads = <String, ZipFileHeader>{};
  final _files = <String, Uint8List>{};
  final _details = <String, ({String name, String mime})>{};
  var _total = 0;
  var _count = 0;

  void readNames(Database db) {
    final columns = db
        .select('PRAGMA table_info(managed_files)')
        .map((row) => row['name'])
        .toSet();
    if (!columns.containsAll(['relative_path', 'display_name', 'mime_type'])) {
      return;
    }
    for (final row in db.select('''
      SELECT relative_path, display_name, mime_type FROM managed_files
        WHERE length(relative_path) <= 263 AND length(display_name) <= 256
          AND length(mime_type) <= 128 LIMIT 50000
    ''')) {
      final key = _string(row['relative_path']);
      if (uploads.containsKey(key)) {
        _details[key] = (
          name: _string(row['display_name']),
          mime: _string(row['mime_type']),
        );
      }
    }
  }

  ChatAttachment read(Map part, String type) {
    if (++_count > 50000) throw const FormatException();
    final url = _string(part['url']);
    final key = _uploadKey(url);
    final info = _details[key];
    final supplied = _string(part['fileName']);
    final name = _safeName(supplied)
        ? supplied
        : _safeName(info?.name ?? '')
        ? info!.name
        : key?.substring(7) ?? _labels[type]!;
    final embedded = _dataUrl.firstMatch(url);
    final mime =
        [embedded?[1], _string(part['mime']), info?.mime]
            .whereType<String>()
            .where((s) => s.length <= 128 && _mimeType.hasMatch(s))
            .firstOrNull
            ?.toLowerCase() ??
        switch (name.split('.').last.toLowerCase()) {
          'png' => 'image/png',
          'webp' => 'image/webp',
          'gif' => 'image/gif',
          'jpg' || 'jpeg' => 'image/jpeg',
          'pdf' => 'application/pdf',
          'txt' || 'md' || 'py' => 'text/plain',
          _ => type == 'image' ? 'image/unknown' : 'application/octet-stream',
        };
    Uint8List? bytes;
    if (embedded != null) {
      try {
        bytes = base64.decode(url.substring(embedded.end));
      } on FormatException {
        // A malformed data URL can still be represented as a missing file.
      }
      if (bytes != null) _reserve(bytes.length);
    } else if (key != null && uploads.containsKey(key)) {
      bytes = _files.putIfAbsent(key, () {
        final header = uploads[key]!;
        _reserve(header.uncompressedSize);
        final output = OutputMemoryStream(size: header.uncompressedSize);
        _decodeEntry(header, output);
        return output.getBytes();
      });
    }
    return ChatAttachment(name: name, mimeType: mime, bytes: bytes);
  }

  void _reserve(int length) {
    _total += length;
    if (_total > _maxAttachmentBytes) throw const FormatException();
  }
}

final _mimeType = RegExp(r'^[a-zA-Z0-9.+_-]+/[a-zA-Z0-9.+_-]+$');
final _dataUrl = RegExp(
  r'^data:([a-zA-Z0-9.+_-]+/[a-zA-Z0-9.+_-]+);base64,',
  caseSensitive: false,
);
