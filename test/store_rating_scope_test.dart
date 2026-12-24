import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/ui/back_entry.dart';
import 'package:kapy_notes/ui/billing/note_limit_dialog.dart';
import 'package:kapy_notes/ui/store_rating_scope.dart';
import 'package:material_ui/material_ui.dart';

import 'support/store_rating.dart';

/// A page with a text field, on [root], under [rating]'s scope.
Future<BuildContext> _pump(
  WidgetTester tester,
  GlobalKey<NavigatorState> root, {
  ToldRating? rating,
  Widget? body,
}) async {
  late BuildContext page;
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: root,
      theme: KapyTheme.dark(),
      builder: (context, child) =>
          StoreRatingScope(rating: rating, child: child!),
      home: Scaffold(
        body: Builder(
          builder: (context) {
            page = context;
            return body ??
                const Column(
                  children: [
                    TextField(key: ValueKey('field')),
                    Text('Page'),
                  ],
                );
          },
        ),
      ),
    ),
  );
  return page;
}

void main() {
  group('the screen is calm', () {
    testWidgets('with nothing open and nobody typing', (tester) async {
      final root = GlobalKey<NavigatorState>();
      await _pump(tester, root);
      expect(screenIsCalm(root.currentState), isTrue);
    });

    testWidgets('not while somebody types', (tester) async {
      final root = GlobalKey<NavigatorState>();
      await _pump(tester, root);
      await tester.tap(find.byKey(const ValueKey('field')));
      await tester.pump();
      expect(screenIsCalm(root.currentState), isFalse);

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(screenIsCalm(root.currentState), isTrue);
    });

    testWidgets('not while the keyboard is up', (tester) async {
      final root = GlobalKey<NavigatorState>();
      await _pump(tester, root);
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      addTearDown(tester.view.reset);
      expect(screenIsCalm(root.currentState), isFalse);
    });

    testWidgets('not over a dialog, a sheet or Settings', (tester) async {
      final root = GlobalKey<NavigatorState>();
      final page = await _pump(tester, root);
      showDialog<void>(
        context: page,
        builder: (_) => const AlertDialog(content: Text('Dialog')),
      );
      await tester.pumpAndSettle();
      expect(screenIsCalm(root.currentState), isFalse);

      root.currentState!.pop();
      await tester.pumpAndSettle();
      expect(screenIsCalm(root.currentState), isTrue);
    });

    testWidgets('not over a page pushed on the app, with nothing focused', (
      tester,
    ) async {
      final root = GlobalKey<NavigatorState>();
      await _pump(tester, root);
      unawaited(
        root.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Settings')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(screenIsCalm(root.currentState), isFalse);

      root.currentState!.pop();
      await tester.pumpAndSettle();
      expect(screenIsCalm(root.currentState), isTrue);
    });

    testWidgets('not over a sheet on a page with a navigator of its own', (
      tester,
    ) async {
      final root = GlobalKey<NavigatorState>();
      final pages = GlobalKey<NavigatorState>();
      late BuildContext inner;
      await _pump(
        tester,
        root,
        body: Navigator(
          key: pages,
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (context) {
              inner = context;
              return const Text('Inner page');
            },
          ),
        ),
      );
      showModalBottomSheet<void>(
        context: inner,
        builder: (_) => const SizedBox(height: 200, child: Text('Sheet')),
      );
      await tester.pumpAndSettle();
      expect(root.currentState!.canPop(), isFalse);
      expect(screenIsCalm(root.currentState), isFalse);

      pages.currentState!.pop();
      await tester.pumpAndSettle();
      expect(screenIsCalm(root.currentState), isTrue);
    });

    testWidgets('not while a menu or popover is open on the page', (
      tester,
    ) async {
      final root = GlobalKey<NavigatorState>();
      final page = await _pump(tester, root);
      final entry = BackEntry(() {})..open(page);
      expect(screenIsCalm(root.currentState), isFalse);
      entry.close();
      expect(screenIsCalm(root.currentState), isTrue);
    });

    testWidgets('not before the app is built', (tester) async {
      expect(screenIsCalm(null), isFalse);
    });
  });

  group('the request holds back', () {
    testWidgets('after an error toast, and not after any other', (
      tester,
    ) async {
      final rating = ToldRating();
      final root = GlobalKey<NavigatorState>();
      final page = await _pump(tester, root, rating: rating);
      Toast.show(page, 'Copied');
      await tester.pump();
      expect(rating.told, isEmpty);

      Toast.show(page, 'Could not open the App Store', isError: true);
      await tester.pump();
      expect(rating.told, ['hold']);
      Toast.debugTimeUp();
      await tester.pump();
    });

    testWidgets('after a message about paying shows, once', (tester) async {
      final rating = ToldRating();
      final root = GlobalKey<NavigatorState>();
      await _pump(
        tester,
        root,
        rating: rating,
        body: const HoldsRatingBack(child: Text('Upgrade')),
      );
      expect(rating.told, ['hold']);
      await tester.pump();
      expect(rating.told, ['hold']);
    });

    testWidgets("after Free's note limit", (tester) async {
      final rating = ToldRating();
      final root = GlobalKey<NavigatorState>();
      final page = await _pump(tester, root, rating: rating);
      showNoteLimitDialog(page, limit: 50, creating: true, canBuy: true);
      await tester.pumpAndSettle();
      expect(rating.told, contains('hold'));
    });

    testWidgets('outside the app, nothing is told and nothing breaks', (
      tester,
    ) async {
      final root = GlobalKey<NavigatorState>();
      final page = await _pump(
        tester,
        root,
        body: const HoldsRatingBack(child: Text('Upgrade')),
      );
      expect(StoreRatingScope.maybeOf(page), isNull);
      expect(find.text('Upgrade'), findsOneWidget);
    });
  });
}
