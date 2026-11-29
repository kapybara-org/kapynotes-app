import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/recaps/recap_cards.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final brightness in Brightness.values) {
    test('the calendar runs from an empty day to the busiest away from the '
        'page, never back (${brightness.name})', () {
      final t = RecapTones.of(brightness);
      final page = t.page.computeLuminance();
      final away = brightness == Brightness.dark ? 1 : -1;
      final steps = [
        for (final colour in [...t.levels, t.accentFill])
          (colour.computeLuminance() - page) * away,
      ];
      expect(steps.first, greaterThan(0), reason: 'an empty day still shows');
      for (var i = 1; i < steps.length; i++) {
        expect(steps[i], greaterThan(steps[i - 1]), reason: 'step $i');
      }
    });
  }
}
