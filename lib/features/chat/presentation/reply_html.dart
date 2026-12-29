// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import '../domain/reply_content.dart';
import 'reply_browser.dart';
import 'reply_code.dart';
import 'reply_image.dart';
import 'search_results.dart';

// Keep model markup inert even when loaded from imported conversations.
const _tags = {
  'main',
  'section',
  'article',
  'figure',
  'figcaption',
  'aside',
  'header',
  'footer',
  'div',
  'span',
  'p',
  'br',
  'hr',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'b',
  'strong',
  'em',
  'i',
  'u',
  's',
  'small',
  'mark',
  'sub',
  'sup',
  'pre',
  'code',
  'blockquote',
  'ul',
  'ol',
  'li',
  'dl',
  'dt',
  'dd',
  'table',
  'thead',
  'tbody',
  'tfoot',
  'tr',
  'th',
  'td',
  'caption',
  'details',
  'summary',
  'a',
};

String buildOfflineHtml(
  dom.Document doc, {
  required bool page,
  bool reduceMotion = false,
  ReplyImages? images,
}) {
  final body = doc.body!;
  final styles = page
      ? doc
            .querySelectorAll('style')
            .map((e) => e.text)
            .join('\n')
            .replaceAll('<', r'\3c ')
      : '';
  for (final element in [body, ...body.querySelectorAll('*')]) {
    if (!page && element.localName == 'img') {
      // Only inert placeholders reach HtmlWidget. Discard src, srcset,
      // style and every other original attribute, including event handlers.
      final id = images?.resolve(element.attributes['src']);
      final alt = element.attributes['alt'] ?? '';
      if (id == null) {
        element.replaceWith(dom.Text(alt.isEmpty ? '[图片]' : '[图片：$alt]'));
      } else {
        final slot = dom.Element.tag('div')
          ..attributes['data-figure'] = '$id'
          ..text = alt;
        // Honor proportions, never fixed pixel sizes that could overflow a card.
        final width = int.tryParse(element.attributes['width'] ?? '') ?? 0;
        final height = int.tryParse(element.attributes['height'] ?? '') ?? 0;
        if (width > 0 && height > 0) {
          slot.attributes['data-ratio'] = (width / height)
              .clamp(.75, 2.4)
              .toString();
        }
        element.replaceWith(slot);
      }
      continue;
    }
    if (element != body && !_tags.contains(element.localName)) {
      element.remove();
      continue;
    }
    element.attributes.removeWhere((name, value) {
      if (name == 'style') {
        // The native card renderer also supports CSS background images.
        return !page &&
            (value.toLowerCase().contains('url') ||
                value.contains(RegExp(r'[^a-zA-Z0-9 #%,.:;()\-]')));
      }
      return !page ||
          !const {'class', 'id', 'colspan', 'rowspan', 'open'}.contains(name);
    });
  }
  if (!page) return body.innerHtml;
  const still =
      '*,*::before,*::after{animation:none!important;transition:none!important;scroll-behavior:auto!important}';
  final motion = reduceMotion
      ? still
      : '@media(prefers-reduced-motion:reduce){$still}';
  return '''<!doctype html><html><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>body{font:16px/1.6 sans-serif;margin:16px;overflow-wrap:anywhere}table{max-width:100%}
$styles
$motion</style></head>
${body.outerHtml}</html>''';
}

class ReplyHtml extends StatelessWidget {
  const ReplyHtml({super.key, required this.block, this.images});
  final HtmlBlock block;
  final ReplyImages? images;

  static Iterable<int> embeddedImages(HtmlBlock block, ReplyImages images) {
    final doc = html.parse(block.source);
    buildOfflineHtml(doc, page: false, images: images);
    return doc.body!
        .querySelectorAll('[data-figure]')
        .map((node) => int.parse(node.attributes['data-figure']!));
  }

  @override
  Widget build(BuildContext context) {
    final doc = html.parse(block.source);
    final title = doc.querySelector('title, h1, h2')?.text.trim() ?? '';
    final label = title.isEmpty ? 'HTML 页面' : title;
    if (block.page) {
      return Card.outlined(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: const Icon(Icons.web_outlined),
          title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: const Text('全屏查看页面'),
          trailing: IconButton(
            tooltip: '查看 HTML 源码',
            icon: const Icon(Icons.code_rounded),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (context) => Scaffold(
                  appBar: AppBar(title: const Text('HTML 源码')),
                  body: SafeArea(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: ReplyCodeBlock(
                        text: block.source,
                        language: 'html',
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          onTap: () => openHtmlPage(
            context,
            label,
            buildOfflineHtml(
              doc.clone(true),
              page: true,
              reduceMotion: MediaQuery.disableAnimationsOf(context),
            ),
          ),
        ),
      );
    }
    buildOfflineHtml(doc, page: false, images: images);
    if (doc.body!.text.trim().isEmpty &&
        doc.body!.querySelector('[data-figure]') == null) {
      return ReplyCodeBlock(text: block.source, language: 'html');
    }
    Widget content() => HtmlWidget(
      doc.body!.innerHtml,
      rebuildTriggers: [images?.results, images?.autoLoad],
      customWidgetBuilder: (element) {
        final id = int.tryParse(element.attributes['data-figure'] ?? '');
        if (id == null) return null;
        var parent = element.parent;
        while (parent != null && parent.localName != 'table') {
          parent = parent.parent;
        }
        final inTable = parent != null;
        final ratio =
            double.tryParse(element.attributes['data-ratio'] ?? '') ??
            (inTable ? 4 / 3 : 16 / 9);
        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: inTable ? 3 : 0,
            vertical: 4,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720, maxHeight: 420),
            child: AspectRatio(
              aspectRatio: ratio,
              child: images?.figure(
                id,
                element.text,
                layout: FigureLayout.card,
              ),
            ),
          ),
        );
      },
    );
    if (doc.body!.querySelector('[data-figure]') != null) return content();
    final roots = doc.body!.nodes.where(
      (node) => node is dom.Element || (node.text ?? '').trim().isNotEmpty,
    );
    final root = roots.singleOrNull;
    if (root is dom.Element &&
        RegExp(
          r'(?:^|;)\s*background(?:-color)?\s*:',
          caseSensitive: false,
        ).hasMatch(root.attributes['style'] ?? '')) {
      // Let the renderer paint the border and background with the same radius.
      final style = root.attributes['style']!;
      if (!style.toLowerCase().contains('radius')) {
        root.attributes['style'] = 'border-radius:12px;$style';
      }
      return content();
    }
    // A transparent wrapper can contain one or more framed panels.
    final border = RegExp(
      r'(?:^|;)\s*border(?:-(?:top|right|bottom|left))?(?:-(?:width|style))?\s*:',
      caseSensitive: false,
    );
    if (doc.body!
        .querySelectorAll('[style]')
        .any((element) => border.hasMatch(element.attributes['style']!))) {
      return content();
    }
    return Card.outlined(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: const EdgeInsets.all(16), child: content()),
    );
  }
}
