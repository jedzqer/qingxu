import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

import 'reply_formula.dart';
import 'reply_image.dart';
import 'search_results.dart';

const _thumbnail = Size(80, 60);

// Retain GFM's handling of code fences, escaped pipes and inline formatting.
// flutter_markdown_plus replaces any custom builder for 'table' with its own.
const _tag = 'reading-table';
final readingTableExtensions = md.ExtensionSet([
  for (final syntax in md.ExtensionSet.gitHubFlavored.blockSyntaxes)
    syntax is md.TableSyntax ? const _TableSyntax() : syntax,
], md.ExtensionSet.gitHubFlavored.inlineSyntaxes);
final readingTableBuilders = {_tag: _TableBuilder()};

class _TableSyntax extends md.TableSyntax {
  const _TableSyntax();

  @override
  md.Node? parse(md.BlockParser parser) {
    final table = super.parse(parser) as md.Element?;
    return table == null ? null : _TableNode(table.children!);
  }
}

class _TableNode extends md.Element {
  _TableNode(List<md.Node> sections) : super(_tag, sections);

  late ReadingTable table;

  @override
  void accept(md.NodeVisitor visitor) {
    if (visitor is! MarkdownBuilder) return super.accept(visitor);
    // The table owns its rows. Visiting tr/td separately would bypass it.
    if (!visitor.visitElementBefore(this)) return;
    final data = [
      for (final section in children!.cast<md.Element>())
        for (final row in section.children!.cast<md.Element>())
          row.children!.cast<md.Element>(),
    ];
    table = ReadingTable._rich(
      [
        for (final row in data)
          [
            for (final cell in row) TextSpan(children: [_span(cell, visitor)]),
          ],
      ],
      [
        for (final cell in data.first)
          switch (cell.attributes['align']) {
            'right' => TextAlign.right,
            'center' => TextAlign.center,
            _ => TextAlign.start,
          },
      ],
    );
    visitor.visitElementAfter(this);
  }

  InlineSpan _span(md.Node node, MarkdownBuilder builder) {
    if (node is! md.Element) return TextSpan(text: node.textContent);
    if (node.tag == 'formula') {
      return WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: formulaWidget(node, builder.styleSheet.p, inTable: true),
      );
    }
    if (node.tag == 'img') {
      final alt = node.attributes['alt'] ?? '';
      final images = builder.builders['img'];
      if (images is ReplyImages) {
        final id = images.resolve(node.attributes['src']);
        if (id != null) {
          return WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: SizedBox.fromSize(
              size: _thumbnail,
              child: images.figure(id, alt, layout: FigureLayout.thumbnail),
            ),
          );
        }
      }
      return TextSpan(text: alt.isEmpty ? '[图片]' : '[图片：$alt]');
    }
    if (node.tag == 'br') return const TextSpan(text: '\n');
    if (const {'mark', 'sup', 'sub'}.contains(node.tag)) {
      final child = builder.builders[node.tag]?.visitElementAfterWithContext(
        builder.delegate.context,
        node,
        null,
        builder.styleSheet.p,
      );
      if (child != null) {
        return WidgetSpan(alignment: PlaceholderAlignment.middle, child: child);
      }
    }
    if (node.tag == 'citation') {
      final digits = node.attributes['id']!
          .split('')
          .map((d) => '⁰¹²³⁴⁵⁶⁷⁸⁹'[int.parse(d)])
          .join();
      return TextSpan(
        text: '⁽$digits⁾',
        style: TextStyle(
          color: Theme.of(builder.delegate.context).colorScheme.outline,
        ),
        recognizer: builder.delegate.createLink(
          node.textContent,
          node.attributes['href'],
          '',
        ),
      );
    }
    if (node.tag == 'a' &&
        !node.children!.any((n) => n is md.Element && n.tag == 'img')) {
      return TextSpan(
        text: node.textContent,
        style: builder.styleSheet.a,
        recognizer: builder.delegate.createLink(
          node.textContent,
          node.attributes['href'],
          node.attributes['title'] ?? '',
        ),
      );
    }
    return TextSpan(
      style: switch (node.tag) {
        'td' || 'th' => null,
        _ => builder.styleSheet.styles[node.tag],
      },
      children: [
        for (final child in node.children ?? const <md.Node>[])
          _span(child, builder),
      ],
    );
  }
}

class _TableBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => true;

  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => (element as _TableNode).table;
}

/// Lay out Markdown tables as a grid or stacked rows to fit the screen.
class ReadingTable extends StatelessWidget {
  const ReadingTable._rich(this._cells, this._align);

  final List<List<TextSpan>> _cells;
  final List<TextAlign> _align;

  // SelectableText only accepts TextSpan descendants. Keep selection for
  // mixed cells through SelectionArea, which can host inline widgets.
  Widget _cell(TextSpan span, TextStyle style, [TextAlign? align]) {
    final textOnly = span.visitChildren((child) => child is! WidgetSpan);
    return textOnly
        ? SelectableText.rich(span, style: style, textAlign: align)
        : SelectionArea(
            child: Text.rich(span, style: style, textAlign: align),
          );
  }

  @override
  Widget build(BuildContext context) {
    if (_align.isEmpty || _cells.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final body = theme.textTheme.bodyLarge!.copyWith(
      color: theme.colorScheme.onSurface,
      height: 1.55,
    );
    final heading = body.copyWith(fontWeight: FontWeight.w600);
    final widths = List.filled(_align.length, 0.0);
    final compact = List.filled(_align.length, 0.0);
    final em = MediaQuery.textScalerOf(context).scale(body.fontSize!);
    final thumbnail = _thumbnail * (em / body.fontSize!);
    var hasImages = false;
    var widestLabel = 0.0;
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    for (final (r, row) in _cells.indexed) {
      for (final (c, cell) in row.indexed) {
        final dimensions = <PlaceholderDimensions>[];
        cell.visitChildren((span) {
          if (span is WidgetSpan) {
            hasImages = true;
            dimensions.add(
              PlaceholderDimensions(
                size: thumbnail,
                alignment: PlaceholderAlignment.middle,
              ),
            );
          }
          return true;
        });
        painter.text = TextSpan(
          style: r == 0 ? heading : body,
          children: [cell],
        );
        painter.setPlaceholderDimensions(dimensions);
        painter.layout();
        // SelectableText reserves space for a caret even in read-only mode.
        final width = painter.width.ceilToDouble() + 4;
        if (r == 0) widestLabel = math.max(widestLabel, width);
        widths[c] = math.max(widths[c], width + 16);
        // Let short descriptions wrap beside a thumbnail before stacking
        // the entire row. Always reserve space for one full image.
        final minimum = dimensions.isEmpty ? em * 4 : thumbnail.width + 4;
        final wrapped = math.max(minimum, width / 3);
        compact[c] = math.max(compact[c], math.min(width, wrapped) + 16);
      }
    }
    painter.dispose();
    final total = widths.fold(0.0, (sum, width) => sum + width);
    Widget grid(List<double> columns) => Table(
      defaultVerticalAlignment: hasImages
          ? TableCellVerticalAlignment.middle
          : TableCellVerticalAlignment.top,
      border: TableBorder(
        horizontalInside: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      columnWidths: {
        for (final (c, width) in columns.indexed) c: FlexColumnWidth(width),
      },
      children: [
        for (final (r, row) in _cells.indexed)
          TableRow(
            children: [
              for (final (c, cell) in row.indexed)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 10,
                  ),
                  child: _cell(cell, r == 0 ? heading : body, _align[c]),
                ),
            ],
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, space) {
        if (total <= space.maxWidth) return grid(widths);
        if (hasImages && compact.fold(0.0, (a, b) => a + b) <= space.maxWidth) {
          return grid(compact);
        }
        if (_cells.length == 1) {
          return Wrap(
            spacing: 16,
            children: [for (final label in _cells.first) _cell(label, heading)],
          );
        }
        // Share a label column across all records. Long labels can wrap
        // independently, leaving the majority of the line for the value.
        return _stacked(
          heading,
          body,
          math.min(widestLabel, space.maxWidth * .36),
        );
      },
    );
  }

  Widget _stacked(TextStyle heading, TextStyle body, double labelWidth) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (r, row) in _cells.skip(1).indexed) ...[
          if (r > 0) const Divider(height: 28),
          for (final (c, cell) in row.indexed)
            Padding(
              padding: EdgeInsets.only(top: c == 0 ? 0 : 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (labelWidth > 0) ...[
                    SizedBox(
                      width: labelWidth,
                      child: _cell(_cells.first[c], heading),
                    ),
                    const SizedBox(width: 14),
                  ],
                  Expanded(child: _cell(cell, c == 0 ? heading : body)),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
