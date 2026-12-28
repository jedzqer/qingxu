part of 'chat_engine.dart';

// Search and drawing can finish in either order. Allocate IDs and publish
// the corresponding immutable snapshot together, without an intervening await.
class _ReplyPictures {
  _ReplyPictures(this.start, this.publish);
  final int start;
  final void Function(SearchResults)? publish;

  final _images = <SearchImage>[];
  SearchResults? _search;
  int get offset => start + _images.length;

  void add(SearchResults results) {
    if (results.requestCount > 0) _search = results;
    _images.addAll(results.images);
    publish?.call(
      SearchResults(
        sources: _search?.sources ?? const [],
        requestCount: _search?.requestCount ?? 0,
        failedCount: _search?.failedCount ?? 0,
        images: List.unmodifiable(_images),
        imageOffset: start,
      ),
    );
  }
}

class _DrawingTool implements ChatTool {
  const _DrawingTool(this.service, this.profile, this.pictures);
  final DrawingService service;
  final ApiProfile profile;
  final _ReplyPictures pictures;
  @override
  ToolDefinition get definition =>
      const ToolDefinition('generate_image', '根据画面描述生成一张图片，返回可引用的图片编号。', {
        'type': 'object',
        'properties': {
          'prompt': {'type': 'string', 'minLength': 1, 'maxLength': 4000},
          'aspect_ratio': {
            'type': 'string',
            'enum': ['1:1', '3:2', '2:3'],
          },
        },
        'required': ['prompt'],
        'additionalProperties': false,
      });
  @override
  Future<Object?> execute(
    Map<String, Object?> arguments,
    ChatCancellation cancellation,
  ) async {
    cancellation.check();
    final prompt = arguments['prompt'];
    final ratio = arguments.containsKey('aspect_ratio')
        ? arguments['aspect_ratio']
        : '1:1';
    if (prompt is! String ||
        prompt.trim().isEmpty ||
        prompt.runes.length > 4000 ||
        ratio is! String ||
        !const {'1:1', '3:2', '2:3'}.contains(ratio) ||
        arguments.keys.any((k) => k != 'prompt' && k != 'aspect_ratio')) {
      throw const FormatException();
    }
    final drawing = await service.generate(
      profile,
      prompt.trim(),
      cancellation,
      aspectRatio: ratio,
    );
    cancellation.check();
    final image = SearchImage(
      url: 'drawing://${drawing.id}',
      description: drawing.prompt,
    );
    final id = pictures.offset + 1;

    pictures.add(SearchResults(requestCount: 0, images: [image]));
    return _image(id, image);
  }
}
