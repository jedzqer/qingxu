// ignore: deprecated_member_use
import 'package:flutter/material.dart';

class ThinkingIcon extends StatelessWidget {
  const ThinkingIcon({super.key, required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context) => enabled
      ? const RotatedBox(
          quarterTurns: 2,
          child: Icon(Icons.wb_incandescent_rounded),
        )
      : const Icon(Icons.lightbulb_outline_rounded);
}
