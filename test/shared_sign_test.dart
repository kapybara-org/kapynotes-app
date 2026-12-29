import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/shared_sign.dart';

void main() {
  test('the sign names what is out: a page, people, or both', () {
    String label(bool page, int people) =>
        SharedSign(page: page, withPeople: people > 0, people: people).label;
    expect(label(true, 0), 'Shared · a page');
    expect(label(false, 1), 'Shared · 1 person');
    expect(label(false, 2), 'Shared · 2 people');
    expect(label(true, 2), 'Shared · a page and 2 people');
    expect(
      const SharedSign(page: false, withPeople: true).label,
      'Shared',
      reason: 'shared, before anybody else is known',
    );
  });

  test("a page's sign is Share's; people alone keep theirs", () {
    expect(
      const SharedSign(page: true, withPeople: true, people: 2).icon,
      KapyIcons.shareRounded,
    );
    expect(
      const SharedSign(page: false, withPeople: true, people: 2).icon,
      KapyIcons.groupOutlined,
    );
  });

  test('As it was says the day when it is not today', () {
    final now = DateTime(2027, 3, 1, 9, 30);
    String at(DateTime put) => pageAsItWas(put, now: now);
    final clock = clockTime(DateTime(2027, 3, 1, 12, 10));
    expect(at(DateTime(2027, 3, 1, 0, 5)), startsWith('As it was at '));
    expect(at(DateTime(2027, 2, 28, 12, 10)), 'As it was yesterday, $clock');
    expect(at(DateTime(2027, 1, 8, 12, 10)), 'As it was on Fri 8 Jan, $clock');
    expect(
      at(DateTime(2026, 12, 18, 12, 10)),
      'As it was on Fri 18 Dec 2026, $clock',
    );
  });
}
