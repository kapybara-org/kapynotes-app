import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A phone's ask bar (KAP-1000) on the tab on screen.
final Finder askBar = find.byKey(const ValueKey('kapy-ask-bar'));

/// The field in the ask bar's box.
final Finder askField = find.byKey(const ValueKey('kapy-ask-field'));

/// Opens the ask bar's box over the tab on screen.
Future<void> openAskBox(WidgetTester tester) async {
  await tester.tap(askBar);
  await tester.pumpAndSettle();
}

/// The tab's own filters through the ask bar: View on Notes, which shows
/// its filter row, and Filter on Tasks, which opens its menu.
Future<void> openPageFilters(WidgetTester tester) async {
  await openAskBox(tester);
  await tester.tap(find.byKey(const ValueKey('kapy-ask-view')));
  await tester.pumpAndSettle();
}

/// Searches from the ask bar: opens its box and types [words] there.
Future<void> searchFromAskBar(WidgetTester tester, String words) async {
  await openAskBox(tester);
  await tester.enterText(askField, words);
  await tester.pumpAndSettle();
}
