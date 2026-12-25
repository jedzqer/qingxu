import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

class SyncConfig {
  const SyncConfig({
    this.enabled = false,
    this.url = '',
    this.directory = 'Qingxu',
    this.username = '',
    this.secret = '',
    this.autoPull = true,
    this.autoPush = true,
    this.images = true,
    this.files = true,
    this.wifiOnly = false,
    this.pullOnResume = false,
    this.encryptionKey = '',
  });

  final String url, directory, username, secret;
  final bool enabled, autoPull, autoPush, images, files;
  final bool wifiOnly, pullOnResume;
  final String encryptionKey;

  static String generateKey() {
    final random = Random.secure();
    return base64Url.encode(List.generate(32, (_) => random.nextInt(256)));
  }

  String get namespace => encryptionKey.isEmpty
      ? 'v1'
      : 'encrypted-v1-${sha256.convert(utf8.encode(encryptionKey)).toString().substring(0, 24)}';

  String? validate() {
    if (encryptionKey.isNotEmpty) {
      try {
        final bytes = base64Url.decode(encryptionKey);
        if (bytes.length != 32 || base64Url.encode(bytes) != encryptionKey) {
          throw const FormatException();
        }
      } on FormatException {
        return '请粘贴完整的同步密钥，或生成新的密钥。';
      }
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.scheme != 'https' &&
            !(uri.scheme == 'http' &&
                const {'127.0.0.1', '::1', 'localhost'}.contains(uri.host))) {
      return '请填写完整的 HTTPS WebDAV 地址，不含账号、密码、查询参数或片段。';
    }
    if (directory.split('/').every((p) => p.isEmpty) ||
        directory.split('/').any((s) => s == '..' || s == '.') ||
        RegExp(r'[\\?#%\x00-\x1f]').hasMatch(directory)) {
      return '请填写有效的远程目录。';
    }
    if (username.trim().isEmpty ||
        username.contains(':') ||
        secret.isEmpty ||
        RegExp(r'[\x00-\x1f]').hasMatch(username + secret)) {
      return '请填写 WebDAV 用户名和密码或应用授权码。';
    }
    return null;
  }

  // Credentials never enter the conversation database. Rotating a secret
  // keeps the same device, unlike switching account or server.
  String get target => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            url.replaceFirst(RegExp(r'/+$'), ''),
            username,
            directory.split('/').where((p) => p.isNotEmpty).toList(),
            namespace,
          ]),
        ),
      )
      .toString();

  bool transfers(String mime) => mime.startsWith('image/') ? images : files;

  String encode() => jsonEncode({
    'version': 1,
    'enabled': enabled,
    'url': url,
    'directory': directory,
    'username': username,
    'secret': secret,
    'autoPull': autoPull,
    'autoPush': autoPush,
    'images': images,
    'files': files,
    'wifiOnly': wifiOnly,
    'pullOnResume': pullOnResume,
    'encryptionKey': encryptionKey,
  });

  factory SyncConfig.decode(String value) {
    final map = jsonDecode(value);
    if (map['version'] != 1) throw const FormatException();
    return SyncConfig(
      enabled: map['enabled'] == true,
      url: map['url'],
      directory: map['directory'],
      username: map['username'],
      secret: map['secret'],
      autoPull: map['autoPull'] == true,
      autoPush: map['autoPush'] == true,
      images: map['images'] == true,
      files: map['files'] == true,
      wifiOnly: map['wifiOnly'] == true,
      pullOnResume: map['pullOnResume'] == true,
      encryptionKey: map['encryptionKey'] as String? ?? '',
    );
  }
}
