// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

// Only accept plain text and attribute-free tags. Never interpret arbitrary HTML.
class ReplyInlineSyntax extends md.InlineSyntax {
  ReplyInlineSyntax()
    : super(
        r'(?<!=)==(?![=\s])([^=\n]+?)(?<!\s)==(?!=)|'
        r'<(sup|sub|mark)>([^<>\n]+)</\2>|<br\s*/?>',
        caseSensitive: false,
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final text = match[1] ?? match[3];
    parser.addNode(
      text == null
          ? md.Element.empty('br')
          : md.Element.text(match[2]?.toLowerCase() ?? 'mark', text),
    );
    return true;
  }
}

class ScriptBuilder extends MarkdownElementBuilder {
  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final style = parentStyle ?? DefaultTextStyle.of(context).style;
    final size = style.fontSize ?? 16;
    return Transform.translate(
      offset: Offset(0, size * (element.tag == 'sup' ? -0.32 : 0.22)),
      child: Text(
        element.textContent,
        style: style.copyWith(fontSize: size * 0.75),
      ),
    );
  }
}

class HighlightBuilder extends MarkdownElementBuilder {
  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return SelectableText(
      element.textContent,
      style: (parentStyle ?? const TextStyle()).copyWith(
        backgroundColor: scheme.tertiaryContainer,
        color: scheme.onTertiaryContainer,
      ),
    );
  }
}
