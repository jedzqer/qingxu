// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../application/chat_controller.dart';
import '../domain/chat_models.dart';
import '../domain/web_search.dart';
import 'attachments.dart';
import 'chat_clipboard.dart';
import 'search_results.dart';

enum _Kind {
  upload('上传文件'),
  search('搜索图片'),
  drawing('生成图片');

  const _Kind(this.label);
  final String label;
}

class ConversationFiles extends StatefulWidget {
  const ConversationFiles({super.key, required this.chat, required this.id});
  final ChatController chat;
  final String id;

  static bool available(Conversation? conversation, SearchResults? pending) =>
      conversation != null &&
      (pending?.images.isNotEmpty == true ||
          conversation.messages.any(
            (message) => message.versions.any(
              (v) =>
                  v.attachments.isNotEmpty ||
                  v.search?.images.isNotEmpty == true,
            ),
          ));

  @override
  State<ConversationFiles> createState() => _ConversationFilesState();
}

class _ConversationFilesState extends State<ConversationFiles> {
  _Kind? _filter;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('对话文件')),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListenableBuilder(listenable: widget.chat, builder: _body),
        ),
      ),
    ),
  );

  Widget _body(BuildContext context, Widget? child) {
    final chat = widget.chat;
    final conversation = chat.conversations
        .where((c) => c.id == widget.id)
        .firstOrNull;
    final entries = <({_Kind kind, WidgetBuilder build})>[];
    final seen = <String>{};
    void addImages(SearchResults? results) {
      if (results == null) return;
      for (final (index, image) in results.images.indexed) {
        if (!seen.add(image.url)) continue;
        final kind = image.drawingId == null ? _Kind.search : _Kind.drawing;
        entries.add((
          kind: kind,
          build: (context) => SearchFigure(
            results: results,
            id: results.imageOffset + index + 1,
            cacheScope: chat.imageCacheScope(widget.id),
            autoLoad: chat.autoLoadImagesFor(results),
            caption: image.description,
            onCopyLink: (url) => copyChatText(context, url, '已复制链接'),
          ),
        ));
      }
    }

    if (chat.selectedId == widget.id) addImages(chat.searchResults);
    if (conversation != null) {
      for (final message in conversation.messages.reversed) {
        for (final version in message.versions.reversed) {
          addImages(version.search);
          for (final file in version.attachments) {
            entries.add((
              kind: _Kind.upload,
              build: (_) => AttachmentList(attachments: [file]),
            ));
          }
        }
      }
    }
    final visible = entries
        .where((e) => _filter == null || e.kind == _filter)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            spacing: 8,
            children: [
              for (final kind in <_Kind?>[null, ..._Kind.values])
                ChoiceChip(
                  label: Text(kind?.label ?? '全部'),
                  showCheckmark: false,
                  selected: kind == _filter,
                  onSelected: (_) => setState(() => _filter = kind),
                ),
            ],
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? Center(child: Text('暂无${_filter?.label ?? "文件"}'))
              : ListView.separated(
                  key: ValueKey(_filter),
                  padding: const EdgeInsets.all(20),
                  itemCount: visible.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 24),
                  itemBuilder: (context, index) {
                    final entry = visible[index];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        if (_filter == null)
                          Text(
                            entry.kind.label,
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                          ),
                        entry.build(context),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }
}
