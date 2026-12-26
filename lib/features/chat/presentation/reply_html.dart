// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import '../domain/reply_content.dart';
import 'reply_browser.dart';
import 'reply_code.dart';

// Keep model markup inert even when loaded from imported conversations.
const _tags = {
  'main',
  'section',
  'article',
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
  const ReplyHtml({super.key, required this.block});
  final HtmlBlock block;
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
            onPressed: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                scrollable: true,
                contentPadding: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                content: SizedBox(
                  width: 600,
                  child: ReplyCodeBlock(text: block.source, language: 'html'),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('关闭'),
                  ),
                ],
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
    buildOfflineHtml(doc, page: false);
    if (doc.body!.text.trim().isEmpty) {
      return ReplyCodeBlock(text: block.source, language: 'html');
    }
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
      return HtmlWidget(doc.body!.innerHtml);
    }
    return Card.outlined(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: HtmlWidget(doc.body!.innerHtml),
      ),
    );
  }
}
