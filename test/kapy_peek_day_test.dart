import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/kapy_peek_day.dart';
import 'package:kapy_notes/data/local_store.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'kapy-peek-day-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  test('Kapy is due once a day on this device, and a relaunch remembers the '
      'day it peeked', () {
    final store = _MemoryStore();
    var today = 20000;
    final day = KapyPeekDay.cursor(store, today: () => today);
    expect(day.due, isTrue, reason: 'never peeked');

    day.peeked();
    expect(day.due, isFalse);
    expect(
      KapyPeekDay.cursor(store, today: () => today).due,
      isFalse,
      reason: 'a relaunch the same day',
    );

    today++;
    expect(day.due, isTrue, reason: 'the next day');
    day.peeked();
    expect(store.data[KapyPeekDay.cursorKey], today);
  });

  test("the page's corner has a day of its own, and one pane has its peek at "
      'a time until it is out', () {
    final store = _MemoryStore();
    final cursor = KapyPeekDay.cursor(store, today: () => 20000);
    final page = KapyPeekDay.page(store, today: () => 20000);
    cursor.peeked();
    expect(page.due, isTrue, reason: 'each comes once');

    expect(page.claim(), isTrue);
    expect(page.claim(), isFalse, reason: 'another pane has it on its way');
    page.release();
    expect(page.due, isTrue, reason: 'sent away before it was out');
    expect(page.claim(), isTrue);
    page.peeked();
    expect(page.due, isFalse);
    expect(page.claim(), isFalse);
    expect(store.data[KapyPeekDay.pageKey], 20000);
  });
}
