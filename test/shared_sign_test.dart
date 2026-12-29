import 'package:flutter_test/flutter_test.dart';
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
}
