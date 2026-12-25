// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../domain/chat_models.dart';
import '../domain/reply_content.dart';
import 'motion_swap.dart';
import 'reading_components.dart';
import 'reading_table.dart';
import 'reply_code.dart';
import 'reply_questions.dart';
import 'reply_html.dart';
import 'search_results.dart';
import 'streaming_text.dart';

class ReplyBody extends StatefulWidget {
  const ReplyBody({
    super.key,
    required this.message,
    required this.streaming,
    required this.nextMessage,
    required this.onSubmit,
    required this.onCopyLink,
    required this.onOpenLink,
    this.autoLoadImages = false,
    this.renderHtml = false,
  });

  final ChatMessage message;
  final bool streaming;
  final ChatMessage? nextMessage;
  final void Function(int block, List<Set<int>> choices)? onSubmit;
  final ValueChanged<String> onCopyLink;
  final ValueChanged<String> onOpenLink;
  final bool autoLoadImages;
  final bool renderHtml;

  @override
  State<ReplyBody> createState() => _ReplyBodyState();
}

class _ReplyBodyState extends State<ReplyBody> {
  late List<ReplyBlock> _blocks = _parse();

  bool _loadIcons = false;

  List<ReplyBlock> _parse() {
    final search = widget.message.search;
    _loadIcons = false;
    if (!widget.streaming &&
        widget.autoLoadImages &&
        search != null &&
        search.sources.any((source) => source.favicon != null)) {
      final citations = CitationSyntax(search.sources);
      md.Document(
        extensionSet: readingTableExtensions,
        inlineSyntaxes: [citations],
      ).parseLines(widget.message.text.split('\n'));
      _loadIcons = citations.hosts.length <= 3;
    }
    return parseReply(widget.message.text, streaming: widget.streaming);
  }

  @override
  void didUpdateWidget(ReplyBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message != widget.message ||
        oldWidget.streaming != widget.streaming ||
        oldWidget.autoLoadImages != widget.autoLoadImages) {
      _blocks = _parse();
    }
  }

  // Only the layout changes. Survey answers still refer to the original
  // block index, even when several preceding blocks share one card.
  Iterable<(int, ReplyBlock, int)> get _sections sync* {
    var start = 0;
    while (start < _blocks.length) {
      final first = _blocks[start];
      var end = start + 1;
      if (first is ReadingBlock) {
        while (end < _blocks.length && _blocks[end] is ReadingBlock) {
          end++;
        }
      }
      yield (start, first, end);
      start = end;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final body = theme.textTheme.bodyLarge!.copyWith(
      fontSize: 17,
      height: 1.65,
      letterSpacing: 0,
      color: scheme.onSurface,
    );
    final heading = body.copyWith(height: 1.42, fontWeight: FontWeight.w700);
    final sheet = MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: body,
      listBullet: body,
      blockquote: body,
      h1: heading.copyWith(fontSize: 22),
      h2: heading.copyWith(fontSize: 20),
      h3: heading.copyWith(fontSize: 19),
      h4: heading,
      h5: heading,
      h6: heading,
      blockSpacing: 14,
      listIndent: 22,
      strong: const TextStyle(fontWeight: FontWeight.w700),
      a: TextStyle(
        color: scheme.primary,
        decoration: TextDecoration.underline,
        decorationColor: scheme.primary,
      ),
      code: TextStyle(
        fontFamily: 'monospace',
        color: scheme.onSurface,
        fontSize: 15,
        height: 1.55,
        backgroundColor: scheme.surfaceContainerLow,
      ),
      codeblockDecoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      blockquoteDecoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: scheme.outlineVariant, width: 3),
        ),
      ),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
    );
    final search = widget.message.search;
    Widget markdown(String text) => MarkdownBody(
      key: ValueKey((search, _loadIcons)),
      data: text,
      selectable: true,
      forceStrutHeight: false,
      styleSheet: sheet,
      extensionSet: readingTableExtensions,
      inlineSyntaxes: search == null ? null : [CitationSyntax(search.sources)],
      builders: {
        ...readingTableBuilders,
        'pre': ReplyCodeBuilder(),
        if (search != null)
          'citation': CitationBuilder(search, widget.onOpenLink, _loadIcons),
      },
      // Never resolve model-provided image URLs or paths during rendering.
      imageBuilder: (uri, title, alt) =>
          Text(alt?.isNotEmpty == true ? '[图片：$alt]' : '[图片]'),
      onTapLink: (_, href, _) {
        if (href != null) widget.onOpenLink(href);
      },
    );

    final submit = widget.onSubmit;
    final answer = widget.nextMessage?.answer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, block, end) in _sections) ...[
          if (index != 0) const SizedBox(height: 18),
          MotionSwap(
            child: switch (block) {
              MarkdownBlock() => Align(
                alignment: Alignment.centerLeft,
                child: StreamingText(
                  block.text,
                  style: body,
                  finished: widget.streaming && index == _blocks.length - 1
                      ? null
                      : markdown(block.text),
                ),
              ),
              HtmlBlock() =>
                widget.renderHtml
                    ? ReplyHtml(block: block)
                    : markdown(block.code),
              ReadingBlock() => ReadingSection(
                blocks: _blocks.sublist(index, end).cast<ReadingBlock>(),
                markdown: markdown,
              ),
              SearchImageBlock() => SearchFigure(
                results: search,
                id: block.id,
                autoLoad: widget.autoLoadImages,
                caption: block.caption,
                onCopyLink: widget.onCopyLink,
              ),
              QuestionBlock() => ReplyQuestions(
                block: block,
                closed:
                    widget.nextMessage != null || widget.message.interrupted,
                submitted: answer?.block == index ? answer?.selections : null,
                onSubmit: submit == null
                    ? null
                    : (choices) => submit(index, choices),
              ),
              PendingBlock() => Container(
                height: 52,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            },
          ),
        ],
        if (!widget.streaming && search != null) ...[
          const SizedBox(height: 6),
          SearchReferences(
            results: search,
            onOpenLink: widget.onOpenLink,
            inlineImages: _blocks
                .whereType<SearchImageBlock>()
                .map((block) => block.id)
                .toSet(),
            onCopyLink: widget.onCopyLink,
          ),
        ],
      ],
    );
  }
}
