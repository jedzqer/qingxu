// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

class StreamingText extends StatefulWidget {
  const StreamingText(
    this.text, {
    super.key,
    required this.style,
    this.finished,
  });
  final String text;
  final TextStyle? style;
  final Widget? finished;

  @override
  State<StreamingText> createState() => _StreamingTextState();
}

class _StreamingTextState extends State<StreamingText>
    with SingleTickerProviderStateMixin {
  static const _fadeMs = 190;
  final _tail = <({int offset, int start})>[];
  late final Ticker _ticker = createTicker(_tick);
  int get _now =>
      SchedulerBinding.instance.currentFrameTimeStamp.inMilliseconds;

  @override
  void initState() {
    super.initState();
    if (widget.finished == null) _append(0);
  }

  @override
  void didUpdateWidget(StreamingText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text == widget.text) return;
    if (widget.text.startsWith(oldWidget.text)) {
      _append(oldWidget.text.length);
    } else {
      _tail.clear();
      if (widget.finished == null) _append(0);
    }
  }

  void _append(int offset) {
    // Keep a single settled span and bound the stagger for buffered chunks.
    final chars = widget.text.substring(offset).characters.takeLast(32);
    var index = widget.text.length - chars.string.length;
    final now = _now;
    var start = _tail.isEmpty
        ? now
        : _tail.last.start.clamp(now, now + 96).toInt();
    for (final char in chars) {
      _tail.add((offset: index, start: start));
      index += char.length;
      if (start < now + 96) start += 8;
    }
    if (!_ticker.isActive) _ticker.start();
  }

  void _tick(Duration elapsed) {
    setState(() {
      _tail.removeWhere((entry) => _now - entry.start >= _fadeMs);
      if (_tail.isEmpty) _ticker.stop();
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_tail.isEmpty || MediaQuery.disableAnimationsOf(context)) {
      return widget.finished ??
          SelectableText(widget.text, style: widget.style);
    }
    final color =
        widget.style?.color ?? Theme.of(context).colorScheme.onSurface;
    final spans = <TextSpan>[];
    for (var i = 0; i < _tail.length; i++) {
      final entry = _tail[i];
      final end = i + 1 < _tail.length
          ? _tail[i + 1].offset
          : widget.text.length;
      final t = Curves.easeOutCubic.transform(
        ((_now - entry.start) / _fadeMs).clamp(0.0, 1.0),
      );
      // Offset the painted glyph without changing line breaks or baselines.
      spans.add(
        TextSpan(
          text: widget.text.substring(entry.offset, end),
          style: TextStyle(
            color: Colors.transparent,
            shadows: [
              Shadow(
                color: color.withValues(alpha: t),
                offset: Offset(0, 5 * (1 - t)),
              ),
            ],
          ),
        ),
      );
    }
    return SelectableText.rich(
      TextSpan(
        text: widget.text.substring(0, _tail.first.offset),
        children: spans,
      ),
      style: widget.style,
    );
  }
}
