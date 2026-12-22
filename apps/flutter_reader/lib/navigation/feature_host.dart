// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 AQuantum Reader contributors.
import 'package:flutter/material.dart';
import '../design/motion.dart';
import '../features/feature_registry.dart';

/// Lazy retained pages, keyed by feature identity rather than shortcut order.
/// Unregistering a source removes its page state from this host immediately.
class FeatureHost extends StatefulWidget {
  final FeatureRegistry registry;
  final String selected;
  const FeatureHost({
    super.key,
    required this.registry,
    required this.selected,
  });
  @override
  State<FeatureHost> createState() => _FeatureHostState();
}

class _FeatureHostState extends State<FeatureHost>
    with SingleTickerProviderStateMixin {
  final Set<String> visited = {};

  /// The page still fading out; it takes no input and then goes offstage.
  String? leaving;
  late final AnimationController transition =
      AnimationController(
        vsync: this,
        value: 1,
        duration: ReaderMotion.navigation,
      )..addStatusListener((status) {
        if (status.isCompleted) setState(() => leaving = null);
      });
  late final Animation<double> arrive = transition.drive(
    CurveTween(curve: ReaderMotion.arrive),
  );
  late final Animation<double> leave = ReverseAnimation(
    transition,
  ).drive(CurveTween(curve: ReaderMotion.depart));
  late final Animation<Offset> rise = arrive.drive(
    Tween(begin: const Offset(0, .012), end: Offset.zero),
  );
  @override
  void didUpdateWidget(FeatureHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected &&
        !MediaQuery.disableAnimationsOf(context)) {
      leaving = oldWidget.selected;
      transition.forward(from: 0);
    }
  }

  @override
  void dispose() {
    transition.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    visited.add(widget.selected);
    visited.removeWhere((id) => widget.registry[id] == null);
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final feature in widget.registry.all.where(
          (feature) => visited.contains(feature.id),
        ))
          _page(feature, widget.selected == feature.id),
      ],
    );
  }

  Widget _page(AppFeature feature, bool selected) {
    final shown = selected || leaving == feature.id;
    return Offstage(
      key: ValueKey(feature.id),
      offstage: !shown,
      child: IgnorePointer(
        ignoring: !selected,
        child: ExcludeSemantics(
          excluding: !selected,
          child: TickerMode(
            enabled: shown,
            child: FocusScope(
              canRequestFocus: selected,
              child: FadeTransition(
                opacity: selected ? arrive : leave,
                child: SlideTransition(
                  position: selected
                      ? rise
                      : const AlwaysStoppedAnimation(Offset.zero),
                  child: RepaintBoundary(
                    child: Builder(builder: feature.builder),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
