// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_math_fork/flutter_math.dart' show Math;
import 'package:markdown/markdown.dart' as md;
import 'package:mermaid_flutter/mermaid_flutter.dart';

import 'chat_clipboard.dart';
import 'reading_components.dart';
import 'reading_flow.dart';

/// Use the Markdown parser's preformatted node so inline code, indentation,
/// escaped delimiters and nested fences retain their normal semantics.
class ReplyCodeBuilder extends MarkdownElementBuilder {
  ReplyCodeBuilder({this.live = false});
  final bool live;

  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final code = element.children?.firstOrNull;
    final language = code is md.Element ? code.attributes['class'] : null;
    // CommonMark appends one line break. Never trim the author's whitespace.
    final text = element.textContent.replaceFirst(RegExp(r'\n$'), '');
    if (const {
      'language-text',
      'language-plaintext',
    }.contains(language?.toLowerCase())) {
      final flow =
          ReadingFlow.fromText(text, live: live) ??
          ReadingSteps.fromText(text, live: live);
      if (flow != null) return flow;
    }
    return ReplyCodeBlock(
      text: text,
      preview:
          !live &&
          text.trim().isNotEmpty &&
          const {
            'language-mermaid',
            'language-latex',
            'language-tex',
            'language-math',
          }.contains(language?.toLowerCase()),
      language: language?.replaceFirst('language-', '') ?? '代码',
    );
  }
}

class ReplyCodeBlock extends StatefulWidget {
  const ReplyCodeBlock({
    super.key,
    required this.text,
    required this.language,
    this.preview = false,
  });
  final bool preview;
  final String text;
  final String language;

  @override
  State<ReplyCodeBlock> createState() => _ReplyCodeBlockState();
}

class _ReplyCodeBlockState extends State<ReplyCodeBlock> {
  bool _wrap = false;
  bool _source = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final preview = widget.preview && !_source;
    final code = SelectableText(
      widget.text,
      textDirection: TextDirection.ltr,
      style: TextStyle(
        fontFamily: 'monospace',
        fontSize: 15,
        height: 1.55,
        color: scheme.onSurface,
      ),
    );
    return Container(
      clipBehavior: Clip.hardEdge,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: scheme.surfaceContainer,
            child: Row(
              children: [
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    widget.language,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
                if (widget.preview)
                  IconButton(
                    icon: Icon(
                      preview ? Icons.code_rounded : Icons.visibility_outlined,
                      size: 19,
                    ),
                    tooltip: preview ? '查看源码' : '查看预览',
                    onPressed: () => setState(() => _source = !_source),
                  ),
                if (!preview)
                  IconButton(
                    icon: const Icon(Icons.wrap_text_rounded, size: 19),
                    tooltip: _wrap ? '取消自动换行' : '自动换行',
                    isSelected: _wrap,
                    onPressed: () => setState(() => _wrap = !_wrap),
                  ),
                IconButton(
                  icon: const Icon(Icons.content_copy_rounded, size: 18),
                  tooltip: '复制代码',
                  onPressed: widget.text.isEmpty
                      ? null
                      : () => copyChatText(context, widget.text, '已复制代码'),
                ),
              ],
            ),
          ),
          if (!preview && _wrap)
            Padding(padding: const EdgeInsets.all(14), child: code)
          else
            SingleChildScrollView(
              primary: false,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(14),
              child: !preview
                  ? code
                  : widget.language.toLowerCase() == 'mermaid'
                  ? MermaidDiagram(
                      source: widget.text,
                      theme: theme.brightness == Brightness.dark
                          ? MermaidTheme.darkTheme
                          : null,
                      keepLastGoodSceneOnError: false,
                      errorBuilder: (_, _) => code,
                    )
                  : Math.tex(
                      widget.text.trim(),
                      textStyle: theme.textTheme.bodyLarge,
                      onErrorFallback: (_) => code,
                    ),
            ),
        ],
      ),
    );
  }
}
