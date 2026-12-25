import 'dart:collection';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

class StreamingText extends StatefulWidget {
  const StreamingText(
    this.text, {
    super.key,
    required this.style,
    this.formatted,
  });
  final String text;
  final TextStyle? style;
  final SelectableText? formatted;

  @override
  State<StreamingText> createState() => _StreamingTextState();
}

class _StreamingTextState extends State<StreamingText>
    with SingleTickerProviderStateMixin {
  static const _fadeMs = 145;
  static const _normalRate = 48.0;
  static const _catchUpSeconds = 0.18;
  final _tail = <({int offset, int start})>[];
  late final Ticker _ticker = createTicker(_tick);
  int get _now =>
      SchedulerBinding.instance.currentFrameTimeStamp.inMilliseconds;

  // Only lay out revealed graphemes, regardless of network chunk size.
  final _pending = Queue<int>();
  int _visible = 0;
  int _lastMs = 0;
  int _startedMs = 0;
  double _credit = 0;
  double _rate = _normalRate;
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) {
      _settle();
    } else if (_visible == 0) {
      _append(0);
    }
  }

  @override
  void didUpdateWidget(StreamingText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_reduced || !widget.text.startsWith(oldWidget.text)) {
      _settle();
    } else if (widget.text.length > oldWidget.text.length) {
      _append(oldWidget.text.length);
    }
  }

  void _settle() {
    _ticker.stop();
    _pending.clear();
    _tail.clear();
    _visible = widget.text.length;
  }

  void _append(int offset) {
    for (final char in widget.text.substring(offset).characters) {
      offset += char.length;
      _pending.add(offset);
    }
    if (!_ticker.isActive && _pending.isNotEmpty) {
      _startedMs = _lastMs = _now;
      _credit = 0;
      _reveal(1);
      _ticker.start();
    }
    // A pause never lowers the rate of the next burst. Keep the pace until
    // the queue drains instead of slowing down on the last few characters.
    _rate = math.max(_normalRate, _pending.length / _catchUpSeconds);
  }

  void _reveal(int count) {
    // All characters revealed in one frame share a single animated span.
    _tail.add((offset: _visible, start: _now));
    for (var i = 0; i < count; i++) {
      _visible = _pending.removeFirst();
    }
  }

  void _tick(Duration elapsed) {
    final now = _now;
    final dt = (now - _lastMs) / 1000;
    _lastMs = now;
    // Ease back in after a pause, without holding back a large burst.
    final ramp = _rate == _normalRate
        ? 0.5 + (now - _startedMs).clamp(0, 100) / 200
        : 1.0;
    _credit += dt * _rate * ramp;
    setState(() {
      _tail.removeWhere((entry) => now - entry.start >= _fadeMs);
      final count = math.min(_pending.length, _credit.floor());
      if (count > 0) {
        _reveal(count);
        _credit -= count;
      }
      if (_pending.isEmpty) _credit = math.min(_credit, 1.0);
      if (_tail.isEmpty && _pending.isEmpty) _ticker.stop();
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_tail.isEmpty && _pending.isEmpty) {
      return widget.formatted ??
          SelectableText(widget.text, style: widget.style);
    }
    final formatted = widget.formatted;
    final color =
        widget.style?.color ?? Theme.of(context).colorScheme.onSurface;
    final spans = <TextSpan>[];
    // Intersect the renderer's style runs with the reveal times. The Markdown
    // parser never runs on animation ticks, only when the source changes.
    var offset = 0;
    var frame = -1;
    void visit(TextSpan span, TextStyle? parent) {
      final style = parent?.merge(span.style) ?? span.style;
      final end = math.min(_visible, offset + (span.text?.length ?? 0));
      while (offset < end) {
        while (frame + 1 < _tail.length && _tail[frame + 1].offset <= offset) {
          frame++;
        }
        final stop = frame + 1 < _tail.length
            ? math.min(end, _tail[frame + 1].offset)
            : end;
        var ink = style;
        if (frame >= 0) {
          final t = Curves.easeOutCubic.transform(
            ((_now - _tail[frame].start) / _fadeMs).clamp(0.0, 1.0),
          );
          ink = (style ?? const TextStyle()).copyWith(
            color: Colors.transparent,
            shadows: [
              Shadow(
                color: (style?.color ?? color).withValues(alpha: t),
                offset: Offset(0, 3 * (1 - t)),
              ),
            ],
          );
        }
        spans.add(
          TextSpan(
            text: widget.text.substring(offset, stop),
            style: ink,
            recognizer: span.recognizer,
          ),
        );
        offset = stop;
      }
      for (final child in span.children ?? const <InlineSpan>[]) {
        if (offset >= _visible) break;
        visit(child as TextSpan, style);
      }
    }

    visit(formatted?.textSpan ?? TextSpan(text: widget.text), widget.style);
    return SelectableText.rich(
      TextSpan(children: spans),
      style: widget.style,
      strutStyle: formatted?.strutStyle,
      textAlign: formatted?.textAlign,
      textScaler: formatted?.textScaler,
    );
  }
}
