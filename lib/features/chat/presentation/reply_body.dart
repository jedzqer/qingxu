// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import '../domain/chat_models.dart';
import '../domain/reply_content.dart';
import '../domain/web_search.dart';
import 'motion_swap.dart';
import 'reading_components.dart';
import 'reading_flow.dart';
import 'reading_table.dart';
import 'reply_code.dart';
import 'reply_details.dart';
import 'reply_questions.dart';
import 'reply_html.dart';
import 'reply_formula.dart';
import 'reply_image.dart';
import 'reply_inline.dart';
import 'search_results.dart';
import 'streaming_markdown.dart';
import 'streaming_text.dart';

final _replyExtensions = md.ExtensionSet([
  const FlowSyntax(),
  ...readingTableExtensions.blockSyntaxes,
], readingTableExtensions.inlineSyntaxes);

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
    this.renderHtmlCards = false,
    this.imageCacheScope,
    this.previousImage,
  });

  final ChatMessage message;
  final bool streaming;
  final ChatMessage? nextMessage;
  final void Function(int block, List<Set<int>> choices)? onSubmit;
  final ValueChanged<String> onCopyLink;
  final ValueChanged<String> onOpenLink;
  final bool autoLoadImages;
  final bool renderHtmlCards;
  final Object? imageCacheScope;
  final SearchResults? Function(int)? previousImage;

  @override
  State<ReplyBody> createState() => _ReplyBodyState();
}

class _ReplyBodyState extends State<ReplyBody> {
  late List<ReplyBlock> _blocks = _parse();

  bool _loadIcons = false;
  Set<int> _inlineImages = {};
  ReplyImages get _images => ReplyImages(
    widget.message.search,
    widget.autoLoadImages,
    widget.onCopyLink,
    widget.imageCacheScope,
    widget.previousImage,
  );

  final _hints = <int, String>{};
  final _questionIndices = <int, int>{};

  List<ReplyBlock> _parseRounds() {
    _hints.clear();
    _questionIndices.clear();
    final text = widget.message.text;
    final rounds = widget.message.extras['toolRounds'];
    if (rounds is! List || rounds.isEmpty) {
      return parseReply(text, streaming: widget.streaming);
    }
    final blocks = <ReplyBlock>[];
    var start = 0;
    for (final round in rounds) {
      if (round case {
        'offset': int offset,
        'searches': int searches,
        'tools': int tools,
      }) {
        if (offset < start ||
            offset > text.length ||
            searches < 0 ||
            tools < 0 ||
            searches + tools == 0) {
          continue;
        }
        if (offset < text.length &&
            offset != 0 &&
            !text.startsWith('\n\n', offset)) {
          continue;
        }
        if (offset > start) {
          blocks.addAll(parseReply(text.substring(start, offset)));
        }
        final label = [
          if (searches > 0) '已搜索 $searches 次',
          if (tools > 0) '调用工具 $tools 次',
        ].join(' · ');
        _hints.update(
          blocks.length,
          (value) => '$value · $label',
          ifAbsent: () => label,
        );
        start = offset == 0 || offset == text.length ? offset : offset + 2;
      }
    }
    blocks.addAll(
      parseReply(text.substring(start), streaming: widget.streaming),
    );
    // Survey answers use the block index in the original, unsplit reply.
    if (blocks.any((b) => b is QuestionBlock)) {
      final original = parseReply(
        text,
        streaming: widget.streaming,
      ).indexed.where((e) => e.$2 is QuestionBlock).iterator;
      for (final (i, block) in blocks.indexed) {
        if (block is QuestionBlock && original.moveNext()) {
          _questionIndices[i] = original.current.$1;
        }
      }
    }
    return blocks;
  }

  List<ReplyBlock> _parse() {
    final search = widget.message.search;
    _loadIcons = false;
    _inlineImages = {};
    final blocks = _parseRounds();
    if (widget.streaming || search == null) return blocks;
    final icons =
        widget.autoLoadImages &&
        search.sources.any((source) => source.favicon != null);
    if (!icons && search.images.isEmpty) return blocks;
    final citations = CitationSyntax(search.sources);
    final images = _images;
    // Match the renderer's syntax, including escaped examples, references
    // and code spans. Only actually embedded images leave the gallery.
    void collect(md.Node node) {
      if (node is! md.Element) return;
      if (node.tag == 'img') {
        final id = images.resolve(node.attributes['src']);
        if (id != null) _inlineImages.add(id);
      } else {
        node.children?.forEach(collect);
      }
    }

    for (final block in blocks) {
      switch (block) {
        case MarkdownBlock(text: final text) ||
            NoticeBlock(content: final text) ||
            DetailsBlock(content: final text):
          md.Document(
            extensionSet: _replyExtensions,
            inlineSyntaxes: [FormulaSyntax(), ReplyInlineSyntax(), citations],
            encodeHtml: false,
          ).parseLines(text.split('\n')).forEach(collect);
        case SearchImageBlock():
          _inlineImages.add(block.id);
        case HtmlBlock() when widget.renderHtmlCards && !block.page:
          _inlineImages.addAll(ReplyHtml.embeddedImages(block, images));
        default:
          break;
      }
    }
    _loadIcons = icons && citations.hosts.length <= 3;
    return blocks;
  }

  @override
  void didUpdateWidget(ReplyBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message != widget.message ||
        oldWidget.streaming != widget.streaming ||
        oldWidget.renderHtmlCards != widget.renderHtmlCards ||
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
        while (end < _blocks.length &&
            !_hints.containsKey(end) &&
            _blocks[end] is ReadingBlock) {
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
      // Markdown also wraps flows and steps in a pre node.
      codeblockDecoration: const BoxDecoration(),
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
    final images = _images;
    Widget markdown(String text, {bool live = false}) => _ReplyMarkdown(
      key: ValueKey((search, _loadIcons, widget.autoLoadImages)),
      data: text,
      live: live,
      styleSheet: sheet,
      inlineSyntaxes: [
        FormulaSyntax(),
        ReplyInlineSyntax(),
        if (search != null) CitationSyntax(search.sources),
      ],
      builders: {
        'formula': FormulaBuilder(),
        'mark': HighlightBuilder(),
        'sup': ScriptBuilder(),
        'sub': ScriptBuilder(),
        ...readingTableBuilders,
        'img': images,
        'pre': ReplyCodeBuilder(live: live),
        'reading-flow': FlowBuilder(),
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

    Widget liveMarkdown(String text) {
      final parts = streamingMarkdown(text);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: sheet.blockSpacing!,
        children: [
          for (final (i, part) in parts.indexed)
            KeyedSubtree(
              key: ValueKey(i),
              child: markdown(part, live: i == parts.length - 1),
            ),
        ],
      );
    }

    Widget hint(String label) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Text(
        label,
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant.withValues(alpha: .8),
        ),
      ),
    );
    final submit = widget.onSubmit;
    final answer = widget.nextMessage?.answer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.message.modelTurn case final turn?) ReplyDetails(turn),
        for (final (index, block, end) in _sections) ...[
          if (_hints[index] case final label?)
            hint(label)
          else if (index != 0)
            const SizedBox(height: 18),
          MotionSwap(
            child: switch (block) {
              MarkdownBlock() => Align(
                alignment: Alignment.centerLeft,
                child: widget.streaming && index == _blocks.length - 1
                    ? liveMarkdown(block.text)
                    : markdown(block.text),
              ),
              HtmlBlock() =>
                block.page || widget.renderHtmlCards
                    ? ReplyHtml(block: block, images: images)
                    : markdown(block.code),
              ReadingBlock() => ReadingSection(
                blocks: _blocks.sublist(index, end).cast<ReadingBlock>(),
                markdown: markdown,
                liveMarkdown: widget.streaming && end == _blocks.length
                    ? liveMarkdown
                    : null,
              ),
              SearchImageBlock() => images.figure(block.id, block.caption),
              QuestionBlock() => ReplyQuestions(
                block: block,
                closed:
                    widget.nextMessage != null || widget.message.interrupted,
                submitted: answer?.block == (_questionIndices[index] ?? index)
                    ? answer?.selections
                    : null,
                onSubmit: submit == null
                    ? null
                    : (choices) =>
                          submit(_questionIndices[index] ?? index, choices),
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
        if (_hints[_blocks.length] case final label?) hint(label),
        if (!widget.streaming && search != null) ...[
          // Keep completed drawings visible even if the model forgot to
          // reference them or the user stopped before the final text arrived.
          for (final (index, image) in search.images.indexed)
            if (image.drawingId != null &&
                !_inlineImages.contains(search.imageOffset + index + 1))
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _images.figure(search.imageOffset + index + 1, ''),
              ),
          if (search.requestCount > 0 || search.sources.isNotEmpty) ...[
            const SizedBox(height: 6),
            SearchReferences(
              results: search,
              onOpenLink: widget.onOpenLink,
              inlineImages: _inlineImages,
              onCopyLink: widget.onCopyLink,
              cacheScope: widget.imageCacheScope,
            ),
          ],
        ],
      ],
    );
  }
}

// Animate the already formatted spans of the active paragraph or heading.
// Keep the renderer's own widgets for tables, code, images and mixed content.
class _ReplyMarkdown extends MarkdownBody {
  _ReplyMarkdown({
    super.key,
    required super.data,
    required this.live,
    required super.styleSheet,
    required super.inlineSyntaxes,
    required super.builders,
    required super.imageBuilder,
    required super.onTapLink,
  }) : super(
         selectable: true,
         forceStrutHeight: false,
         extensionSet: _replyExtensions,
       );

  final bool live;

  @override
  Widget build(BuildContext context, List<Widget>? children) {
    if (!live || MediaQuery.disableAnimationsOf(context)) {
      return super.build(context, children);
    }
    if (children?.lastOrNull case Column(
      children: [Wrap(children: [final SelectableText text])],
    )) {
      final span = text.textSpan;
      if (span != null) {
        return super.build(context, [
          ...children!.take(children.length - 1),
          StreamingText(
            span.toPlainText(includeSemanticsLabels: false),
            style: styleSheet?.p,
            formatted: text,
          ),
        ]);
      }
    }
    return super.build(context, children);
  }
}
