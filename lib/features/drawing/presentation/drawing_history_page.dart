// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../chat/presentation/image_viewer.dart';
import '../drawing.dart';

class DrawingHistoryPage extends StatefulWidget {
  const DrawingHistoryPage({
    super.key,
    required this.service,
    required this.onDeleted,
  });

  final DrawingService service;
  final ValueChanged<String> onDeleted;

  @override
  State<DrawingHistoryPage> createState() => _DrawingHistoryPageState();
}

class _DrawingHistoryPageState extends State<DrawingHistoryPage> {
  late var _records = widget.service.history();
  bool _deleting = false;

  Future<void> _delete(Drawing drawing) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这张图片？'),
        content: const Text('删除后，聊天记录里引用的这张图片也将无法查看。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _deleting = true);
    try {
      await widget.service.delete(drawing.id);
      if (!mounted) return;
      widget.onDeleted(drawing.id);
      _records = widget.service.history();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法删除图片，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Widget _record(Drawing drawing) {
    final created = drawing.createdAt.toLocal();
    final date = MaterialLocalizations.of(context).formatCompactDate(created);
    final time = TimeOfDay.fromDateTime(created).format(context);
    return Padding(
      key: ValueKey(drawing.id),
      padding: const EdgeInsets.only(bottom: 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox.square(
            dimension: 104,
            child: DrawingPreview(
              drawing: drawing,
              service: widget.service,
              thumbnail: true,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  drawing.prompt,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  '$date $time · ${drawing.aspectRatio} · ${drawing.model}',
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                Wrap(
                  children: [
                    TextButton(
                      onPressed: _deleting
                          ? null
                          : () => Navigator.pop(context, drawing),
                      child: const Text('复用提示词'),
                    ),
                    IconButton(
                      tooltip: '删除图片',
                      onPressed: _deleting ? null : () => _delete(drawing),
                      icon: const Icon(Icons.delete_outline_rounded, size: 20),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_deleting,
    child: Scaffold(
      appBar: AppBar(title: const Text('画图历史')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: FutureBuilder<List<Drawing>>(
              future: _records,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const CircularProgressIndicator();
                }
                if (snapshot.hasError) {
                  return TextButton.icon(
                    onPressed: () =>
                        setState(() => _records = widget.service.history()),
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('无法读取画图历史，点击重试'),
                  );
                }
                final records = snapshot.requireData;
                if (records.isEmpty) return const Text('暂无画图记录');
                return ListView.builder(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  itemCount: records.length,
                  itemBuilder: (context, index) => _record(records[index]),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}

class DrawingPreview extends StatefulWidget {
  const DrawingPreview({
    super.key,
    required this.drawing,
    required this.service,
    this.thumbnail = false,
  });
  final Drawing drawing;
  final DrawingService service;
  final bool thumbnail;

  @override
  State<DrawingPreview> createState() => _DrawingPreviewState();
}

class _DrawingPreviewState extends State<DrawingPreview> {
  late final _bytes = widget.service.read(widget.drawing.id);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _bytes,
    builder: (context, snapshot) {
      const missing = Center(child: Text('图片不可用'));
      if (snapshot.hasError) return missing;
      final bytes = snapshot.data;
      if (bytes == null) {
        return const Center(child: CircularProgressIndicator());
      }
      final image = MemoryImage(bytes);
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: () => showImageViewer(
            context,
            image: image,
            generated: true,
            description: widget.drawing.prompt,
          ),
          child: Image(
            image: widget.thumbnail ? ResizeImage(image, width: 320) : image,
            fit: widget.thumbnail ? BoxFit.cover : BoxFit.contain,
            semanticLabel: '放大图片',
            errorBuilder: (_, _, _) => missing,
          ),
        ),
      );
    },
  );
}
