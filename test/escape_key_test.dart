import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/escape_key.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/context_menu.dart';
import 'package:material_ui/material_ui.dart';

const _tip = 'Pin this note';

Widget _pin() => IconButton(
  key: const ValueKey('pin'),
  tooltip: _tip,
  icon: const SizedBox.square(dimension: 16),
  onPressed: () {},
);

/// Rests the pointer on [target] until its tooltip shows.
Future<TestGesture> _restOn(WidgetTester tester, Finder target) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  addTearDown(mouse.removePointer);
  await mouse.moveTo(tester.getCenter(target));
  await tester.pump(const Duration(seconds: 2));
  await tester.pumpAndSettle();
  expect(find.text(_tip), findsOneWidget);
  return mouse;
}

void main() {
  setUp(EscapeKey.install);

  testWidgets('with a tooltip showing, one Escape closes a dialog', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => Dialog(
                key: const ValueKey('dialog'),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [_pin()],
                ),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await _restOn(tester, find.byKey(const ValueKey('pin')));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dialog')), findsNothing);
    expect(find.text(_tip), findsNothing);
  });

  testWidgets('with a tooltip showing, one Escape closes a menu', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    String? chosen = 'open';
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              chosen = await showKapyContextMenu<String>(
                context: context,
                globalPosition: const Offset(100, 100),
                items: [
                  PopupMenuItem(
                    value: 'pin',
                    child: Tooltip(
                      key: const ValueKey('pin'),
                      message: _tip,
                      child: const Text('Pin'),
                    ),
                  ),
                ],
              );
            },
            child: const Text('More'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('Pin'), findsOneWidget);
    await _restOn(tester, find.byKey(const ValueKey('pin')));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Pin'), findsNothing);
    expect(chosen, isNull);
    expect(find.text(_tip), findsNothing);
  });

  testWidgets('with only a tooltip showing, Escape sends it off and leaves the '
      'page and what is typed', (tester) async {
    final typed = TextEditingController();
    var leftPage = false;
    await tester.pumpWidget(
      MaterialApp(
        home: PopScope(
          canPop: false,
          onPopInvokedWithResult: (_, _) => leftPage = true,
          child: Scaffold(
            body: Column(
              children: [
                TextField(key: const ValueKey('field'), controller: typed),
                const SizedBox(height: 100),
                _pin(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('field')));
    await tester.enterText(find.byKey(const ValueKey('field')), 'Trip budget');
    await tester.pump();
    await _restOn(tester, find.byKey(const ValueKey('pin')));

    final handled = await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(_tip), findsNothing);
    expect(handled, isTrue, reason: 'the press goes no further than the app');
    expect(typed.text, 'Trip budget');
    expect(leftPage, isFalse);
    expect(find.byKey(const ValueKey('field')), findsOneWidget);
  });

  testWidgets('what takes Escape first takes it alone, tooltip or not', (
    tester,
  ) async {
    var taken = 0;
    var reachedTree = 0;
    KeyEventResult take(KeyEvent event) {
      if (event is KeyDownEvent) taken++;
      return KeyEventResult.handled;
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              reachedTree++;
            }
            return KeyEventResult.ignored;
          },
          child: Center(child: _pin()),
        ),
      ),
    );
    await tester.pump();
    EscapeKey.takeFirst(take);
    addTearDown(() => EscapeKey.release(take));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _restOn(tester, find.byKey(const ValueKey('pin')));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(taken, 2);
    expect(reachedTree, 0);

    EscapeKey.release(take);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(reachedTree, 1);
  });
}
