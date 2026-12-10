import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_meetings.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';

import 'calendar_fakes.dart';

void main() {
  final now = DateTime(2026, 12, 10, 9);
  final work = calendar(googleAccount(), 'work', 'Work');

  test(
    'one meeting per occurrence starting in the span, with its title and '
    'start, and nothing all-day, declined, cancelled or outside it',
    () async {
      final keychain = MemorySecureStore();
      await connectAccounts(keychain, [googleAccount()]);
      final weekly = CalendarEvent(
        kind: work.kind,
        accountId: work.accountId,
        calendarId: work.id,
        eventId: 'weekly',
        occurrence: DateTime(2026, 12, 10, 15),
        title: 'Pricing review',
        start: DateTime(2026, 12, 10, 15),
        end: DateTime(2026, 12, 10, 15, 30),
        allDay: false,
        response: CalendarResponse.accepted,
        cancelled: false,
      );
      final reader = FakeReader(
        [work],
        {
          'work': [
            event(work, 'standup', DateTime(2026, 12, 10, 10)),
            weekly,
            event(work, 'earlier', DateTime(2026, 12, 10, 8, 30)),
            event(work, 'tomorrow', DateTime(2026, 12, 11, 10)),
            event(
              work,
              'declined',
              DateTime(2026, 12, 10, 11),
              response: CalendarResponse.declined,
            ),
            event(
              work,
              'off',
              DateTime(2026, 12, 10),
              length: const Duration(days: 1),
              allDay: true,
            ),
            event(
              work,
              'cancelled',
              DateTime(2026, 12, 10, 12),
              cancelled: true,
            ),
          ],
        },
      );
      final source = fakeSource(
        keychain: keychain,
        readers: {googleAccount().key: reader},
        now: () => now,
      );
      addTearDown(source.dispose);
      final meetings = await CalendarMeetings(
        source,
      ).between(now, now.add(const Duration(hours: 24)));
      expect(meetings, [
        (
          id: event(work, 'standup', DateTime(2026, 12, 10, 10)).key,
          title: 'Event standup',
          start: DateTime(2026, 12, 10, 10),
        ),
        (id: weekly.key, title: 'Pricing review', start: weekly.start),
      ]);
      expect(
        weekly.key,
        endsWith(weekly.occurrence!.toUtc().toIso8601String()),
      );
      expect(reader.eventReads, 1);
      expect(source.isOpen, isFalse, reason: 'a read opens nothing after it');
    },
  );

  test('no calendars connected: no meetings', () async {
    final source = fakeSource(keychain: MemorySecureStore(), now: () => now);
    addTearDown(source.dispose);
    expect(
      await CalendarMeetings(
        source,
      ).between(now, now.add(const Duration(hours: 24))),
      isEmpty,
    );
  });

  test('a calendar that shows all-day events and declined meetings still '
      'reminds of neither, nor of one already under way', () async {
    final keychain = MemorySecureStore();
    await connectAccounts(keychain, [googleAccount()]);
    final reader = FakeReader(
      [work],
      {
        'work': [
          event(work, 'standup', DateTime(2026, 12, 10, 10)),
          event(
            work,
            'declined',
            DateTime(2026, 12, 10, 11),
            response: CalendarResponse.declined,
          ),
          event(
            work,
            'off',
            DateTime(2026, 12, 11),
            length: const Duration(days: 1),
            allDay: true,
          ),
          event(
            work,
            'running',
            DateTime(2026, 12, 10, 8, 30),
            length: const Duration(hours: 2),
          ),
        ],
      },
    );
    final source = fakeSource(
      keychain: keychain,
      readers: {googleAccount().key: reader},
      now: () => now,
    );
    addTearDown(source.dispose);
    source.prefs
      ..allDayEvents = true
      ..declinedMeetings = true;
    final meetings = await CalendarMeetings(
      source,
    ).between(now, now.add(const Duration(hours: 24)));
    expect([for (final m in meetings) m.title], ['Event standup']);
  });
}
