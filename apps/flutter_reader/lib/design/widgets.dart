// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 AQuantum Reader contributors.
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'motion.dart';
import 'theme.dart';
import '../l10n/l10n.dart';

/// A page's one strong element: a large title with quiet accent actions.
/// [leading] sits above the title (for example a back link to the parent).
class AqPageHeading extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget? leading;
  const AqPageHeading(
    this.title, {
    super.key,
    this.subtitle,
    this.actions = const [],
    this.leading,
  });
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AqColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ?leading,
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(title, style: theme.textTheme.headlineLarge),
              ),
            ),
            // Icon actions sit on small round panels; the tap target stays 48.
            IconButtonTheme(
              data: IconButtonThemeData(
                style: IconButton.styleFrom(
                  foregroundColor: theme.colorScheme.primary,
                  backgroundColor: colors.panel,
                  side: BorderSide(color: colors.line, width: .5),
                  fixedSize: const Size.square(40),
                  minimumSize: const Size.square(40),
                  tapTargetSize: MaterialTapTargetSize.padded,
                  iconSize: 22,
                ).copyWith(foregroundBuilder: ReaderMotion.press),
              ),
              child: IconTheme.merge(
                data: IconThemeData(color: theme.colorScheme.primary),
                child: Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
            ),
          ],
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(subtitle!, style: theme.textTheme.bodySmall),
        ],
      ],
    );
  }
}

/// An inset grouped list: optional header and footer around one rounded
/// group whose rows are separated by hairlines.
class AqSection extends StatelessWidget {
  final String? header, footer;
  final List<Widget> children;

  /// Separator start inset; rows with a leading icon align it to the text.
  final double dividerIndent;
  const AqSection({
    super.key,
    this.header,
    this.footer,
    required this.children,
    this.dividerIndent = 52,
  });
  @override
  Widget build(BuildContext context) {
    final colors = AqColors.of(context);
    final small = Theme.of(context).textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (header != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 7),
              child: Semantics(
                header: true,
                child: Text(
                  header!,
                  style: small?.copyWith(fontWeight: FontWeight.w500),
                ),
              ),
            ),
          if (children.isNotEmpty)
            Material(
              color: colors.panel,
              clipBehavior: Clip.antiAlias,
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(14),
                side: MediaQuery.highContrastOf(context)
                    ? BorderSide(color: Theme.of(context).colorScheme.outline)
                    : BorderSide.none,
              ),
              child: AqReflowColumn(
                divider: Divider(indent: dividerIndent, height: .5),
                children: children,
              ),
            ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 7, 16, 0),
              child: Text(footer!, style: small),
            ),
        ],
      ),
    );
  }
}

/// Slides a keyed row or tile from its previous slot to [slot]. Slots count
/// whole items (columns, rows), so nothing has to be measured; among items of
/// unequal size a slide starts slightly off. An [added] one fades in while the
/// others make room.
class AqReflow extends StatelessWidget {
  final Offset slot;
  final bool added;
  final Widget child;
  const AqReflow({
    super.key,
    required this.slot,
    this.added = false,
    required this.child,
  });
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<Offset>(
    tween: Tween(end: slot),
    duration: ReaderMotion.duration(context, ReaderMotion.navigation),
    curve: ReaderMotion.curve,
    builder: (_, at, child) =>
        FractionalTranslation(translation: at - slot, child: child),
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: added ? 0 : 1, end: 1),
      duration: ReaderMotion.duration(context, ReaderMotion.navigation),
      curve: ReaderMotion.arrive,
      builder: (_, opacity, child) => Opacity(opacity: opacity, child: child),
      child: child,
    ),
  );
}

/// A column of similar rows that eases into changes: its height animates, and
/// rows with keys slide to their new places.
class AqReflowColumn extends StatefulWidget {
  final List<Widget> children;
  final Widget? divider;
  const AqReflowColumn({super.key, required this.children, this.divider});
  @override
  State<AqReflowColumn> createState() => _AqReflowColumnState();
}

class _AqReflowColumnState extends State<AqReflowColumn> {
  bool shown = false;
  @override
  void didUpdateWidget(AqReflowColumn old) {
    super.didUpdateWidget(old);
    shown = true;
  }

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: ReaderMotion.navigation,
    curve: ReaderMotion.curve,
    alignment: Alignment.topCenter,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, child) in widget.children.indexed) ...[
          if (i > 0) ?widget.divider,
          AqReflow(
            key: child.key == null ? null : ValueKey(child.key),
            slot: Offset(0, i.toDouble()),
            added: shown,
            child: child,
          ),
        ],
      ],
    ),
  );
}

/// The selection behind [count] equal slots; it slides to slot [index].
class AqSlidingHighlight extends StatelessWidget {
  final int index, count;
  final Axis axis;
  final Widget child;
  const AqSlidingHighlight({
    super.key,
    required this.index,
    required this.count,
    this.axis = Axis.horizontal,
    required this.child,
  });
  @override
  Widget build(BuildContext context) {
    final at = count < 2 ? 0.0 : index / (count - 1) * 2 - 1;
    final horizontal = axis == Axis.horizontal;
    return AnimatedAlign(
      alignment: horizontal ? AlignmentDirectional(at, 0) : Alignment(0, at),
      duration: ReaderMotion.duration(context, ReaderMotion.navigation),
      curve: ReaderMotion.curve,
      child: FractionallySizedBox(
        widthFactor: horizontal ? 1 / count : 1,
        heightFactor: horizontal ? 1 : 1 / count,
        child: child,
      ),
    );
  }
}

/// One full-width row of equal options; the selection slides between them.
class AqSegments<T> extends StatelessWidget {
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  const AqSegments({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
  });
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AqColors.of(context);
    // The button keeps this much touch area above and below its track.
    final touch = theme.materialTapTargetSize == MaterialTapTargetSize.padded
        ? 4.0
        : 0.0;
    Widget fill(Color color, double radius, {Widget? child}) => DecoratedBox(
      decoration: ShapeDecoration(
        color: color,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
      ),
      child: child,
    );
    return Stack(
      children: [
        Positioned.fill(
          top: touch,
          bottom: touch,
          child: fill(
            colors.backgroundEnd,
            10,
            child: AqSlidingHighlight(
              index: options.indexWhere((option) => option.$1 == value),
              count: options.length,
              child: Padding(
                padding: const EdgeInsets.all(2),
                // The selected segment is lifted above the track: white in
                // light, a lighter grey in dark (the dark panel is darker
                // than the track).
                child: fill(
                  theme.brightness == Brightness.dark
                      ? Color.alphaBlend(
                          theme.colorScheme.onSurface.withValues(alpha: .16),
                          colors.backgroundEnd,
                        )
                      : colors.panel,
                  8,
                ),
              ),
            ),
          ),
        ),
        SegmentedButton<T>(
          expandedInsets: EdgeInsets.zero,
          showSelectedIcon: false,
          segments: [
            for (final (id, label) in options)
              ButtonSegment(value: id, label: Text(label)),
          ],
          selected: {value},
          onSelectionChanged: (selection) => onChanged(selection.single),
        ),
      ],
    );
  }
}

/// An [InkWell] whose content gives a little while held.
class AqPressable extends StatefulWidget {
  final VoidCallback? onTap, onLongPress;
  final double scale;
  final Widget child;
  const AqPressable({
    super.key,
    this.onTap,
    this.onLongPress,
    required this.scale,
    required this.child,
  });
  @override
  State<AqPressable> createState() => _AqPressableState();
}

class _AqPressableState extends State<AqPressable> {
  final states = WidgetStatesController();
  @override
  void dispose() {
    states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => InkWell(
    statesController: states,
    onTap: widget.onTap,
    onLongPress: widget.onLongPress,
    borderRadius: BorderRadius.circular(12),
    child: ListenableBuilder(
      listenable: states,
      builder: (context, child) =>
          ReaderMotion.press(context, states.value, child, widget.scale),
      child: widget.child,
    ),
  );
}

/// One row of an [AqSection]: icon, title, optional detail, value and chevron.
class AqRow extends StatelessWidget {
  final IconData? icon;
  final Color? iconColor;
  final String title;
  final String? subtitle, value;
  final Widget? trailing;
  final VoidCallback? onTap, onLongPress;
  final bool? chevron;
  final bool destructive;
  const AqRow({
    super.key,
    required this.title,
    this.icon,
    this.iconColor,
    this.subtitle,
    this.value,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.chevron,
    this.destructive = false,
  });
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AqColors.of(context);
    final accent = destructive
        ? theme.colorScheme.error
        : theme.colorScheme.primary;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 22, color: iconColor ?? accent),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: destructive ? accent : null,
                      ),
                    ),
                    if (subtitle != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          subtitle!,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
              ),
              // The title keeps the rest of the row; a long value (such as
              // a translated label) is cut short instead of overflowing.
              if (value != null)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * .4,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Text(
                      value!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ),
                ),
              ?trailing,
              if (chevron ?? (onTap != null && trailing == null))
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Icon(
                    Icons.chevron_right,
                    size: 20,
                    color: colors.muted.withValues(alpha: .7),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The filled search field shared by the library, home and search pages.
/// Without a [controller] it renders as a button that opens search elsewhere.
class AqSearchField extends StatelessWidget {
  final String? _hint;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged, onSubmitted;
  final VoidCallback? onTap;
  final bool autofocus;
  final int? maxLength;
  const AqSearchField({
    super.key,
    String? hint,
    this.controller,
    this.onChanged,
    this.onSubmitted,
    this.onTap,
    this.autofocus = false,
    this.maxLength,
  }) : _hint = hint;
  String get hint => _hint ?? tr('搜索');
  @override
  Widget build(BuildContext context) {
    final colors = AqColors.of(context);
    if (controller == null) {
      return Semantics(
        button: true,
        label: hint,
        child: Material(
          color: colors.backgroundEnd,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ExcludeSemantics(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.search, size: 20, color: colors.muted),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          hint,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: colors.muted, fontSize: 15),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    // Search fields are fully rounded; other text fields keep the theme shape.
    const pill = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(999)),
      borderSide: BorderSide.none,
    );
    return TextField(
      controller: controller,
      autofocus: autofocus,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      textInputAction: TextInputAction.search,
      inputFormatters: [
        if (maxLength != null) LengthLimitingTextInputFormatter(maxLength),
      ],
      style: const TextStyle(fontSize: 15),
      decoration: InputDecoration(
        border: pill,
        enabledBorder: pill,
        focusedBorder: pill.copyWith(
          borderSide: BorderSide(
            color: Theme.of(context).colorScheme.primary,
            width: 1.5,
          ),
        ),
        hintText: hint,
        isDense: true,
        prefixIcon: const Icon(Icons.search, size: 20),
        prefixIconConstraints: const BoxConstraints(minWidth: 40),
        suffixIcon: ListenableBuilder(
          listenable: controller!,
          builder: (context, _) => AnimatedSwitcher(
            duration: ReaderMotion.duration(context, ReaderMotion.feedback),
            child: controller!.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: tr('清除'),
                    iconSize: 18,
                    icon: Icon(Icons.cancel, color: colors.muted),
                    onPressed: () {
                      controller!.clear();
                      onChanged?.call('');
                    },
                  ),
          ),
        ),
      ),
    );
  }
}

class AqPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const AqPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(padding: padding, child: child),
  );
}

/// Transient controls blur; content cards remain opaque and inexpensive.
class AqCapsule extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const AqCapsule({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
  });
  @override
  Widget build(BuildContext context) {
    final colors = AqColors.of(context);
    final contrast = MediaQuery.highContrastOf(context);
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(28),
      side: BorderSide(
        color: contrast
            ? Theme.of(context).colorScheme.outline
            : colors.line.withValues(alpha: .6),
        width: .5,
      ),
    );
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        shadows: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: Theme.of(context).brightness == Brightness.dark
                  ? .35
                  : .08,
            ),
            blurRadius: 18,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: BackdropFilter(
          enabled: !contrast,
          filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Material(
            color: colors.panel.withValues(alpha: contrast ? 1 : .86),
            shape: shape,
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// The round add button at the bottom right of list pages. ASpan uses the
/// same button with the same icon for creating rules.
class AqAddButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final String tooltip;
  const AqAddButton({
    super.key,
    required this.onPressed,
    required this.tooltip,
  });
  @override
  Widget build(BuildContext context) => FloatingActionButton(
    // Several pages can show one at a time (tabs share a route).
    heroTag: null,
    tooltip: tooltip,
    onPressed: onPressed,
    child: const Icon(Icons.add, size: 28),
  );
}

/// [showDialog], settling from slightly smaller as it fades in, like the
/// context menu. Reduced motion: it only fades.
Future<T?> showAqDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) => showDialog<T>(
  context: context,
  animationStyle: const AnimationStyle(duration: ReaderMotion.navigation),
  builder: (context) => ScaleTransition(
    scale: (ModalRoute.of(context)?.animation ?? kAlwaysCompleteAnimation)
        .drive(
          Tween(
            begin: MediaQuery.disableAnimationsOf(context) ? 1.0 : .94,
            end: 1.0,
          ).chain(CurveTween(curve: ReaderMotion.curve)),
        ),
    child: Builder(builder: builder),
  ),
);

/// One row of an [showAqContextMenu] panel.
class AqMenuAction<T> {
  final T value;
  final String label;
  final IconData icon;
  final Color? iconColor;
  final bool destructive, enabled;
  const AqMenuAction(
    this.value,
    this.label,
    this.icon, {
    this.iconColor,
    this.destructive = false,
    this.enabled = true,
  });
}

/// Long-press / right-click menu: a frosted panel beside the press point with
/// the subject's name as a gray header, then groups of actions with the icon
/// in front. Put a destructive action in its own last group. ASpan draws its
/// context menus with the same layout.
Future<T?> showAqContextMenu<T>(
  BuildContext context,
  Offset position, {
  String? title,
  required List<List<AqMenuAction<T>>> sections,
}) {
  HapticFeedback.selectionClick();
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: tr('关闭菜单'),
    barrierColor: Colors.black.withValues(alpha: .12),
    // Reduced motion: the menu fades in without growing.
    transitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (context, animation, _) {
      final media = MediaQuery.of(context);
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeIn,
      );
      return CustomSingleChildLayout(
        delegate: _ContextMenuLayout(position, media.padding),
        child: FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween(
              begin: media.disableAnimations ? 1.0 : .92,
              end: 1.0,
            ).animate(curved),
            child: _ContextMenuPanel<T>(title: title, sections: sections),
          ),
        ),
      );
    },
  );
}

Offset? _lastPress;
bool _trackingPress = false;

/// Remembers where the last press went down, so a context menu opened by a
/// long press, right click or ⋯ button appears beside it. Call once from the
/// screen that owns the menus.
void trackMenuPresses() {
  if (_trackingPress) return;
  _trackingPress = true;
  GestureBinding.instance.pointerRouter.addGlobalRoute((event) {
    if (event is PointerDownEvent) _lastPress = event.position;
  });
}

/// Where a context menu opens: the last press, or the middle of the screen
/// when it was opened without one (keyboard, accessibility action).
Offset menuPosition(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  final press = _lastPress;
  return press != null && (Offset.zero & size).contains(press)
      ? press
      : size.center(Offset.zero);
}

class _ContextMenuLayout extends SingleChildLayoutDelegate {
  final Offset position;
  final EdgeInsets padding;
  const _ContextMenuLayout(this.position, this.padding);
  static const margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(
        Size(
          math.min(280, constraints.maxWidth - margin * 2),
          constraints.maxHeight - padding.vertical - margin * 2,
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size child) {
    double place(double at, double extent, double min, double max) {
      // Open toward the free side of the press point, then keep it on screen.
      final start = at + extent > max ? at - extent : at;
      return start.clamp(min, math.max(min, max - extent));
    }

    return Offset(
      place(
        position.dx,
        child.width,
        padding.left + margin,
        size.width - padding.right - margin,
      ),
      place(
        position.dy,
        child.height,
        padding.top + margin,
        size.height - padding.bottom - margin,
      ),
    );
  }

  @override
  bool shouldRelayout(_ContextMenuLayout old) =>
      old.position != position || old.padding != padding;
}

class _ContextMenuPanel<T> extends StatelessWidget {
  final String? title;
  final List<List<AqMenuAction<T>>> sections;
  const _ContextMenuPanel({required this.title, required this.sections});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AqColors.of(context);
    final contrast = MediaQuery.highContrastOf(context);
    final dark = theme.brightness == Brightness.dark;
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(14),
      side: BorderSide(
        color: contrast ? colors.line : colors.line.withValues(alpha: .6),
        width: contrast ? 1 : .5,
      ),
    );
    final groups = [
      for (final s in sections)
        if (s.isNotEmpty) s,
    ];
    final rows = <Widget>[
      if (title != null) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 11, 16, 10),
          child: Text(
            title!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Divider(height: .5, thickness: .5, color: colors.line),
      ],
      for (final (g, group) in groups.indexed) ...[
        if (g > 0)
          ColoredBox(
            color: colors.line.withValues(alpha: .45),
            child: const SizedBox(height: 6),
          ),
        for (final (i, action) in group.indexed) ...[
          if (i > 0)
            Divider(
              height: .5,
              thickness: .5,
              indent: 48,
              color: colors.line.withValues(alpha: .7),
            ),
          _ContextMenuRow<T>(action),
        ],
      ],
    ];
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        shadows: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? .35 : .1),
            blurRadius: 24,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: BackdropFilter(
          enabled: !contrast,
          filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Material(
            color: colors.panel.withValues(alpha: contrast ? 1 : .86),
            shape: shape,
            child: IntrinsicWidth(
              stepWidth: 56,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: rows,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ContextMenuRow<T> extends StatelessWidget {
  final AqMenuAction<T> action;
  const _ContextMenuRow(this.action);
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = AqColors.of(context).muted;
    final color = !action.enabled
        ? muted.withValues(alpha: .6)
        : action.destructive
        ? theme.colorScheme.error
        : theme.colorScheme.onSurface;
    return InkWell(
      onTap: action.enabled
          ? () => Navigator.pop<T>(context, action.value)
          : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 46, minWidth: 200),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Icon(
                action.icon,
                size: 20,
                color: action.enabled && !action.destructive
                    ? action.iconColor ?? color
                    : color,
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  action.label,
                  style: theme.textTheme.bodyLarge?.copyWith(color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Article-owned colors are independent of application chrome and palette.
Color readerOverviewBackground(Color paper) => Color.lerp(
  paper,
  paper.computeLuminance() > .45 ? Colors.black : Colors.white,
  .055,
)!;

/// Top-to-bottom canvas around and between pages: one shade off the paper,
/// darker by day and lighter by night, so every page edge stays visible.
Color readerGapColor(Color paper) => Color.lerp(
  paper,
  paper.computeLuminance() > .45 ? Colors.black : Colors.white,
  .15,
)!;
Color readerPaperEdge(Color paper) => Color.lerp(
  paper,
  paper.computeLuminance() > .45
      ? const Color(0xff92979d)
      : const Color(0xffa6adb5),
  .32,
)!;
