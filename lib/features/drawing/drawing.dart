import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:path_provider/path_provider.dart';

import '../chat/domain/chat_models.dart';
import '../chat/domain/model_client.dart';
import 'drawing_client.dart';

class Drawing {
  const Drawing({
    required this.id,
    required this.prompt,
    required this.createdAt,
    required this.model,
    required this.aspectRatio,
    required this.quality,
  });
  final String id, prompt, model, aspectRatio, quality;
  final DateTime createdAt;
  Map<String, String> toJson() => {
    'prompt': prompt,
    'model': model,
    'aspectRatio': aspectRatio,
    'quality': quality,
    'createdAt': createdAt.toIso8601String(),
  };
}

Future<Uint8List> readDrawing(String id) => const DrawingService().read(id);

class DrawingService {
  const DrawingService({this._directory});
  final Directory? _directory;
  static final _valid = RegExp(r'^[a-f0-9]{32}$');
  Future<Directory> _root() async =>
      _directory ??
      Directory('${(await getApplicationSupportDirectory()).path}/drawings');
  Future<File> _file(String id, String suffix) async {
    if (!_valid.hasMatch(id)) throw const FormatException();
    return File('${(await _root()).path}/$id.$suffix');
  }

  Future<Uint8List> read(String id) async =>
      (await _file(id, 'img')).readAsBytes();
  Future<void> delete(String id) async {
    for (final suffix in ['img', 'json']) {
      final file = await _file(id, suffix);
      if (await file.exists()) await file.delete();
    }
  }

  Future<List<Drawing>> history() async {
    final root = await _root();
    if (!await root.exists()) return [];
    final entries = <Drawing>[];
    await for (final file in root.list(followLinks: false)) {
      if (file is! File || !file.path.endsWith('.json')) continue;
      final id = file.uri.pathSegments.last.split('.').first;
      if (!_valid.hasMatch(id) || file.uri.pathSegments.last != '$id.json') {
        continue;
      }
      try {
        if (jsonDecode(await file.readAsString()) case {
          'prompt': String prompt,
          'model': String model,
          'createdAt': String created,
          'aspectRatio': String ratio,
          'quality': String quality,
        }) {
          if (await (await _file(id, 'img')).exists()) {
            entries.add(
              Drawing(
                id: id,
                prompt: prompt,
                model: model,
                aspectRatio: ratio,
                quality: quality,
                createdAt: DateTime.parse(created),
              ),
            );
          }
        }
      } on FormatException {
        continue;
      } on FileSystemException {
        continue;
      }
    }
    return entries..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Future<Drawing> generate(
    ApiProfile profile,
    String prompt,
    ChatCancellation cancellation, {
    String aspectRatio = '1:1',
    String quality = 'auto',
  }) async {
    cancellation.check();
    if (!profile.canDraw) throw const ChatException('请先配置可用的画图模型。');
    prompt = prompt.trim();
    if (prompt.isEmpty || prompt.runes.length > 4000) {
      throw const ChatException('请输入 1 至 4000 字的画图提示词。');
    }
    if (!drawingSizes.containsKey(aspectRatio) ||
        !const {'auto', 'low', 'medium', 'high'}.contains(quality)) {
      throw const ChatException('请检查画图参数。');
    }
    if (ApiProfile.isOpenRouterEndpoint(profile.baseUrl)) quality = 'auto';
    final bytes = await requestDrawing(
      profile,
      prompt,
      aspectRatio,
      quality,
      cancellation,
    );
    cancellation.check();
    await _validate(bytes);
    cancellation.check();
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final entry = Drawing(
      id: id,
      prompt: prompt,
      createdAt: DateTime.now().toUtc(),
      model: profile.model,
      aspectRatio: aspectRatio,
      quality: quality,
    );
    try {
      await (await _root()).create(recursive: true);
      await (await _file(id, 'img')).writeAsBytes(bytes, flush: true);
      cancellation.check();
      await (await _file(
        id,
        'json',
      )).writeAsString(jsonEncode(entry), flush: true);
      cancellation.check();
      return entry;
    } catch (_) {
      try {
        await delete(id);
      } on FileSystemException {
        /* Best effort. */
      }
      cancellation.check();
      throw const ChatException('无法保存画图记录，请检查本机可用空间。');
    }
  }

  Future<void> _validate(Uint8List bytes) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          if (descriptor.width * descriptor.height > 32000000) {
            throw const FormatException();
          }
        } finally {
          descriptor.dispose();
        }
      } finally {
        buffer.dispose();
      }
    } catch (_) {
      throw const ChatException('未收到有效图片或图片尺寸过大。');
    }
  }
}
