// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../domain/reply_content.dart';
import '../domain/web_search.dart';
import 'search_results.dart';

// Resolve references against local search results only. Never hand a model-supplied
// destination to an image provider, even if it looks like a valid web URL.
class ReplyImages extends MarkdownElementBuilder {
  ReplyImages(
    this.results,
    this.autoLoad,
    this.onCopyLink,
    this.cacheScope,
    this.previousImage,
  );

  final SearchResults? results;
  final bool autoLoad;
  final ValueChanged<String> onCopyLink;
  final Object? cacheScope;

  final SearchResults? Function(int)? previousImage;

  SearchResults? _owner(int id) =>
      results?.image(id) != null ? results : previousImage?.call(id);

  int? resolve(String? source) {
    final id = replyImageId(source);
    final image = id == null ? null : _owner(id)?.image(id);
    return image != null && isSafeSearchUrl(image.url) ? id : null;
  }

  Widget figure(int id, String alt, {FigureLayout layout = FigureLayout.body}) {
    final owner = _owner(id);
    final caption = alt.trim();
    return SearchFigure(
      results: owner,
      cacheScope: cacheScope,
      id: id,
      autoLoad: autoLoad && identical(owner, results),
      layout: layout,
      caption: caption.isEmpty ? owner?.image(id)?.description ?? '' : caption,
      onCopyLink: onCopyLink,
    );
  }

  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final alt = element.attributes['alt'] ?? '';
    final id = resolve(element.attributes['src']);
    if (id == null) return Text(alt.isEmpty ? '[图片]' : '[图片：$alt]');
    return SizedBox(width: double.infinity, child: figure(id, alt));
  }
}
