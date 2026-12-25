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
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 240),
      reverseDuration: const Duration(milliseconds: 160),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: _transition,
      child: child,
    );
  }
}
