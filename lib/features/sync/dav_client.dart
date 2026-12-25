import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

import 'sync_cipher.dart';
import 'sync_config.dart';
import 'sync_pack.dart';

class DavException implements Exception {
  const DavException(this.message);
  final String message;
}

class DavMissing extends DavException {
  const DavMissing() : super('云端记录缺失，请稍后重试。');
}

class DavClient {
  DavClient(SyncConfig config)
    : _server = Uri.parse(config.url),
      _cipher = SyncCipher(config.encryptionKey),
      _path = [
        ...config.directory.split('/').where((p) => p.isNotEmpty),
        config.namespace,
      ],
      _auth = base64Encode(
        utf8.encode([config.username, config.secret].join(':')),
      ) {
    final error = config.validate();
    if (error != null) throw DavException(error);
  }
  final Uri _server;
  final String _auth;
  final List<String> _path;
  final SyncCipher _cipher;
  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  final snapshots = <String, int>{};
  final _created = <Uri>{};
  static const _limit = 32 * 1024 * 1024;
  void close() => _http.close(force: true);

  Uri _uri(List<String> path) => _server.replace(
    pathSegments: [..._server.pathSegments.where((s) => s.isNotEmpty), ...path],
  );

  Future<(int, Uint8List)> _request(
    String method,
    Uri uri, {
    Uint8List? body,
    int limit = 65536,
    String? depth,
  }) async {
    try {
      final req = await _http
          .openUrl(method, uri)
          .timeout(const Duration(seconds: 20));
      req.followRedirects = false;
      req.headers.set(HttpHeaders.authorizationHeader, 'Basic $_auth');
      req.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      if (depth != null) {
        req.headers.set('Depth', depth);
        req.headers.contentType = ContentType(
          'application',
          'xml',
          charset: 'utf-8',
        );
        body = Uint8List.fromList(
          utf8.encode(
            '<D:propfind xmlns:D="DAV:"><D:prop><D:resourcetype/></D:prop></D:propfind>',
          ),
        );
      } else if (body != null) {
        req.headers.contentType = ContentType.binary;
      }
      req.contentLength = body?.length ?? 0;
      if (body != null) req.add(body);
      final res = await req.close().timeout(const Duration(seconds: 90));
      final code = res.statusCode;
      final buffer = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(const Duration(seconds: 30))) {
        if (buffer.length + chunk.length > limit) {
          throw const DavException('服务器响应过大，已停止同步。');
        }
        buffer.add(chunk);
      }
      if (code == 401 || code == 403) {
        throw const DavException('WebDAV 认证失败或没有访问权限。');
      }
      if (code >= 300 && code < 400) {
        throw const DavException('请填写重定向后的 WebDAV 地址。');
      }
      return (code, buffer.takeBytes());
    } on DavException {
      rethrow;
    } on HandshakeException {
      throw const DavException('服务器证书验证失败。');
    } catch (_) {
      throw const DavException('无法连接 WebDAV，请检查网络和服务器地址。');
    }
  }

  Never _error(int code) {
    if (code == 404) throw const DavMissing();
    throw DavException('WebDAV 请求失败（HTTP $code）。');
  }

  Future<List<String>> _list(Uri uri, String depth) async {
    final (code, data) = await _request(
      'PROPFIND',
      uri,
      depth: depth,
      limit: 2 * 1024 * 1024,
    );
    if (code != 207) _error(code);
    final xml = utf8.decode(data);
    if (xml.contains('<!DOCTYPE')) throw const FormatException();
    final document = XmlDocument.parse(xml);
    if (document.rootElement.name.local != 'multistatus') {
      throw const FormatException();
    }
    // Never use hrefs as request destinations. Only take a validated device
    // identifier; every GET is built against the configured origin and path.
    return [
      for (final response in document.rootElement.childElements)
        if (response.name.local == 'response')
          for (final child in response.childElements)
            if (child.name.local == 'href') child.innerText,
    ];
  }

  Future<void> testConnection() async {
    if ((await _list(_uri(['']), '0')).isEmpty) {
      throw const DavException('请检查 WebDAV 根目录。');
    }
  }

  Future<Map<String, int>> heads() async {
    final uri = _uri([..._path, 'devices', '']);
    final result = <String, int>{};
    snapshots.clear();
    late final List<String> paths;
    try {
      paths = await _list(uri, '1');
    } on DavMissing {
      return result;
    }
    final devices = <String>{};
    for (final path in paths) {
      final id = Uri.tryParse(path)?.pathSegments
          .where((p) => p.isNotEmpty)
          .lastOrNull;
      if (id != null && devicePattern.hasMatch(id)) devices.add(id);
    }
    if (devices.length > 256) throw const FormatException();
    for (final id in devices) {
      try {
        final json = jsonDecode(
          utf8.decode(await _get('devices/$id/head.json', limit: 65536)),
        );
        final seq = json['seq'] as int;
        if (json['v'] != 1 ||
            json['device'] != id ||
            seq < 1 ||
            seq > 2147483647) {
          throw const FormatException();
        }
        if (json['snapshot'] case final int snapshot) {
          if (snapshot < 1 || snapshot > seq) throw const FormatException();
          snapshots[id] = snapshot;
        }
        result[id] = seq;
      } on DavMissing {
        // A first-time writer may have created its folder but not committed.
      }
    }
    return result;
  }

  Future<Uint8List> _get(String path, {int limit = _limit}) async {
    final (code, bytes) = await _request(
      'GET',
      _uri([..._path, ...path.split('/')]),
      limit: limit + 28,
    );
    if (code != 200) _error(code);
    return _cipher.decode(path, bytes);
  }

  Future<void> _put(String path, Uint8List bytes, {int limit = _limit}) async {
    if (bytes.length > limit) throw const DavException('单个同步文件过大。');
    final data = await _cipher.encode(path, bytes);
    final parts = [..._path, ...path.split('/')];
    final uri = _uri(parts);
    var (code, _) = await _request('PUT', uri, body: data);
    if (code == 404 || code == 409) {
      for (var i = 1; i < parts.length; i++) {
        final folder = _uri([...parts.take(i), '']);
        if (_created.contains(folder)) continue;
        final (status, _) = await _request('MKCOL', folder);
        if (!const {200, 201, 204, 405}.contains(status)) _error(status);
        _created.add(folder);
      }
      code = (await _request('PUT', uri, body: data)).$1;
    }
    if (!const {200, 201, 204}.contains(code)) _error(code);
  }

  Future<void> publishHead(String device, int seq, {int? snapshot}) => _put(
    'devices/$device/head.json',
    Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'v': 1,
          'device': device,
          'seq': seq,
          'snapshot': ?snapshot,
        }),
      ),
    ),
  );
  Future<Uint8List> readChange(String device, int seq) =>
      _get('devices/$device/changes/$seq.gz');
  Future<void> putChange(String device, int seq, Uint8List bytes) =>
      _put('devices/$device/changes/$seq.gz', bytes);
  // Keep at most two bootstrap snapshots per device. The append-only changes
  // remain authoritative if a reader races with rotation.
  String _snapshot(String device, int seq) =>
      'devices/$device/snapshots/${(seq ~/ 100) % 2}.gz';
  Future<Uint8List> readSnapshot(String device, int seq) =>
      _get(_snapshot(device, seq));
  Future<void> putSnapshot(String device, int seq, Uint8List bytes) =>
      _put(_snapshot(device, seq), bytes);
  String _blob(String hash) {
    if (!hashPattern.hasMatch(hash)) throw const FormatException();
    return 'attachments/${_cipher.blobName(hash)}';
  }

  Future<void> putBlob(String hash, Uint8List bytes) async {
    if (sha256.convert(bytes).toString() != hash) throw const FormatException();
    await _put(_blob(hash), bytes);
  }

  Future<Uint8List> readBlob(String hash) async {
    final bytes = await _get(_blob(hash));
    if (sha256.convert(bytes).toString() != hash) throw const FormatException();
    return bytes;
  }
}
