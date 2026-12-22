// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 AQuantum Reader contributors.
import 'package:flutter/material.dart';

abstract final class ReaderMotion {
  static const feedback = Duration(milliseconds: 140);
  static const navigation = Duration(milliseconds: 220);
  static const page = Duration(milliseconds: 280);
  static const Curve curve = Curves.easeOutCubic;

  /// Swapping whole contents: the old one is nearly gone before the new one
  /// shows, so their texts hardly overlap. [depart] runs in reverse.
  static const Curve arrive = Interval(.2, 1, curve: curve);
  static const Curve depart = Interval(.7, 1);

  static Duration duration(BuildContext context, Duration normal) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : normal;

  /// Button content gives a little while held. The theme sets this once for
  /// every button style.
  static Widget press(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child, [
    double scale = .94,
  ]) => AnimatedScale(
    scale: states.contains(WidgetState.pressed) ? scale : 1,
    duration: duration(context, feedback),
    curve: curve,
    child: child,
  );
}

/// Every pushed page: the framework's fade and slide, which on Android also
/// follows the back gesture, at this app's pace.
class ReaderPageTransitions extends PredictiveBackPageTransitionsBuilder {
  const ReaderPageTransitions({super.fallbackColor});
  @override
  Duration get transitionDuration => ReaderMotion.page;
  @override
  Duration get reverseTransitionDuration => ReaderMotion.navigation;
}
