// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;

final _break = RegExp(r'\\$');
final _arrow = RegExp(
  r'^(?:(?:&#(?:x20|32);|&nbsp;)\s*)*↓$',
  caseSensitive: false,
);
final _markup = RegExp(r'^(?: {4}|\t| {0,3}(?:[#>|]|~~~|```|[-+*] |\d+[.)] ))');

String _line(String value) => value.trim().replaceFirst(_break, '').trimRight();

// Match alternating lines without consuming surrounding Markdown.
List<String> _stages(String? Function(int) at) {
  final stages = <String>[];
  for (var i = 0; ; i += 2) {
    final label = _line(at(i) ?? '');
    if (label.isEmpty || _arrow.hasMatch(label)) break;
    stages.add(label);
    if (!_arrow.hasMatch(_line(at(i + 1) ?? ''))) break;
  }
  return stages;
}

class FlowSyntax extends md.BlockSyntax {
  const FlowSyntax();
  @override
  RegExp get pattern => _arrow;

  @override
  bool canParse(md.BlockParser parser) =>
      pattern.hasMatch(_line(parser.next?.content ?? '')) &&
      _read(parser).length >= 2;

  List<String> _read(md.BlockParser parser) => _stages((i) {
    final line = parser.peek(i)?.content;
    if (line == null || (i.isEven && _markup.hasMatch(line))) return null;
    return line;
  });

  @override
  md.Node parse(md.BlockParser parser) {
    final stages = _read(parser);
    for (var i = 0; i < stages.length * 2 - 1; i++) {
      parser.advance();
    }
    return _FlowNode(stages);
  }
}

class _FlowNode extends md.Element {
  _FlowNode(this.stages) : super.empty('reading-flow');
  final List<String> stages;
}

class FlowBuilder extends MarkdownElementBuilder {
  @override
  bool isBlockElement() => true;

  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => ReadingFlow((element as _FlowNode).stages);
}

class ReadingFlow extends StatelessWidget {
  const ReadingFlow(this.stages, {super.key});
  final List<String> stages;

  static ReadingFlow? fromText(String text, {required bool live}) {
    final lines = text.trim().split('\n');
    // Keep completed cards in place while the next label is in flight.
    if (live && _arrow.hasMatch(_line(lines.last))) {
      lines.removeLast();
    }
    final stages = <String>[];
    final group = <String>[];
    for (final (i, raw) in lines.indexed) {
      final line = _line(raw);
      if (line.isEmpty) return null;
      if (_arrow.hasMatch(line)) {
        if (group.isEmpty) return null;
        stages.add(group.join('\n'));
        group.clear();
        continue;
      }
      if (group.isNotEmpty && !(live && i == lines.length - 1)) {
        final arrow = line.indexOf('→');
        if (arrow <= 0 || arrow == line.length - 1) return null;
      }
      group.add(line);
    }
    if (stages.isEmpty || group.isEmpty) return null;
    stages.add(group.join('\n'));
    return ReadingFlow(stages);
  }

  Widget _recommendation(ThemeData theme, String row) {
    final split = row.indexOf('→') + 1;
    if (split == 0) return SelectableText(row);
    return SelectableText.rich(
      TextSpan(
        style: theme.textTheme.bodyMedium,
        children: [
          TextSpan(text: row.substring(0, split)),
          TextSpan(
            text: row.substring(split),
            style: TextStyle(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, label) in stages.indexed) ...[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Center(
                    child: Icon(
                      Icons.arrow_downward_rounded,
                      size: 20,
                      color: scheme.primary,
                    ),
                  ),
                ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: .08),
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: .14),
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SelectableText(
                      label.split('\n').first,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(
                        height: 1.45,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    for (final row in label.split('\n').skip(1))
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: _recommendation(theme, row),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
