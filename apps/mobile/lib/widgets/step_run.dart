import 'package:flutter/material.dart';

/// Plays a status flow each time its screen opens: the position travels from the first step to the one reached now.
/// [builder] gets how many steps have been travelled, from 0 up to [reached]: step i is ticked once the value passes [stepLit],
/// and the line under it fills with [linkFill].
class StepRun extends StatelessWidget {
  static const perStep = Duration(milliseconds: 320);
  final int reached; final Widget Function(double at) builder;
  const StepRun({super.key, required this.reached, required this.builder});

  static bool stepLit(int i, double at) => at >= i + .3;
  static double linkFill(int i, double at) => ((at - i - .3) / .7).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        // begins at 0 on every open; when the status changes on screen it moves on from where it is
        tween: Tween(begin: 0, end: reached.toDouble()),
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : perStep * reached,
        builder: (context, at, _) => builder(at),
      );
}
