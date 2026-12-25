// ignore: deprecated_member_use
import 'package:flutter/material.dart';

class MotionSwap extends StatelessWidget {
  const MotionSwap({super.key, required this.child});
  final Widget child;

  static Widget _transition(Widget child, Animation<double> animation) {
    return FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        scale: animation.drive(Tween(begin: .97, end: 1.0)),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Keep scroll positions and form state alive when the preference changes.
    final reduced = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      // An outgoing child can still have its original animation duration.
      layoutBuilder: (current, previous) =>
          AnimatedSwitcher.defaultLayoutBuilder(
            current,
            reduced ? const [] : previous,
          ),
      duration: reduced ? Duration.zero : const Duration(milliseconds: 240),
      reverseDuration: reduced
          ? Duration.zero
          : const Duration(milliseconds: 160),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: _transition,
      child: child,
    );
  }
}
