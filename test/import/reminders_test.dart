import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/import/apple_channel.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/sources/reminders.dart';
import 'package:kapy_notes/import/task_lists.dart';

const _channel = MethodChannel(AppleImportChannel.channelName);
final _now = DateTime(2026, 12, 3, 9);

void _serve(Object? Function(MethodCall call) answer) =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async => answer(call));

Object? _fixture(MethodCall call) => call.method == 'reminders'
    ? jsonDecode(
        File('test/fixtures/import/reminders/eventkit.json').readAsStringSync(),
      )
    : null;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null),
  );

  test(
    'each list is a note of its reminders, in a folder of its own',
    () async {
      _serve(_fixture);
      final read = await RemindersSource(now: () => _now).readHere();

      expect(read.app, ImportApp.reminders);
      final groceries = read.notes.firstWhere((n) => n.key == 'reminders:L1');
      expect(groceries.folder, ['Groceries']);
      expect(groceries.day, isNull);
      expect(groceries.tasks, 2);
      expect(
        groceries.content.text,
        'Groceries\n☐ Bananas\n☑ Rice\n  the 5 kg bag',
      );
      expect(groceries.createdAt, DateTime.utc(2026, 11, 28, 8));
      expect(groceries.updatedAt, DateTime.utc(2026, 11, 29, 8));
    },
  );

  test('reminders with a date go in a note for their day, with the time and '
      'how they repeat in their words', () async {
    _serve(_fixture);
    final read = await RemindersSource(now: () => _now).readHere();

    final family = read.notes.where((n) => n.folder.single == 'Family');
    final call = DateTime.parse('2026-12-07T12:30:00Z').toLocal();
    final callDay = DateTime(call.year, call.month, call.day);
    String two(int n) => n.toString().padLeft(2, '0');
    expect(
      {for (final note in family) note.day: note.content.text},
      {
        callDay:
            'Family · ${importDayLabel(callDay, _now)}\n'
            '☐ Call Mum · ${two(call.hour)}:${two(call.minute)} · every week',
        DateTime(2026, 12, 15):
            'Family · Tue 15 Dec\n☐ Book flights\n'
            '  https://example.com/flights',
      },
    );
    expect(read.taskCount, 4);
  });

  test('a list with nothing in it is counted, not imported', () async {
    _serve(
      (call) => {
        'lists': [
          {'id': 'L', 'title': 'Someday'},
        ],
        'reminders': [
          {'id': 'R', 'list': 'L', 'title': '  ', 'completed': false},
        ],
      },
    );
    final read = await RemindersSource(now: () => _now).readHere();

    expect(read.notes, isEmpty);
    expect(
      [for (final skip in read.skipped) (skip.reason, skip.name)],
      [(ImportSkipReason.empty, 'Someday')],
    );
  });

  test('a refusal says so', () async {
    _serve((call) => throw PlatformException(code: 'denied'));
    await expectLater(
      RemindersSource(now: () => _now).readHere(),
      throwsA(isA<ImportNotAllowed>()),
    );
  });

  test('repeats read as words', () {
    String? words(String frequency, [int interval = 1, List<int>? days]) =>
        reminderRepeat({
          'frequency': frequency,
          'interval': interval,
          'weekdays': ?days,
        });
    expect(words('daily'), 'every day');
    expect(words('daily', 3), 'every 3 days');
    expect(words('weekly'), 'every week');
    expect(words('weekly', 1, [7]), 'every Saturday');
    expect(words('weekly', 1, [2, 4, 6]), 'every Mon, Wed and Fri');
    expect(words('weekly', 2, [2]), 'every 2 weeks on Monday');
    expect(words('monthly'), 'every month');
    expect(words('yearly', 2), 'every 2 years');
    expect(reminderRepeat(const {}), isNull);
  });
}
