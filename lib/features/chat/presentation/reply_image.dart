// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../domain/reply_content.dart';
import '../domain/web_search.dart';
import 'search_results.dart';

// Resolve references against this reply only. Never hand a model-supplied
// destination to an image provider, even if it looks like a valid web URL.
class ReplyImages extends MarkdownElementBuilder {
  ReplyImages(this.results, this.autoLoad, this.onCopyLink);

  final SearchResults? results;
  final bool autoLoad;
  final ValueChanged<String> onCopyLink;

  int? resolve(String? source) {
    final id = replyImageId(source);
    if (id == null || id > (results?.images.length ?? 0)) return null;
    return isSafeSearchUrl(results!.images[id - 1].url) ? id : null;
  }

  Widget figure(int id, String alt, {FigureLayout layout = FigureLayout.body}) {
    final caption = alt.trim();
    return SearchFigure(
      results: results,
      id: id,
      autoLoad: autoLoad,
      layout: layout,
      caption: caption.isEmpty
          ? results?.images.elementAtOrNull(id - 1)?.description ?? ''
          : caption,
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
