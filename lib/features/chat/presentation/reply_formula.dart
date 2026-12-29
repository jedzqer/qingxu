// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;

class FormulaSyntax extends md.InlineSyntax {
  FormulaSyntax()
    : super(
        r'\$\$([\s\S]+?)\$\$|\\\[([\s\S]+?)\\\]|\\\((.+?)\\\)|'
        // Avoid matching prices such as "$5 and $10" or half a display delimiter.
        r'(?<!\$)\$(?![\s$])((?:\\.|[^$`\\\n])+?)(?<!\s)\$(?![\d$])',
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final tex = (match[1] ?? match[2] ?? match[3] ?? match[4]!).trim();
    if (tex.isEmpty) return false;
    parser.addNode(
      md.Element.text('formula', match[0]!)
        ..attributes['tex'] = tex
        ..attributes['mode'] = match[1] != null || match[2] != null
            ? 'display'
            : 'inline',
    );
    return true;
  }
}

class FormulaBuilder extends MarkdownElementBuilder {
  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => formulaWidget(element, parentStyle ?? preferredStyle);
}

Widget formulaWidget(
  md.Element element,
  TextStyle? style, {
  bool inTable = false,
}) {
  final display = element.attributes['mode'] == 'display';
  final math = Math.tex(
    element.attributes['tex']!,
    mathStyle: display ? MathStyle.display : MathStyle.text,
    textStyle: style,
    onErrorFallback: (_) => Text(element.textContent, style: style),
  );
  final scroll = SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: math,
  );
  if (!display || inTable) return scroll;
  return SizedBox(
    width: double.infinity,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Center(child: scroll),
    ),
  );
}
