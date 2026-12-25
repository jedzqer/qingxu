import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as digest;
import 'package:cryptography/cryptography.dart';

/// A random 256-bit recovery key is transferred by the user, never by DAV.
/// Each resource is authenticated with its relative path as associated data.
class SyncCipher {
  SyncCipher(String encoded)
    : _bytes = encoded.isEmpty ? null : base64Url.decode(encoded);
  final Uint8List? _bytes;
  final _algorithm = AesGcm.with256bits();

  String blobName(String hash) {
    final bytes = _bytes;
    if (bytes == null) return hash;
    return digest.Hmac(
      digest.sha256,
      bytes,
    ).convert(utf8.encode('blob/$hash')).toString();
  }

  Future<Uint8List> encode(String path, Uint8List data) async {
    final bytes = _bytes;
    if (bytes == null) return data;
    final box = await _algorithm.encrypt(
      data,
      secretKey: SecretKey(bytes),
      aad: utf8.encode(path),
    );
    return box.concatenation();
  }

  Future<Uint8List> decode(String path, Uint8List data) async {
    final bytes = _bytes;
    if (bytes == null) return data;
    final box = SecretBox.fromConcatenation(
      data,
      nonceLength: _algorithm.nonceLength,
      macLength: _algorithm.macAlgorithm.macLength,
    );
    final result = await _algorithm.decrypt(
      box,
      secretKey: SecretKey(bytes),
      aad: utf8.encode(path),
    );
    return Uint8List.fromList(result);
  }
}
