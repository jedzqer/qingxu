import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

sealed class ReplyBlock {
  const ReplyBlock();
}

final class MarkdownBlock extends ReplyBlock {
  const MarkdownBlock(this.text);
  final String text;
}

final class HtmlBlock extends ReplyBlock {
  const HtmlBlock(this.source, {required this.page});
  final String source;
  final bool page;
  String get code => '```html\n$source\n```';
}

final class PendingBlock extends ReplyBlock {
  const PendingBlock();
}

final _imageReference = RegExp(r'^image://([1-9][0-9]*)$');

int? replyImageId(String? source) {
  final digits = _imageReference.firstMatch(source ?? '')?[1];
  return digits == null ? null : int.tryParse(digits);
}

// IDs refer only to images returned by the search for this response.
final class SearchImageBlock extends ReplyBlock {
  const SearchImageBlock(this.id, this.caption);
  final int id;
  final String caption;
}

sealed class ReadingBlock extends ReplyBlock {
  const ReadingBlock(this.title);
  final String title;
}

final class NoticeBlock extends ReadingBlock {
  const NoticeBlock({
    required this.level,
    required String title,
    required this.content,
  }) : super(title);
  final String level;
  final String content;
}

final class MetricsBlock extends ReadingBlock {
  const MetricsBlock(super.title, this.items, this.caption);
  final List<({String label, String value, String unit})> items;
  final String caption;
}

final class DetailsBlock extends ReadingBlock {
  const DetailsBlock(super.title, this.content);
  final String content;
}

final class QuestionBlock extends ReplyBlock {
  const QuestionBlock(this.questions);
  final List<ChoiceQuestion> questions;
}

final class ChoiceQuestion {
  const ChoiceQuestion({
    required this.title,
    required this.multiple,
    required this.options,
  });
  final String title;
  final bool multiple;
  final List<String> options;
}

// Scan fences and component boundaries together so code examples stay literal.
final _markers = RegExp(
  r'^ {0,3}(?:(?<fence>`+|~{3,})(?<info>[^\r\n]*)|(?<details><details>)'
  r'|>[ \t]*\[!(?<alert>\w+)\](?<title>[^\r\n]*))'
  r'|(?<close></details>)[ \t]*(?=\r?$)',
  multiLine: true,
  caseSensitive: false,
);
final _summary = RegExp(
  r'\s*<summary>\s*([^\s<][^<\r\n]*)</summary>',
  caseSensitive: false,
);
final _quotedLine = RegExp(r'\r?\n {0,3}>[ \t]?([^\r\n]*)');
const _alerts = {
  'NOTE': 'info',
  'TIP': 'tip',
  'IMPORTANT': 'important',
  'WARNING': 'warning',
  'CAUTION': 'caution',
  'SUCCESS': 'success',
  'ERROR': 'error',
  'SUMMARY': 'summary',
};

// Hold back unfinished component headers while their delimiters arrive.
final _partialHeader = RegExp(
  r'^ {0,3}(?:<details>\s*(?:<\w*|<summary>[^\r\n]*)?'
  r'|<d\w*|>[ \t]*\[!\w*\]?[ \t]*)(?![\s\S])',
  multiLine: true,
  caseSensitive: false,
);

List<ReplyBlock> parseReply(String text, {bool streaming = false}) =>
    _parseReply(text, streaming: streaming);

/// Avoid teaching the model unsupported formats from older replies. Keep
/// supported components and ordinary code examples verbatim for follow-ups.
String replyForHistory(String text) {
  if (!text.contains('qingxu')) return text;
  final output = StringBuffer();
  var cursor = 0;
  _parseReply(
    text,
    onFallback: (start, end, content) {
      output.write(text.substring(cursor, start));
      output.write(content);
      cursor = end;
    },
  );
  if (cursor == 0) return text;
  output.write(text.substring(cursor));
  return output.toString();
}

List<ReplyBlock> _parseReply(
  String text, {
  bool streaming = false,
  void Function(int start, int end, String content)? onFallback,
}) {
  final blocks = <ReplyBlock>[];
  var start = 0;
  String? fence;
  int? body;
  var opening = 0;
  String? html;
  const formats = {'qingxu', 'html-card', 'html'};

  void addComponent(ReplyBlock block, int end) {
    if (block is MarkdownBlock) {
      onFallback?.call(opening, end, block.text);
    }
    blocks.add(block);
  }

  void markdownUntil(int end) {
    var content = text.substring(start, end);
    if (start != 0) content = content.replaceFirst(RegExp(r'^[\r\n]+'), '');
    if (end < text.length) content = content.trimRight();
    if (content.trim().isNotEmpty) blocks.add(MarkdownBlock(content));
  }

  Match? summary;
  for (final match in _markers.allMatches(text)) {
    if (match.start < start) continue;
    final marker = match.namedGroup('fence');
    if (marker == null) {
      if (fence != null) continue;
      if (summary != null) {
        if (match.namedGroup('close') == null) continue;
        final content = text.substring(summary.end, match.start).trim();
        if (content.isNotEmpty) {
          markdownUntil(opening);
          blocks.add(DetailsBlock(summary[1]!.trim(), content));
          start = match.end;
        }
        summary = null;
      } else if (match.namedGroup('details') != null) {
        summary = _summary.matchAsPrefix(text, match.end);
        opening = match.start;
      } else if (_alerts[match.namedGroup('alert')?.toUpperCase()]
          case final level?) {
        var end = match.end;
        final lines = <String>[];
        while (end < text.length) {
          final line = _quotedLine.matchAsPrefix(text, end);
          if (line == null || line[1]!.trimLeft().startsWith('[!')) break;
          lines.add(line[1]!);
          end = line.end;
        }
        final content = lines.join('\n').trim();
        if (content.isEmpty) continue;
        markdownUntil(match.start);
        blocks.add(
          NoticeBlock(
            level: level,
            title: match.namedGroup('title')!.trim(),
            content: content,
          ),
        );
        start = end;
      }
      continue;
    }
    final info = match.namedGroup('info')!.trim();
    if (fence != null) {
      if (!marker.startsWith(fence) || info.isNotEmpty) continue;
      if (body != null) {
        final source = text.substring(body, match.start);
        if (html == null) {
          addComponent(_decode(source), match.end);
        } else {
          blocks.add(
            HtmlBlock(
              source
                  .replaceFirst(RegExp(r'^\r?\n'), '')
                  .replaceFirst(RegExp(r'\r?\n$'), ''),
              page: html == 'html',
            ),
          );
          html = null;
        }
        start = match.end;
        body = null;
      }
      fence = null;
      continue;
    }
    if (summary == null &&
        streaming &&
        match.end == text.length &&
        formats.any((name) => '```$name'.startsWith(marker + info)) &&
        !formats.contains(info)) {
      // A partial opening marker can still turn into ordinary Markdown.
      markdownUntil(match.start);
      return blocks;
    }
    if (marker.length < 3 || (marker.startsWith('`') && info.contains('`'))) {
      continue;
    }
    fence = marker;
    if (summary == null && marker == '```' && formats.contains(info)) {
      html = info == 'qingxu' ? null : info;
      markdownUntil(match.start);
      opening = match.start;
      body = match.end;
    }
  }
  if (summary != null) {
    markdownUntil(opening);
    if (streaming) {
      blocks.add(const PendingBlock());
    } else {
      blocks.add(
        MarkdownBlock(
          [
            summary[1]!.trim(),
            text.substring(summary.end).trim(),
          ].join('\n').trim(),
        ),
      );
    }
  } else if (body == null) {
    final partial = streaming && fence == null
        ? _partialHeader.allMatches(text, start).firstOrNull
        : null;
    markdownUntil(partial?.start ?? text.length);
  } else if (streaming) {
    blocks.add(const PendingBlock());
  } else if (html != null) {
    blocks.add(MarkdownBlock('```html${text.substring(body)}'));
  } else {
    addComponent(_fallback(text.substring(body)), text.length);
  }
  return blocks;
}

ReplyBlock _decode(String source) {
  try {
    final data = jsonDecode(source);
    if (data is! Map) throw const FormatException();
    switch (data['type']) {
      case 'image':
        final id = data['id'];
        if (id is! int || id < 1) throw const FormatException();
        final caption = data['caption'];
        return SearchImageBlock(id, caption is String ? caption.trim() : '');
      case 'question':
        final questions = _items(data['questions'], 8).map((item) {
          if (item is! Map ||
              (item['type'] != 'single' && item['type'] != 'multiple')) {
            throw const FormatException();
          }
          final options = _strings(item['options'], 12);
          if (options.toSet().length != options.length) {
            throw const FormatException();
          }
          return ChoiceQuestion(
            title: _text(item['title']),
            multiple: item['type'] == 'multiple',
            options: options,
          );
        }).toList();
        return QuestionBlock(questions);
      case 'metrics':
        return _metrics(data);
    }
  } on FormatException {
    // Malformed or truncated content is text only, never interactive.
  }
  return _fallback(source);
}

String _optional(Object? value) => value is String ? value.trim() : '';

MetricsBlock _metrics(Map data) => MetricsBlock(
  _optional(data['title']),
  _rows(data['items'], 12, (item) {
    final row = _items(item, 3);
    final value = row.elementAtOrNull(1);
    return (
      label: _text(row.first),
      value: value is num && value.isFinite ? value.toString() : _text(value),
      unit: _optional(row.elementAtOrNull(2)),
    );
  }),
  _optional(data['caption']),
);

// Independent items can survive a malformed sibling. Surveys still require
// exact option positions and are validated as a whole.
List<T> _rows<T>(Object? items, int limit, T Function(Object?) decode) {
  final rows = <T>[];
  for (final item in _items(items, limit)) {
    try {
      rows.add(decode(item));
    } on FormatException {
      continue;
    }
  }
  if (rows.isEmpty) throw const FormatException();
  return rows;
}

String _text(Object? value) {
  if (value is! String || value.trim().isEmpty) throw const FormatException();
  return value.trim();
}

List<Object?> _items(Object? value, int limit) {
  if (value is! List || value.isEmpty || value.length > limit) {
    throw const FormatException();
  }
  return value;
}

List<String> _strings(Object? value, int limit) {
  final items = _items(value, limit);
  if (items.length < 2) throw const FormatException();
  return items.map(_text).toList();
}

// Recover complete strings and numbers even when the stream stopped inside an object.
final _values = RegExp(
  r'("(?:[^"\\]|\\.)*"|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)(\s*:)?',
);

MarkdownBlock _fallback(String source) {
  final raw = source.trim();
  if (raw.isNotEmpty && !raw.contains(RegExp(r'[\[{}"]'))) {
    return MarkdownBlock(raw);
  }
  final parts = <String>[];
  var skip = false;
  for (final match in _values.allMatches(source)) {
    if (match[2] != null) {
      skip = const {'"type"', '"level"', '"id"', '"url"'}.contains(match[1]);
    } else if (skip) {
      skip = false;
    } else {
      try {
        final value = jsonDecode(match[1]!);
        if (value is num) {
          if (value.isFinite) parts.add(value.toString());
        } else {
          parts.add(_text(value));
        }
      } on FormatException {
        continue;
      }
    }
  }
  return MarkdownBlock(parts.isEmpty ? '这段内容未能完整显示。' : parts.join('\n\n'));
}

String _imageLabel(String alt) => alt.isEmpty ? '[图片]' : '[图片：$alt]';

// Keep the surrounding Markdown verbatim, including examples in code spans
// and fences. Internal image destinations have no meaning in the next turn.
final _copyImages = RegExp(
  r'^(?: {4}|\t).*|' // Indented code.
  r'^ {0,3}(`{3,}|~{3,})[^\n]*\n[\s\S]*?(?:^ {0,3}\1[`~]*\s*$|(?![\s\S]))|'
  r'(`+)[\s\S]*?\2|\\.|' // Inline code and escaped characters.
  r'!\[([^\]\n]*)\]\(\s*<?image://[1-9][0-9]*>?(?:\s+"[^"]*")?\s*\)',
  multiLine: true,
);

String _copyMarkdown(String text) {
  if (!text.contains('image://')) return text;
  return text.replaceAllMapped(
    _copyImages,
    (m) => m[3] == null ? m[0]! : _imageLabel(m[3]!),
  );
}

String _copyCard(String source) {
  if (!source.contains('image://')) return source;
  final fragment = html.parseFragment(source);
  for (final image in fragment.querySelectorAll('img')) {
    if (replyImageId(image.attributes['src']) != null) {
      image.replaceWith(dom.Text(_imageLabel(image.attributes['alt'] ?? '')));
    }
  }
  return fragment.outerHtml;
}

/// Copy the readable content without requiring a client that speaks this protocol.
String readableReply(String text) => parseReply(text)
    .map(
      (block) => switch (block) {
        MarkdownBlock() => _copyMarkdown(block.text),
        HtmlBlock() => block.page ? block.code : _copyCard(block.source),
        SearchImageBlock() => _imageLabel(block.caption),
        ReadingBlock() => _readableBlock(block),
        QuestionBlock() =>
          block.questions
              .map(
                (q) => [
                  q.title,
                  ...q.options.map((option) => '- $option'),
                ].join('\n'),
              )
              .join('\n\n'),
        PendingBlock() => '',
      },
    )
    .join('\n\n');

String _readableBlock(ReadingBlock block) => [
  if (block.title.isNotEmpty) block.title,
  ...switch (block) {
    NoticeBlock() => [_copyMarkdown(block.content)],
    DetailsBlock() => [_copyMarkdown(block.content)],
    MetricsBlock() => [
      for (final item in block.items) '${item.label}　${item.value}${item.unit}',
      if (block.caption.isNotEmpty) block.caption,
    ],
  },
].join('\n');
