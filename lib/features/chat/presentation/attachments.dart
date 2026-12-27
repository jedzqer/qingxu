import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../application/attachment_policy.dart';
import '../domain/chat_models.dart';
import '../domain/model_client.dart';

/// Returns only the newly picked files. Cancellation leaves the draft intact.
Future<List<ChatAttachment>> pickAttachments(
  BuildContext context, {
  List<ChatAttachment> existing = const [],
  int limit = maxAttachments,
  bool imagesOnly = false,
}) async {
  List<PlatformFile> picked = const [];
  try {
    // Android's MIME filters can hide source files with unknown extensions.
    picked = await FilePicker.pickFiles(
      dialogTitle: imagesOnly ? '选择情景图片' : '选择图片、PDF 或文本文件',
      type: imagesOnly
          ? FileType.image
          : Platform.isAndroid
          ? FileType.any
          : FileType.custom,
      allowedExtensions: imagesOnly || Platform.isAndroid
          ? null
          : attachmentExtensions,
      compressionQuality: imagesOnly ? 60 : 0,
    );
    if (picked.isEmpty) return const [];
    if (picked.length + existing.length > limit) {
      throw ChatException(
        imagesOnly ? '最多添加 $limit 张图片。' : '每条消息最多添加 $limit 个附件。',
      );
    }
    final added = <ChatAttachment>[];
    for (final file in picked) {
      final type = attachmentMimeType(file.extension?.toLowerCase());
      if (imagesOnly && type != 'image/jpeg' && type != 'image/png') {
        throw const ChatException('请选择 JPG 或 PNG 图片。');
      }
      if (type == null) {
        throw const ChatException('支持 JPG、PNG、WebP、PDF 和 UTF-8 文本或代码文件。');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in file.readAsByteStream()) {
        if (bytes.length + chunk.length > maxAttachmentBytes) {
          throw const ChatException('单个附件不能超过 5 MB。');
        }
        bytes.add(chunk);
      }
      added.add(
        ChatAttachment(
          name: file.name,
          mimeType: type,
          bytes: bytes.takeBytes(),
        ),
      );
      validateAttachments([...existing, ...added]);
    }
    return added;
  } catch (error) {
    if (context.mounted) {
      _notice(
        context,
        error is ChatException ? error.message : '无法读取附件，请重新选择。',
      );
    }
    return const [];
  } finally {
    if (Platform.isAndroid) {
      for (final file in picked) {
        try {
          final cache = await (await getTemporaryDirectory())
              .resolveSymbolicLinks();
          final copy = File(await File(file.path!).resolveSymbolicLinks());
          if (copy.path.startsWith('$cache/file_picker/')) await copy.delete();
        } catch (_) {
          // The system can reclaim inaccessible cached copies.
        }
      }
    }
  }
}

void _notice(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

String _size(int length) {
  if (length < 1024) return '$length B';
  if (length < 1024 * 1024) return '${(length / 1024).ceil()} KB';
  return '${(length / 1024 / 1024).toStringAsFixed(1)} MB';
}

class AttachmentList extends StatelessWidget {
  const AttachmentList({super.key, required this.attachments, this.onRemove});

  final List<ChatAttachment> attachments;
  final ValueChanged<int>? onRemove;

  @override
  Widget build(BuildContext context) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    final cards = [
      for (final (index, file) in attachments.indexed)
        _AttachmentCard(file, onRemove == null ? null : () => onRemove!(index)),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: onRemove == null
          ? Wrap(spacing: 8, runSpacing: 8, children: cards)
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(spacing: 8, children: cards),
            ),
    );
  }
}

class _AttachmentCard extends StatelessWidget {
  const _AttachmentCard(this.file, this.onRemove);
  final ChatAttachment file;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bytes = file.bytes;
    final image = file.isImage && bytes != null;
    final large = image && onRemove == null;
    return SizedBox(
      width: large ? 212 : 196,
      child: Material(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: bytes == null
              ? null
              : () => Navigator.of(
                  context,
                ).push(MaterialPageRoute<void>(builder: (_) => _Preview(file))),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (large)
                SizedBox(
                  width: double.infinity,
                  height: 144,
                  child: _image(bytes, 512),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  10,
                  8,
                  onRemove == null ? 10 : 0,
                  8,
                ),
                child: Row(
                  children: [
                    if (!large) ...[
                      if (image)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox.square(
                            dimension: 36,
                            child: _image(bytes, 112),
                          ),
                        )
                      else
                        Icon(
                          bytes == null
                              ? Icons.link_off_rounded
                              : Icons.description_outlined,
                          color: theme.colorScheme.primary,
                        ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            file.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge,
                          ),
                          Text(
                            bytes == null ? '附件缺失' : _size(bytes.length),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    if (onRemove != null)
                      IconButton(
                        onPressed: onRemove,
                        tooltip: '移除附件',
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _image(Uint8List bytes, int pixels, {bool preview = false}) => Image(
  image: ResizeImage(
    MemoryImage(bytes),
    width: pixels,
    height: pixels,
    policy: ResizeImagePolicy.fit,
  ),
  fit: preview ? BoxFit.contain : BoxFit.cover,
  errorBuilder: (_, _, _) => Center(
    child: preview
        ? const Text('无法预览此图片，可另存后查看。')
        : const Icon(Icons.broken_image_outlined),
  ),
);

class _Preview extends StatelessWidget {
  const _Preview(this.file);
  final ChatAttachment file;

  Future<void> _save(BuildContext context) async {
    // Never use a name from an archive as a path or suggest a hidden file.
    final name = file.name
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f\u202a-\u202e]'), '_')
        .replaceFirst(RegExp(r'^[. ]+'), '')
        .trim();
    try {
      final uri = await FilePicker.saveFile(
        dialogTitle: '另存附件',
        fileName: name.isEmpty ? '附件' : name,
        bytes: file.bytes!,
        mimeType: file.mimeType,
      );
      if (uri != null && context.mounted) _notice(context, '已保存附件');
    } catch (_) {
      if (context.mounted) _notice(context, '无法保存附件，请检查文件名和存储空间。');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [
        IconButton(
          onPressed: () => _save(context),
          tooltip: '另存附件',
          icon: const Icon(Icons.save_alt_rounded),
        ),
      ],
    ),
    body: SafeArea(child: _body(context)),
  );

  Widget _body(BuildContext context) {
    final bytes = file.bytes!;
    if (file.isImage) {
      return InteractiveViewer(
        maxScale: 6,
        child: Center(child: _image(bytes, 3072, preview: true)),
      );
    }
    if (isTextAttachment(file) && bytes.length <= maxTextBytes) {
      try {
        final text = utf8.decode(bytes);
        return SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: SelectableText(
            text,
            style: const TextStyle(fontFamily: 'monospace'),
          ),
        );
      } on FormatException {
        // The file may use another encoding. Keep the original bytes intact.
      }
    }
    return Center(
      child: FilledButton.icon(
        onPressed: () => _save(context),
        icon: const Icon(Icons.save_alt_rounded),
        label: Text('另存后查看 · ${_size(bytes.length)}'),
      ),
    );
  }
}
