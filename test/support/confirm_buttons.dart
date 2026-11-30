import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The fill [button] is drawn with, read from the Material under it.
Color? fillOf(Finder button) {
  final material = find.descendant(of: button, matching: find.byType(Material));
  return (material.evaluate().first.widget as Material).color;
}

/// Expects [button], the answer of a confirmation, to be the filled button in
/// the danger colour, so that it cannot be mistaken for the Cancel beside it.
void expectDestructive(WidgetTester tester, Finder button) {
  expect(
    tester.widget(button),
    isA<FilledButton>(),
    reason: 'the answer is the dialog\'s filled button',
  );
  final context = tester.element(button);
  expect(fillOf(button), Theme.of(context).colorScheme.error);
}
