part of 'chat_engine.dart';

// Keep URLs on the device. Image IDs are stable within a conversation.
Map<String, Object?> _source(int id, SearchSource source, int excerpt) => {
  'id': id,
  'title': source.title,
  'site': Uri.parse(source.url).host,
  'content': String.fromCharCodes(source.content.runes.take(excerpt)),
};

Map<String, Object?> _image(int id, SearchImage image) => {
  'id': id,
  'description': image.description,
};

String _searchContext(SearchResults results, int excerpt) => jsonEncode({
  'sources': [
    for (final (i, source) in results.sources.indexed)
      _source(i + 1, source, excerpt),
  ],
  if (results.images.isNotEmpty)
    'images': [
      for (final (i, image) in results.images.indexed)
        _image(results.imageOffset + i + 1, image),
    ],
});

class _SearchTool implements ChatTool {
  const _SearchTool(
    this.batch, {
    required this.images,
    this.allowCombined = false,
  });
  final _SearchBatch batch;
  final bool images;
  final bool allowCombined;

  @override
  ToolDefinition get definition => ToolDefinition(
    images ? 'image_search' : 'web_search',
    images ? '按关键词并发搜索相关图片，返回图片编号和描述。' : '按关键词并发检索网页，返回来源编号和摘要。',
    {
      'type': 'object',
      'properties': {
        if (allowCombined)
          'include_images': const {
            'type': 'boolean',
            'description': '同时返回配图编号和描述',
          },
        'queries': const {
          'type': 'array',
          'minItems': 1,
          'maxItems': 4,
          'items': {'type': 'string', 'minLength': 1, 'maxLength': 400},
        },
      },
      'required': const ['queries'],
      'additionalProperties': false,
    },
  );

  @override
  Future<Object?> execute(
    Map<String, Object?> arguments,
    ChatCancellation cancellation,
  ) {
    cancellation.check();
    final items = arguments['queries'];
    final combined = arguments.containsKey('include_images');
    if (combined && (!allowCombined || arguments['include_images'] is! bool) ||
        arguments.length != (combined ? 2 : 1) ||
        items is! List ||
        items.isEmpty ||
        items.length > 4) {
      throw const FormatException();
    }
    final queries = <String>{};
    for (final item in items) {
      if (item is! String || item.trim().isEmpty || item.runes.length > 400) {
        throw const FormatException();
      }
      queries.add(item.trim());
    }
    return batch.request(
      queries,
      cancellation,
      web: !images,
      images: images || arguments['include_images'] == true,
    );
  }
}

/// One batch per generation. All calls from the same model response enqueue
/// synchronously before the microtask starts. A shared web/image query costs
/// one Tavily request. Result indexing follows request order, not arrival time.
class _SearchBatch {
  _SearchBatch(
    this.client,
    this.key,
    this.excerpt,
    this.imageOffset,
    this.onActivity,
    this.onResults,
  );
  final WebSearchClient client;
  final String key;
  final int excerpt;
  final int imageOffset;
  final void Function(bool)? onActivity;
  final void Function(SearchResults)? onResults;
  final _web = <String>{};
  final _images = <String>{};
  final _queries = <String>{};
  final _sourcesByQuery = <String, List<Map<String, Object?>>>{};
  final _imagesByQuery = <String, List<Map<String, Object?>>>{};
  Future<void>? _pending;
  bool _started = false;

  Future<Object?> request(
    Set<String> queries,
    ChatCancellation cancellation, {
    required bool web,
    required bool images,
  }) async {
    if (_started || _queries.union(queries).length > 4) {
      return {'error': '每轮只检索一次，合计最多 4 个关键词组。请依据已有资料回答。'};
    }
    _queries.addAll(queries);
    if (web) _web.addAll(queries);
    if (images) _images.addAll(queries);
    await (_pending ??= Future.microtask(() => _run(cancellation)));
    cancellation.check();
    return [
      for (final query in queries)
        {
          'query': query,
          if (web) 'sources': ?_sourcesByQuery[query],
          if (images) 'images': ?_imagesByQuery[query],
          if (!_sourcesByQuery.containsKey(query) &&
              !_imagesByQuery.containsKey(query))
            'error': '检索失败',
        },
    ];
  }

  Future<void> _run(ChatCancellation cancellation) async {
    cancellation.check();
    _started = true;
    onActivity?.call(true);
    try {
      ChatException? failure;
      final responses = await Future.wait(
        _queries.map((query) async {
          try {
            return await client.search(
              apiKey: key,
              query: query,
              includeImages: _images.contains(query),
              cancellation: cancellation,
            );
          } on ChatException catch (error) {
            failure ??= error;
            return null;
          }
        }),
        eagerError: true,
      );
      cancellation.check();
      if (responses.every((r) => r == null)) throw failure!;
      final sources = <String, SearchSource>{};
      final images = <String, SearchImage>{};
      for (final (i, query) in _queries.indexed) {
        final found = responses[i];
        if (found == null) continue;
        if (_web.contains(query)) {
          final rows = _sourcesByQuery[query] = [];
          for (final value in found.sources.take(_web.length == 1 ? 5 : 3)) {
            sources.putIfAbsent(value.url, () => value);
            final id = sources.keys.toList().indexOf(value.url) + 1;
            rows.add(_source(id, sources[value.url]!, excerpt));
          }
        }
        if (_images.contains(query)) {
          final rows = _imagesByQuery[query] = [];
          for (final value in found.images.take(_images.length == 1 ? 6 : 3)) {
            images.putIfAbsent(value.url, () => value);
            final id = images.keys.toList().indexOf(value.url) + 1;
            rows.add(_image(imageOffset + id, images[value.url]!));
          }
        }
      }
      onResults?.call(
        SearchResults(
          requestCount: responses.length,
          failedCount: responses.where((r) => r == null).length,
          sources: List.unmodifiable(sources.values),
          images: List.unmodifiable(images.values),
          imageOffset: imageOffset,
        ),
      );
    } finally {
      if (!cancellation.isStopped) onActivity?.call(false);
    }
  }
}
