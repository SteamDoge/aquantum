// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 AQuantum Reader contributors.
import 'package:aquantum_reader/design/widgets.dart';
import 'package:aquantum_reader/main.dart';
import 'package:aquantum_reader/screens/profile_details.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'library_test.dart' show TestApi;

Map<String, dynamic> _book(String id, String title, String format) => {
  'id': id,
  'project': 'inbox',
  'title': title,
  'format': format,
  'revision': 1,
  'pages': [
    {
      'id': 'page',
      'resource': {'bytes': 20},
    },
  ],
};

void main() {
  const step = Duration(milliseconds: 60);
  Finder nav(String id) => find.byKey(ValueKey('nav-core.$id'));
  Finder page(String id) =>
      find.byKey(ValueKey('core.$id'), skipOffstage: false);

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> open(WidgetTester tester, Size size, [TestApi? api]) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ReaderApp(api: api ?? TestApi()));
    await tester.pumpAndSettle();
  }

  bool offstage(WidgetTester tester, String id) =>
      tester.widget<Offstage>(page(id)).offstage;

  testWidgets('the rail highlight slides and the page left fades out', (
    tester,
  ) async {
    await open(tester, const Size(1220, 844));
    final highlight = find.descendant(
      of: find.byType(AqSlidingHighlight),
      matching: find.byType(DecoratedBox),
    );
    final from = tester.getRect(highlight);
    await tester.tap(nav('projects'));
    await tester.pump();
    await tester.pump(step);
    final between = tester.getRect(highlight).top;
    expect(offstage(tester, 'home'), isFalse);
    await tester.pumpAndSettle();
    final to = tester.getRect(highlight);
    expect(from.top, lessThan(between));
    expect(between, lessThan(to.top));
    expect(to.center.dy, closeTo(tester.getCenter(nav('projects')).dy, 1));
    expect(to.size, tester.getSize(nav('projects')));
    expect(offstage(tester, 'home'), isTrue);
  });

  testWidgets('reduced motion switches pages at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open(tester, const Size(1220, 844));
    await tester.tap(nav('projects'));
    await tester.pump();
    await tester.pump();
    expect(offstage(tester, 'home'), isTrue);
    expect(offstage(tester, 'projects'), isFalse);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('sorting slides the covers to their new slots', (tester) async {
    final api = TestApi()
      ..books.addAll([_book('a', 'A', 'Txt'), _book('b', 'B', 'Markdown')]);
    await open(tester, const Size(390, 844), api);
    await tester.tap(nav('projects'));
    await tester.pumpAndSettle();
    Finder cover(String id) => find
        .descendant(
          of: find.byKey(ValueKey(id)),
          matching: find.byType(AqPressable),
        )
        .first;
    final a = cover('a');
    final from = tester.getRect(a), other = tester.getRect(cover('b'));
    final state = tester.state(a);
    await tester.tap(find.byTooltip('显示选项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('按文件类型'), warnIfMissed: false);
    await tester.pump();
    expect(tester.getRect(a).left, closeTo(from.left, .5));
    var moved = false;
    for (var i = 0; i < 40 && !moved; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final left = tester.getRect(a).left;
      moved = left > from.left + 1 && left < other.left - 1;
    }
    expect(moved, isTrue);
    await tester.pumpAndSettle();
    expect(tester.getRect(a), other);
    expect(tester.state(a), same(state));
  });

  testWidgets('a row added later fades in while the others make room', (
    tester,
  ) async {
    Future<void> show(List<String> ids) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: AqReflowColumn(
          children: [
            for (final id in ids) SizedBox(key: ValueKey(id), height: 40),
          ],
        ),
      ),
    );
    Finder row(String id) => find.byKey(ValueKey(id));
    double opacity(String id) => tester
        .widget<Opacity>(
          find.ancestor(of: row(id), matching: find.byType(Opacity)),
        )
        .opacity;

    await show(['a', 'c']);
    expect(opacity('a'), 1);
    await show(['a', 'b', 'c']);
    expect(opacity('b'), 0);
    expect(opacity('c'), 1);
    expect(tester.getTopLeft(row('c')).dy, 40);
    await tester.pumpAndSettle();
    expect(opacity('b'), 1);
    expect(tester.getTopLeft(row('c')).dy, 80);
  });

  testWidgets('segments slide, dialogs settle from slightly smaller', (
    tester,
  ) async {
    var mode = ThemeMode.system;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => Column(
              children: [
                ThemeModeControl(
                  mode: mode,
                  onChanged: (value) => update(() => mode = value),
                ),
                TextButton(
                  onPressed: () => showAqDialog<void>(
                    context: context,
                    builder: (_) => const AlertDialog(title: Text('标题')),
                  ),
                  child: const Text('打开'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final thumb = find.descendant(
      of: find.byType(AqSlidingHighlight),
      matching: find.byType(DecoratedBox),
    );
    final from = tester.getCenter(thumb).dx;
    await tester.tap(find.text('深色'));
    await tester.pump();
    await tester.pump(step);
    final between = tester.getCenter(thumb).dx;
    await tester.pumpAndSettle();
    expect(mode, ThemeMode.dark);
    expect(from, lessThan(between));
    expect(between, lessThan(tester.getCenter(thumb).dx));
    expect(
      tester.getCenter(thumb).dx,
      closeTo(tester.getCenter(find.text('深色')).dx, 1),
    );

    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump(step);
    final small = tester.getRect(find.text('标题')).width;
    await tester.pumpAndSettle();
    expect(small, lessThan(tester.getRect(find.text('标题')).width));
  });
}
