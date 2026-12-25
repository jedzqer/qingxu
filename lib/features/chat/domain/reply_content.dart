import 'dart:convert';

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

// IDs refer only to images returned by the search for this response.
final class SearchImageBlock extends ReplyBlock {
  const SearchImageBlock(this.id, this.caption);
  final int id;
  final String caption;
}

final class NoticeBlock extends ReplyBlock {
  const NoticeBlock({
    required this.level,
    required this.title,
    required this.content,
  });
  final String level;
  final String title;
  final String content;
}

final class ComparisonBlock extends ReplyBlock {
  const ComparisonBlock({required this.columns, required this.rows});
  final List<String> columns;
  final List<List<String>> rows;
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

// Track ordinary code fences too: examples nested in a longer fence stay code.
final _fences = RegExp(r'^ {0,3}(`+|~{3,})([^\r\n]*)', multiLine: true);

List<ReplyBlock> parseReply(String text, {bool streaming = false}) {
  final blocks = <ReplyBlock>[];
  var start = 0;
  String? fence;
  int? body;
  String? html;
  const formats = {'qingxu', 'html-card', 'html'};

  void markdownUntil(int end) {
    var content = text.substring(start, end);
    if (start != 0) content = content.replaceFirst(RegExp(r'^[\r\n]+'), '');
    if (end < text.length) content = content.trimRight();
    if (content.trim().isNotEmpty) blocks.add(MarkdownBlock(content));
  }

  for (final match in _fences.allMatches(text)) {
    final marker = match[1]!;
    final info = match[2]!.trim();
    if (fence != null) {
      if (!marker.startsWith(fence) || info.isNotEmpty) continue;
      if (body != null) {
        final source = text.substring(body, match.start);
        if (html == null) {
          blocks.add(_decode(source));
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
    if (streaming &&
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
    if (marker == '```' && formats.contains(info)) {
      html = info == 'qingxu' ? null : info;
      markdownUntil(match.start);
      body = match.end;
    }
  }
  if (body == null) {
    markdownUntil(text.length);
  } else {
    blocks.add(
      streaming
          ? const PendingBlock()
          : html != null
          ? MarkdownBlock('```html${text.substring(body)}')
          : _fallback(text.substring(body)),
    );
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
      case 'notice':
        final level = data['level'];
        if (level != 'info' && level != 'important' && level != 'warning') {
          throw const FormatException();
        }
        return NoticeBlock(
          level: level as String,
          title: _text(data['title']),
          content: _text(data['content']),
        );
      case 'comparison':
        final columns = _strings(data['columns'], 12);
        final rows = _items(data['rows'], 100).map((row) {
          final cells = _items(row, columns.length);
          if (cells.length != columns.length) throw const FormatException();
          return [
            for (final cell in cells)
              cell is num ? cell.toString() : _text(cell),
          ];
        }).toList();
        return ComparisonBlock(columns: columns, rows: rows);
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
    }
  } on FormatException {
    // Malformed or truncated content is text only, never interactive.
  }
  return _fallback(source);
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

// Recover complete strings even when the stream stopped inside an object.
final _values = RegExp(r'("(?:[^"\\]|\\.)*")(\s*:)?');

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
        parts.add(_text(jsonDecode(match[1]!)));
      } on FormatException {
        continue;
      }
    }
  }
  return MarkdownBlock(parts.isEmpty ? '这段内容未能完整显示。' : parts.join('\n\n'));
}

/// Copy the readable content without requiring a client that speaks this protocol.
String readableReply(String text) => parseReply(text)
    .map(
      (block) => switch (block) {
        MarkdownBlock() => block.text,
        HtmlBlock() => block.page ? block.code : block.source,
        SearchImageBlock() =>
          block.caption.isEmpty ? '[图片]' : '[图片：${block.caption}]',
        NoticeBlock() => [block.title, block.content].join('\n'),
        ComparisonBlock() => [
          block.columns,
          ...block.rows,
        ].map((row) => row.join('\t')).join('\n'),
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
