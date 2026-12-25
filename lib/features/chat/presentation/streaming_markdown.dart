// Preview only. Copy, persist and render the completed reply from the original.
// Separate stable paragraphs so only the growing tail needs reparsing.
final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})');
final _continuation = RegExp(r'^(?:\s|>|(?:[-+*]|\d+[.)])(?:\s|$))');
final _marker = RegExp(r'^ {0,3}(?:#{1,6}|[-+*>]|\d+[.)]|`{1,2}|~{1,2})\s*$');
final _separator = RegExp(r'^[ :|-]*$');
final _definition = RegExp(r'^ {0,3}\[[^\]]+\]:', multiLine: true);

List<String> streamingMarkdown(String source) {
  final lines = source.split('\n');
  final parts = <String>[];
  // Reference links may resolve across paragraph boundaries.
  final split = !_definition.hasMatch(source);
  var start = 0;
  String? fence;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (fence != null) {
      final end = line.trim();
      if (end.startsWith(fence) && end.replaceAll(fence[0], '').isEmpty) {
        fence = null;
      } else if (i == lines.length - 1 &&
          end.isNotEmpty &&
          fence.startsWith(end)) {
        lines[i] = '';
      }
      continue;
    }
    if (split &&
        i > start &&
        lines[i - 1].trim().isEmpty &&
        line.isNotEmpty &&
        !_continuation.hasMatch(line)) {
      final block = lines.sublist(start, i).join('\n').trimRight();
      if (block.isNotEmpty) parts.add(block);
      start = i;
    }
    fence = _fence.firstMatch(line)?[1];
    if (fence != null || i != lines.length - 1) continue;
    final previous = i == 0 ? '' : lines[i - 1].trim();
    if (previous.startsWith('|') &&
        _separator.hasMatch(line) &&
        (i < 2 || !lines[i - 2].trimLeft().startsWith('|')) &&
        _dashes.allMatches(line).length < _columnCount(previous)) {
      lines[i - 1] = lines[i] = '';
    } else if (line.trimLeft().startsWith('|') && !previous.startsWith('|')) {
      // A table isn't recognized until its delimiter row arrives.
      lines[i] = '';
    } else if (_marker.hasMatch(line)) {
      lines[i] = '';
    } else if (!line.startsWith('    ')) {
      lines[i] = _previewInline(line);
    }
  }
  final tail = lines.sublist(start).join('\n').trimRight();
  if (tail.isNotEmpty) parts.add(tail);
  return parts;
}

final _dashes = RegExp(r'-+');
final _pipe = RegExp(r'(?<!\\)\|');
int _columnCount(String header) =>
    _pipe.allMatches(header).length - (header.endsWith('|') ? 1 : 0);

final _tokens = RegExp(r'\\.|`+|\*\*?|__?|~~|!?\[|\]\(?');
final _citation = RegExp(r'^\[\d+\]$');
final _word = RegExp(r'\w');

// Temporarily close emphasis and code. Never invent a link destination.
String _previewInline(String line) {
  final open = <String>[];
  int? label;
  var skipUntil = 0;
  for (final match in _tokens.allMatches(line)) {
    if (match.start < skipUntil) continue;
    final token = match[0]!;
    if (token.startsWith('\\')) continue;
    final last = open.lastOrNull;
    if (last != null && last.startsWith('`') && token != last) continue;
    if (token.endsWith('[')) {
      label = match.start;
    } else if (token.startsWith(']')) {
      if (label == null) continue;
      if (token == '](') {
        final end = _linkEnd(line, match.end);
        if (end == null) {
          line = line.substring(0, match.start);
          break;
        }
        skipUntil = end;
      } else if (match.end == line.length &&
          !_citation.hasMatch(line.substring(label)) &&
          (label == 0 || line[label - 1] != ']')) {
        line = line.substring(0, match.start);
        break;
      }
      label = null;
    } else if (token == last) {
      open.removeLast();
    } else if (match.end == line.length) {
      line = line.substring(0, match.start);
    } else if (token.startsWith('`') ||
        (line[match.end].trim().isNotEmpty &&
            !(token.startsWith('_') &&
                match.start > 0 &&
                _word.hasMatch(line[match.start - 1])))) {
      open.add(token);
    }
  }
  if (label != null) {
    line = line.replaceRange(label, line.indexOf('[', label) + 1, '');
  }
  return line.trimRight() + open.reversed.join();
}

// Parentheses in URLs can be balanced or escaped. Don't treat formatting
// characters in the destination as part of the surrounding paragraph.
int? _linkEnd(String line, int start) {
  var depth = 1;
  for (var i = start; i < line.length; i++) {
    if (line[i] == '\\') {
      i++;
    } else if (line[i] == '(') {
      depth++;
    } else if (line[i] == ')' && --depth == 0) {
      return i + 1;
    }
  }
  return null;
}
