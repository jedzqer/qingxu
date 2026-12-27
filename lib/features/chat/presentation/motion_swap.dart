// ignore: deprecated_member_use
import 'package:flutter/material.dart';

enum MotionSize {
  icon(150, 100, .90),
  component(200, 140, .97),
  page(240, 160, .992);

  const MotionSize(this.enterMs, this.exitMs, this.scale);
  final int enterMs;
  final int exitMs;
  final double scale;

  Widget transition(Widget child, Animation<double> animation) =>
      FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: animation.drive(Tween(begin: scale, end: 1.0)),
          child: child,
        ),
      );
}

class MotionSwap extends StatelessWidget {
  const MotionSwap({
    super.key,
    required this.child,
    this.size = MotionSize.component,
  });
  final Widget child;
  final MotionSize size;

  // Keep the same keyed subtree when a child starts fading out. Only the
  // incoming child should participate in taps, keyboard focus and semantics.
  static Widget _layer(Widget child, {required bool outgoing}) => IgnorePointer(
    key: child.key,
    ignoring: outgoing,
    child: ExcludeFocus(
      excluding: outgoing,
      child: ExcludeSemantics(excluding: outgoing, child: child),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.center,
        children: [
          if (!reduced)
            for (final old in previous) _layer(old, outgoing: true),
          if (current != null) _layer(current, outgoing: false),
        ],
      ),
      duration: reduced ? Duration.zero : Duration(milliseconds: size.enterMs),
      reverseDuration: reduced
          ? Duration.zero
          : Duration(milliseconds: size.exitMs),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: size.transition,
      child: child,
    );
  }
}
