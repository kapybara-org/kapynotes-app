import 'package:kapy_notes/recaps/recap_digest.dart';
import 'package:kapy_notes/recaps/recap_lines.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/recaps/recap_record.dart';
import 'package:kapy_notes/recaps/recap_story.dart';

/// Recaps as the boards draw them (Paper p-2-0), a month and a year, for the
/// viewer's tests, goldens and the phone's integration test.

RecapRecord _record(
  RecapKind kind,
  DateTime day, {
  required RecapCounts counts,
  required List<int> chart,
  int run = 0,
  List<RecapTopic> topics = const [],
  RecapCounts previous = const RecapCounts(),
}) => RecapRecord(
  period: RecapPeriod.containing(day, kind, firstWeekday: DateTime.monday),
  timeZone: 'Asia/Kolkata',
  firstWeekday: DateTime.monday,
  madeAt: DateTime(2026, 11, 27, 9),
  numbers: RecapNumbers(
    counts: counts,
    chart: chart,
    longestRun: run,
    topics: topics,
    previous: previous,
  ),
  fingerprint: '0123456789abcdef',
);

/// November 2026: four cards.
RecapStory sampleMonth() => RecapStory(
  record: _record(
    RecapKind.month,
    DateTime(2026, 11, 19),
    counts: const RecapCounts(
      notes: 96,
      tasksDone: 71,
      voiceNotes: 9,
      voiceMinutes: 200,
    ),
    chart: const [
      1, 2, 3, 0, 2, 3, 1, 2, 6, 3, 3, 2, 1, 0, 3, 2, 6, 7, 3, 1, 1, 2, //
      3, 2, 3, 6, 1, 1, 2, 2,
    ],
    run: 12,
    topics: const [
      (name: 'Work', notes: 38),
      (name: 'Acme', notes: 21),
      (name: 'Lisbon', notes: 12),
    ],
  ),
  lines: const RecapLines(
    title: 'A month of small, steady days',
    highlights: [
      RecapHighlight(
        noteId: 'arjun',
        title: 'Call with Arjun',
        line: 'Pricing page is due Friday, with the annual plan shown first.',
      ),
      RecapHighlight(
        noteId: 'quote',
        title: 'Quote for the deck',
        line: '40 seats at 12 comes to 480 a month.',
      ),
    ],
    topics: [
      (name: 'Acme', line: 'The pricing deck went from draft to signed.'),
    ],
    next: 'Finish Acme, then a slower month.',
  ),
  open: const ['Send the deck', 'Plan the Lisbon week'],
  colours: const {'work': 'mustard', 'acme': 'rust', 'lisbon': 'slate'},
);

/// 2026: seven cards.
RecapStory sampleYear({RecapLines? lines, int voiceMinutes = 1860}) =>
    RecapStory(
      record: _record(
        RecapKind.year,
        DateTime(2026, 6, 1),
        counts: RecapCounts(
          notes: 412,
          tasksDone: 1086,
          voiceNotes: 40,
          voiceMinutes: voiceMinutes,
        ),
        chart: const [28, 31, 58, 36, 30, 44, 26, 22, 35, 33, 49, 24],
        run: 23,
        topics: const [
          (name: 'Work', notes: 164),
          (name: 'Acme', notes: 88),
          (name: 'Lisbon', notes: 41),
        ],
      ),
      lines:
          lines ??
          const RecapLines(
            title: 'Lisbon, Acme and a lot of mornings',
            topics: [
              (name: 'Lisbon', line: 'A week in June, planned since March.'),
            ],
            moments: [
              (month: 3, line: 'Signed the Acme deal'),
              (month: 6, line: 'First week in Lisbon'),
              (month: 9, line: 'Finished The Overstory'),
              (month: 11, line: 'The deck, finally'),
            ],
            line: 'Write it down first. Decide on Monday.',
            next: 'Keep the mornings. Ship more.',
          ),
      open: const ['Plan the 2027 Lisbon trip', 'Read 12 books'],
      colours: const {
        'work': 'mustard',
        'acme': 'rust',
        'lisbon': 'slate',
        'reading': 'sage',
        'health': 'plum',
      },
    );
