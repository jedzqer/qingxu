// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../data/search_image_loader.dart';
import '../domain/model_client.dart';
import '../domain/web_search.dart';
import 'motion_swap.dart';

// Let Markdown own escapes, code spans, tables and ordinary links.
class CitationSyntax extends md.InlineSyntax {
  CitationSyntax(this.sources)
    : super(r'(?<!!)\[([1-9]\d?)\](?!\()', startCharacter: 91);

  final List<SearchSource> sources;
  final hosts = <String>{};

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final source = sources.elementAtOrNull(int.parse(match[1]!) - 1);
    final text = match[0]!;
    if (source == null || !isSafeSearchUrl(source.url)) {
      parser.addNode(md.Text(text));
    } else {
      hosts.add(Uri.parse(source.url).host);
      parser.addNode(
        md.Element.text('citation', text)
          ..attributes['href'] = source.url
          ..attributes['id'] = match[1]!,
      );
    }
    return true;
  }
}

class CitationBuilder extends MarkdownElementBuilder {
  CitationBuilder(this.results, this.open, this.loadIcons);

  final SearchResults results;
  final ValueChanged<String> open;
  final bool loadIcons;

  // Share a single attempt across repeated references and rebuilt rows.
  static final _icons = Expando<Map<String, Future<MemoryImage?>>>();

  static Future<MemoryImage?> _fetch(String url) async {
    try {
      return MemoryImage(
        await loadSearchImage(url, ChatCancellation(), favicon: true),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final id = element.attributes['id']!;
    final source = results.sources[int.parse(id) - 1];
    final host = Uri.parse(source.url).host;
    final url = source.favicon;
    final number = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        element.textContent,
        maxLines: 1,
        style: TextStyle(
          fontSize: 10.5,
          height: 1.15,
          letterSpacing: 0,
          color: Theme.of(context).colorScheme.onSurfaceVariant
              .withValues(alpha: .78),
        ),
      ),
    );
    Widget mark = number;
    if (loadIcons && url != null) {
      final cache = _icons[results] ??= {};
      mark = FutureBuilder<MemoryImage?>(
        future: cache[host] ??= _fetch(url),
        builder: (context, snapshot) {
          final image = snapshot.data;
          if (image == null) return number;
          return Image(
            image: ResizeImage(image, width: 40, height: 40),
            width: 11,
            height: 11,
            opacity: const AlwaysStoppedAnimation(.68),
            frameBuilder: (_, child, frame, _) =>
                frame == null ? number : child,
            errorBuilder: (_, _, _) => number,
          );
        },
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.top,
            child: Tooltip(
              message: '[$id] ${source.title} · $host',
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => open(source.url),
                  child: SizedBox(
                    width: id.length == 1 ? 18 : 24,
                    height: 22,
                    child: Align(alignment: Alignment.topCenter, child: mark),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SearchReferences extends StatelessWidget {
  const SearchReferences({
    super.key,
    required this.results,
    this.cacheScope,
    required this.inlineImages,
    required this.onCopyLink,
    required this.onOpenLink,
  });

  final SearchResults results;
  final Object? cacheScope;
  final Set<int> inlineImages;
  final ValueChanged<String> onCopyLink;
  final ValueChanged<String> onOpenLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sources = results.sources.indexed.where(
      (entry) => isSafeSearchUrl(entry.$2.url),
    );
    final images = results.images.indexed.where(
      (entry) =>
          !inlineImages.contains(results.imageOffset + entry.$1 + 1) &&
          isSafeSearchUrl(entry.$2.url),
    );
    final title = [
      if (sources.isNotEmpty) '${sources.length} 个来源',
      if (images.isNotEmpty) '${images.length} 张相关图片',
    ];
    final activity = [
      if (results.requestCount > 1) '检索 ${results.requestCount} 次',
      if (results.failedCount > 0) '${results.failedCount} 次未成功',
    ].join(' · ');
    if (title.isEmpty) {
      return results.images.isEmpty
          ? Text(
              activity.isEmpty ? '未找到相关来源' : '未找到相关来源 · $activity',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            )
          : const SizedBox.shrink();
    }
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );
    return ExpansionTile(
      dense: true,
      minTileHeight: 36,
      iconColor: scheme.outline,
      collapsedIconColor: scheme.outline,
      expansionAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      leading: Icon(
        Icons.travel_explore_rounded,
        size: 16,
        color: scheme.outline,
      ),
      tilePadding: const EdgeInsets.symmetric(horizontal: 14),
      title: Wrap(
        spacing: 10,
        children: [
          Text(
            title.join(' · '),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (activity.isNotEmpty)
            Text(
              activity,
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.outline),
            ),
        ],
      ),
      shape: shape,
      collapsedShape: shape,
      clipBehavior: Clip.antiAlias,
      backgroundColor: scheme.surfaceContainerLow,
      collapsedBackgroundColor: scheme.surfaceContainerLow.withValues(
        alpha: .55,
      ),
      childrenPadding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
      children: [
        for (final (index, source) in sources)
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            leading: Text(
              '[${index + 1}]',
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.primary,
              ),
            ),
            minLeadingWidth: 20,
            horizontalTitleGap: 10,
            title: Text(
              source.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
            subtitle: Text(
              Uri.parse(source.url).host,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
            trailing: IconButton(
              tooltip: '复制来源链接',
              icon: const Icon(Icons.content_copy_rounded, size: 18),
              onPressed: () => onCopyLink(source.url),
            ),
            onTap: () => onOpenLink(source.url),
          ),
        for (final (index, image) in images)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: SearchFigure(
              results: results,
              cacheScope: cacheScope,
              id: results.imageOffset + index + 1,
              caption: image.description,
              onCopyLink: onCopyLink,
            ),
          ),
      ],
    );
  }
}

enum FigureLayout { body, thumbnail, card }

class SearchFigure extends StatefulWidget {
  SearchFigure({
    required this.results,
    this.cacheScope,
    required this.id,
    this.autoLoad = false,
    this.layout = FigureLayout.body,
    required this.caption,
    required this.onCopyLink,
  }) : super(key: ValueKey((results, id)));

  final SearchResults? results;
  final Object? cacheScope;
  final int id;
  final bool autoLoad;
  final FigureLayout layout;
  final String caption;
  final ValueChanged<String> onCopyLink;

  @override
  State<SearchFigure> createState() => _SearchFigureState();
}

// Regeneration can swap the streaming card for a new version while its image
// is still downloading. Both cards observe one fetch until the swap finishes.
class _FigureImage {
  WeakReference<MemoryImage>? cached;
  ChatCancellation? _request;
  Future<MemoryImage>? _pending;
  int _users = 0;

  bool get loading => _pending != null;

  Future<MemoryImage> acquire(String url) {
    _users++;
    return _pending ??= loadSearchImage(
      url,
      _request = ChatCancellation(),
    ).then(MemoryImage.new);
  }

  void release() {
    if (--_users > 0) return;
    _request?.stop();
    _request = null;
    _pending = null;
  }
}

class _ConversationCache {
  final requests = <String, _FigureImage>{};
  final _recent = <String, MemoryImage>{};
  int _bytes = 0;

  MemoryImage? read(String url) {
    final image = _recent.remove(url);
    if (image != null) _recent[url] = image;
    return image;
  }

  void save(String url, MemoryImage image) {
    if (read(url) != null) return;
    _recent[url] = image;
    _bytes += image.bytes.length;
    while (_bytes > 12 * 1024 * 1024 || _recent.length > 24) {
      _bytes -= _recent.remove(_recent.keys.first)!.bytes.length;
    }
  }
}

class _SearchFigureState extends State<SearchFigure> {
  static final _seen = Expando<_ConversationCache>();
  late final _cache = _seen[widget.cacheScope ?? widget.results ?? this] ??=
      _ConversationCache();
  late final _url = widget.results?.image(widget.id)?.url;
  String get _caption =>
      widget.caption.isEmpty ? '相关图片 ${widget.id}' : widget.caption;

  _FigureImage? _loading;
  ImageProvider? _preview;
  bool _failed = false;

  ResizeImage _resize(MemoryImage image) => ResizeImage(
    image,
    width: 2048,
    height: 2048,
    policy: ResizeImagePolicy.fit,
  );

  @override
  void initState() {
    super.initState();
    final url = _url;
    if (url == null || !isSafeSearchUrl(url)) return;
    final entry = _cache.requests[url];
    final cached = _cache.read(url) ?? entry?.cached?.target;
    if (cached != null) {
      _preview = _resize(cached);
    } else if (entry?.loading ?? widget.autoLoad) {
      _load(url);
    }
  }

  @override
  void dispose() {
    _loading?.release();
    super.dispose();
  }

  Future<void> _load(String url) async {
    final entry = _cache.requests[url] ??= _FigureImage();
    setState(() {
      _loading = entry;
      _failed = false;
    });
    try {
      final image = await entry.acquire(url);
      if (!mounted) return;
      final provider = _resize(image);
      await precacheImage(provider, context, onError: (_, _) => _failed = true);
      if (!_failed) {
        entry.cached = WeakReference(image);
        _cache.save(url, image);
        _preview = provider;
      }
    } catch (_) {
      _failed = true;
    } finally {
      if (mounted) {
        entry.release();
        setState(() => _loading = null);
      }
    }
  }

  void _open(ImageProvider provider) {
    final caption = _caption;
    final copyLink = widget.onCopyLink;
    final url = _url!;
    showDialog<void>(
      context: context,
      builder: (context) => Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            leading: const CloseButton(),
            title: Text(caption, maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(
                tooltip: '复制图片链接',
                onPressed: () => copyLink(url),
                icon: const Icon(Icons.link_rounded),
              ),
            ],
          ),
          body: SafeArea(
            child: InteractiveViewer(
              maxScale: 6,
              child: Center(child: Image(image: provider)),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final url = _url;
    final caption = _caption;
    if (url == null || !isSafeSearchUrl(url)) {
      return Text(
        '[图片不可用] $caption',
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      );
    }
    final preview = _preview;
    final action = preview != null
        ? '查看大图'
        : _loading != null
        ? '加载中…'
        : _failed
        ? '加载失败，点按重试'
        : '点按加载';
    final onTap = _loading != null
        ? null
        : preview != null
        ? () => _open(preview)
        : () => _load(url);
    if (widget.layout != FigureLayout.body) {
      final small = widget.layout == FigureLayout.thumbnail;
      final frame = Material(
        clipBehavior: Clip.antiAlias,
        borderRadius: BorderRadius.circular(small ? 9 : 12),
        color: scheme.surfaceContainerHighest,
        child: InkWell(
          onTap: onTap,
          onLongPress: () => widget.onCopyLink(url),
          child: preview != null
              ? Image(image: preview, fit: BoxFit.cover, semanticLabel: caption)
              : Center(
                  child: _loading != null
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          _failed
                              ? Icons.refresh_rounded
                              : Icons.image_outlined,
                          color: scheme.onSurfaceVariant,
                        ),
                ),
        ),
      );
      return Tooltip(
        message: '$caption · $action · ${Uri.parse(url).host}',
        child: frame,
      );
    }
    return Material(
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(16),
      color: scheme.primary.withValues(alpha: .065),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (preview != null || widget.autoLoad && _loading != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 340),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: preview == null
                      ? Icon(
                          Icons.landscape_outlined,
                          size: 48,
                          color: scheme.primary.withValues(alpha: .28),
                        )
                      : Image(
                          image: preview,
                          fit: BoxFit.contain,
                          semanticLabel: caption,
                        ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
              child: Row(
                children: [
                  MotionSwap(
                    child: _loading != null
                        ? const SizedBox.square(
                            dimension: 22,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            preview != null
                                ? Icons.zoom_in_rounded
                                : _failed
                                ? Icons.refresh_rounded
                                : Icons.landscape_outlined,
                            color: scheme.primary,
                            size: 22,
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          caption,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '$action · ${Uri.parse(url).host}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => widget.onCopyLink(url),
                    icon: const Icon(Icons.link_rounded, size: 20),
                    tooltip: '复制图片链接',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
