import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

Future<void> showImageViewer(
  BuildContext context, {
  required MemoryImage image,
  ResizeImage? displayImage,
  required String description,
  bool generated = false,
  VoidCallback? onCopyLink,
}) => showDialog<void>(
  context: context,
  builder: (context) => Dialog.fullscreen(
    child: ScaffoldMessenger(
      child: Scaffold(
        appBar: AppBar(
          leading: const CloseButton(),
          title: Text(generated ? '生成图片' : '图片预览'),
          actions: [
            _SaveImageButton(image),
            if (onCopyLink != null)
              IconButton(
                tooltip: '复制图片链接',
                onPressed: onCopyLink,
                icon: const Icon(Icons.link_rounded),
              ),
          ],
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: InteractiveViewer(
                  maxScale: 6,
                  child: Image(
                    image: displayImage ?? image,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) =>
                        const Center(child: Text('图片不可用')),
                  ),
                ),
              ),
              if (description.trim().isNotEmpty)
                Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: 760,
                      maxHeight: MediaQuery.sizeOf(context).height * .3,
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            generated ? '提示词' : '图片介绍',
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                          ),
                          const SizedBox(height: 6),
                          SelectableText(description),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  ),
);

class _SaveImageButton extends StatefulWidget {
  const _SaveImageButton(this.image);
  final MemoryImage image;

  @override
  State<_SaveImageButton> createState() => _SaveImageButtonState();
}

class _SaveImageButtonState extends State<_SaveImageButton> {
  bool _saving = false;

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final bytes = widget.image.bytes;
    final (extension, mimeType) = switch (bytes) {
      [0xff, 0xd8, 0xff, ...] => ('jpg', 'image/jpeg'),
      [137, 80, 78, 71, 13, 10, 26, 10, ...] => ('png', 'image/png'),
      [82, 73, 70, 70, _, _, _, _, 87, 69, 66, 80, ...] => (
        'webp',
        'image/webp',
      ),
      [71, 73, 70, 56, ...] => ('gif', 'image/gif'),
      _ => ('bin', 'application/octet-stream'),
    };
    try {
      final uri = await FilePicker.saveFile(
        dialogTitle: '保存图片',
        fileName: '轻叙_${DateTime.now().millisecondsSinceEpoch}.$extension',
        mimeType: mimeType,
        bytes: bytes,
      );
      if (uri != null && mounted) _notice('已保存图片');
    } catch (_) {
      if (mounted) _notice('无法保存图片，请检查保存位置和存储空间。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _notice(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: '保存图片',
    onPressed: _saving ? null : _save,
    icon: const Icon(Icons.save_alt_rounded),
  );
}
