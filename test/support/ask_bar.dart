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

Future<void> openPageFilters(WidgetTester tester) async {
  final title = find.byKey(const ValueKey('phone-filter-title'));
  await tester.tap(
    title.evaluate().isEmpty
        ? find.byKey(const ValueKey('phone-filters'))
        : title,
  );
  await tester.pumpAndSettle();
}

Future<void> openTaskFilters(WidgetTester tester) async {
  await openAskBox(tester);
  await tester.tap(find.byKey(const ValueKey('kapy-ask-task-filter')));
  await tester.pumpAndSettle();
}

/// Searches from the ask bar: opens its box and types [words] there.
Future<void> searchFromAskBar(WidgetTester tester, String words) async {
  await openAskBox(tester);
  await tester.enterText(askField, words);
  await tester.pumpAndSettle();
}
