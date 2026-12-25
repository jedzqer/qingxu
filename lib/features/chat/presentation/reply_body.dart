// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../domain/chat_models.dart';
import '../domain/reply_content.dart';
import 'motion_swap.dart';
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

  List<ReplyBlock> _parse() =>
      parseReply(widget.message.text, streaming: widget.streaming);

  @override
  void didUpdateWidget(ReplyBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message != widget.message ||
        oldWidget.streaming != widget.streaming) {
      _blocks = _parse();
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
      key: ObjectKey(search?.sources),
      data: text,
      selectable: true,
      forceStrutHeight: false,
      styleSheet: sheet,
      extensionSet: readingTableExtensions,
      inlineSyntaxes: search == null ? null : [CitationSyntax(search.sources)],
      builders: {...readingTableBuilders, 'pre': ReplyCodeBuilder()},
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
        for (final (index, block) in _blocks.indexed) ...[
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
              NoticeBlock() => _Notice(
                block: block,
                child: markdown(block.content),
              ),
              SearchImageBlock() => SearchFigure(
                results: search,
                id: block.id,
                autoLoad: widget.autoLoadImages,
                caption: block.caption,
                onCopyLink: widget.onCopyLink,
              ),
              ComparisonBlock() => ReadingTable(
                columns: block.columns,
                rows: block.rows,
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
          const SizedBox(height: 14),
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

class _Notice extends StatelessWidget {
  const _Notice({required this.block, required this.child});
  final NoticeBlock block;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (accent, icon) = switch (block.level) {
      'warning' => (scheme.error, Icons.warning_amber_rounded),
      'important' => (
        scheme.brightness == Brightness.dark
            ? const Color(0xFFFFCA78)
            : const Color(0xFF995900),
        Icons.lightbulb_outline_rounded,
      ),
      _ => (scheme.primary, Icons.info_outline_rounded),
    };
    return Container(
      decoration: BoxDecoration(
        color: accent.withValues(alpha: .065),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: accent, size: 21),
              const SizedBox(width: 7),
              Expanded(
                child: SelectableText(
                  block.title,
                  style: TextStyle(
                    fontSize: 17,
                    height: 1.45,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );
  }
}
