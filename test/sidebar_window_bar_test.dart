import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  for (final (platform, keycap, chord) in [
    (TargetPlatform.windows, 'Ctrl+N', 'Ctrl+N'),
    (TargetPlatform.linux, 'Ctrl+N', 'Ctrl+N'),
  ]) {
    testWidgets('${platform.name}: the bar is the title, then View, a '
        '+ and the toggle as icons, with New note, its chord and the count '
        'in tooltips, from 200 to 440 px and at 2x text', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      AppPlatform.debugTargetPlatformOverride = platform;
      for (final scale in [1.0, 2.0]) {
        for (var width = 200.0; width <= 440; width += 40) {
          await tester.pumpWidget(
            MaterialApp(
              theme: KapyTheme.dark(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Material(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    child: SidebarWindowBar(
                      title: 'My notes',
                      count: 37,
                      onCreate: () {},
                      onHide: () {},
                      view: const _View(),
                      newNoteShortcut: ShortcutBinding(
                        logicalKey: LogicalKeyboardKey.keyN,
                        physicalKey: PhysicalKeyboardKey.keyN,
                        meta: platform == TargetPlatform.macOS,
                        control: platform != TargetPlatform.macOS,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull, reason: 'at $width px');
          expect(find.text('37'), findsNothing);
          expect(find.text('New note'), findsNothing);
          expect(find.text(keycap), findsNothing);
          expect(find.byTooltip('37 notes'), findsOneWidget);
          expect(find.byTooltip('New note  $chord'), findsOneWidget);
          final newNote = find.byKey(const ValueKey('sidebar-new-note'));
          final view = find.byKey(const ValueKey('view'));
          final hide = find.byKey(const ValueKey('sidebar-hide'));
          expect(tester.getSize(newNote), const Size(30, 30));
          expect(tester.getRect(view).right, tester.getRect(newNote).left);
          expect(find.byKey(const ValueKey('sidebar-ask-kapy')), findsNothing);
          expect(tester.getRect(newNote).right, tester.getRect(hide).left);
          expect(
            width -
                tester
                    .getRect(
                      find.descendant(
                        of: hide,
                        matching: find.byType(KapyIcon),
                      ),
                    )
                    .right,
            12,
            reason:
                "the last icon's box 12 in from the bar's edge, which puts "
                "its glyph's ink 13 in, where the board draws it",
          );
        }
      }
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('macOS: the bar is the title, then View, from 200 to 440 px '
      "and at 2x text: New and hiding the list are in the window's row, in "
      'the same place whether the list shows or not', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    for (final scale in [1.0, 2.0]) {
      for (var width = 200.0; width <= 440; width += 40) {
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Material(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: SidebarWindowBar(
                    title: 'My notes',
                    count: 37,
                    onCreate: () {},
                    onHide: () {},
                    view: const _View(),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull, reason: 'at $width px');
        expect(find.byTooltip('37 notes'), findsOneWidget);
        expect(find.byKey(const ValueKey('sidebar-new-note')), findsNothing);
        expect(find.byKey(const ValueKey('sidebar-hide')), findsNothing);
        expect(
          tester.getRect(find.byKey(const ValueKey('view'))).right,
          width - 5,
        );
      }
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('pressing + makes a note, and Tasks says its count in the '
      "title's tooltip", (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    var made = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Material(
          child: SizedBox(
            width: 336,
            child: SidebarWindowBar(
              title: 'Tasks',
              count: 10,
              countLabel: 'open',
              noun: 'task',
              onCreate: () => made++,
              onHide: () {},
            ),
          ),
        ),
      ),
    );
    expect(find.byTooltip('10 tasks open'), findsOneWidget);
    expect(find.text('10 open'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('sidebar-new-note')));
    expect(made, 1);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("an iPad's bar keeps 8 between its buttons", (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 376,
              child: SidebarWindowBar(
                title: 'My notes',
                count: 2,
                onCreate: () {},
                onHide: () {},
                view: const _View(),
              ),
            ),
          ),
        ),
      ),
    );
    final newNote = find.byKey(const ValueKey('sidebar-new-note'));
    expect(
      tester.getRect(newNote).left -
          tester.getRect(find.byKey(const ValueKey('view'))).right,
      8,
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('sidebar-hide'))).left -
          tester.getRect(newNote).right,
      8,
    );
    expect(find.text('New note'), findsNothing);
    expect(find.byTooltip('2 notes'), findsOneWidget);
  });

  testWidgets(
    "the bar names the list in handwriting, in the heading's colour",
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 320,
                child: SidebarWindowBar(
                  title: 'My notes',
                  count: 12,
                  onCreate: () {},
                  onHide: () {},
                ),
              ),
            ),
          ),
        ),
      );
      final title = tester.widget<Text>(
        find.byKey(const ValueKey('sidebar-space-title')),
      );
      expect(title.style?.fontFamily, AppFonts.hand);
      expect(title.style?.fontSize, 22);
      expect(title.style?.color, KapyTheme.lightPalette.textHeading);
    },
  );

  testWidgets('a search carried into Archive shows under the title with '
      'Clear search, which drops it', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    var cleared = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 200,
              child: SidebarQueryRow(
                query: 'lisbon flights and the hotel in alfama',
                onClear: () => cleared++,
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('lisbon flights and the hotel in alfama'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Search, lisbon flights and the hotel in alfama'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Clear search'));
    expect(cleared, 1);
  });
}

/// A stand-in for the list's View menu, as wide as the bar's buttons.
class _View extends StatelessWidget {
  const _View();

  @override
  Widget build(BuildContext context) =>
      const SizedBox(key: ValueKey('view'), width: 30, height: 30);
}
