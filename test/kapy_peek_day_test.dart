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
    final day = KapyPeekDay(store, today: () => today);
    expect(day.due, isTrue, reason: 'never peeked');

    day.peeked();
    expect(day.due, isFalse);
    expect(
      KapyPeekDay(store, today: () => today).due,
      isFalse,
      reason: 'a relaunch the same day',
    );

    today++;
    expect(day.due, isTrue, reason: 'the next day');
    day.peeked();
    expect(store.data[KapyPeekDay.storeKey], today);
  });
}
