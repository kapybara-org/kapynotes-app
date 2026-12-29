import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/pages/page_document.dart';
import 'package:kapy_notes/pages/page_email.dart';

void main() {
  final link = Uri.parse('https://kapynotes.com/n/Hk3v9QpZ#key');
  final call = PageMeeting(
    start: DateTime(2027, 1, 8, 10).toUtc(),
    end: null,
    people: const ['Arjun Mehta', 'Nadia Rahman'],
    summary: const [
      'Arjun needs the new pricing page by Friday, with the annual plan '
          'shown first.',
    ],
    decisions: const [
      'The annual plan comes first on the pricing page',
      'The first invoice is split over two months',
    ],
    todos: const [
      PageTodo(
        text: 'Ask billing about splitting the first invoice',
        who: 'Arjun',
        sender: false,
        due: null,
        done: false,
      ),
      PageTodo(
        text: 'Send the deck',
        who: 'Sanjay',
        sender: true,
        due: null,
        done: true,
      ),
    ],
    said: null,
  );

  test('greets by first name, everyone from three, and names nobody it '
      "can't", () {
    expect(pageGreeting(['Arjun Mehta']), 'Hi Arjun,');
    expect(
      pageGreeting(['Arjun Mehta', 'Nadia Rahman']),
      'Hi Arjun and Nadia,',
    );
    expect(pageGreeting(['Arjun', 'Nadia', 'Priya']), 'Hi everyone,');
    expect(pageGreeting(['Arjun', null]), 'Hi Arjun,');
    expect(pageGreeting([null]), 'Hi,');
  });

  test("a meeting's email reads as words.md §5 writes it", () {
    final email = meetingEmail(
      to: const ['arjun@example.com', 'nadia@example.com'],
      names: const ['Arjun Mehta', 'Nadia Rahman'],
      meeting: call,
      link: link,
      sender: 'Sanjay Kumar',
      now: DateTime(2027, 1, 8, 12),
    );
    expect(email.subject, 'Notes from our call, Fri 8 Jan');
    expect(
      email.body,
      'Hi Arjun and Nadia,\n'
      '\n'
      'Here are the notes from our call today.\n'
      '\n'
      'Arjun needs the new pricing page by Friday, with the annual plan '
      'shown first.\n'
      '\n'
      'Decided\n'
      '• The annual plan comes first on the pricing page\n'
      '• The first invoice is split over two months\n'
      '\n'
      'To-dos\n'
      '• Arjun: Ask billing about splitting the first invoice\n'
      '• Sanjay: Send the deck (done)\n'
      '\n'
      'All the notes: https://kapynotes.com/n/Hk3v9QpZ#key\n'
      '\n'
      'Sanjay',
    );
  });

  test('the day reads yesterday, or the date further back', () {
    String said(DateTime now) => meetingEmail(
      to: const [],
      names: const [],
      meeting: call,
      link: link,
      sender: null,
      now: now,
    ).body.split('\n')[2];
    expect(
      said(DateTime(2027, 1, 9, 9)),
      'Here are the notes from our call yesterday.',
    );
    expect(
      said(DateTime(2027, 1, 12)),
      'Here are the notes from our call on Fri 8 Jan.',
    );
  });

  test('no decisions or no to-dos leaves that part out, and no name leaves '
      'it unsigned', () {
    final email = meetingEmail(
      to: const ['arjun@example.com'],
      names: const ['Arjun Mehta'],
      meeting: PageMeeting(
        start: call.start,
        end: null,
        people: const [],
        summary: call.summary,
        decisions: const [],
        todos: const [],
        said: null,
      ),
      link: link,
      sender: null,
      now: DateTime(2027, 1, 8, 12),
    );
    expect(email.body, isNot(contains('Decided')));
    expect(email.body, isNot(contains('To-dos')));
    expect(
      email.body,
      endsWith('All the notes: https://kapynotes.com/n/Hk3v9QpZ#key'),
    );
  });

  test('on Windows and Linux: the summary and where the decisions and '
      'to-dos are, under 2,000 characters', () {
    final long = PageMeeting(
      start: call.start,
      end: null,
      people: const [],
      summary: [
        for (var n = 0; n < 40; n++) 'A line of the summary, number $n.',
      ],
      decisions: call.decisions,
      todos: call.todos,
      said: null,
    );
    final email = meetingEmail(
      to: const ['arjun@example.com'],
      names: const ['Arjun Mehta'],
      meeting: long,
      link: link,
      sender: 'Sanjay',
      now: DateTime(2027, 1, 8, 12),
      short: true,
    );
    expect(
      email.mailto.toString().length,
      lessThanOrEqualTo(pageEmailShortLength),
    );
    expect(email.body, isNot(contains('Decided')));
    expect(
      email.body,
      contains(
        'The decisions and to-dos are here: https://kapynotes.com/n/Hk3v9QpZ#key',
      ),
    );
    expect(email.body, contains('number 0.'));
    expect(email.body, contains('…'));
  });

  test("a note's email: its text, then the link to the whole note", () {
    final email = noteEmail(
      to: const ['arjun@example.com'],
      names: const ['Arjun Mehta'],
      title: 'Lisbon trip',
      text: '• Pack light',
      link: link,
      sender: 'Sanjay Kumar',
    );
    expect(email.subject, 'Lisbon trip');
    expect(
      email.body,
      'Hi Arjun,\n\n• Pack light\n\n'
      'The whole note: https://kapynotes.com/n/Hk3v9QpZ#key\n\nSanjay',
    );
  });

  test('a note with no title is a note from its sender', () {
    PageEmail of(String? sender) => noteEmail(
      to: const [],
      names: const [],
      title: ' ',
      text: 'Pack light',
      link: link,
      sender: sender,
    );
    expect(of('Sanjay Kumar').subject, 'A note from Sanjay');
    expect(of(null).subject, 'A note');
  });

  test('on Windows and Linux a long note is cut at a line end, with "…" only '
      'when it was cut', () {
    PageEmail of(String text) => noteEmail(
      to: const ['arjun@example.com'],
      names: const [],
      title: 'Lisbon trip',
      text: text,
      link: link,
      sender: null,
      short: true,
    );
    expect(of('• Pack light').body, isNot(contains('…')));
    final long = of([for (var n = 0; n < 200; n++) '• Item $n'].join('\n'));
    expect(
      long.mailto.toString().length,
      lessThanOrEqualTo(pageEmailShortLength),
    );
    expect(long.body, contains('• Item 0\n'));
    expect(long.body, matches(RegExp(r'• Item \d+…\n\nThe whole note: ')));
  });

  test('mailto escapes every part, with mail line breaks', () {
    final email = noteEmail(
      to: const ['a+b@example.com', 'c@example.com'],
      names: const [],
      title: 'Q&A = done?',
      text: 'One\nTwo',
      link: link,
      sender: null,
    );
    final uri = email.mailto.toString();
    expect(
      uri,
      startsWith(
        'mailto:a%2Bb%40example.com,c%40example.com?subject=Q%26A%20%3D%20done%3F&body=',
      ),
    );
    expect(uri, contains('One%0D%0ATwo'));
    expect(uri, isNot(contains('+')));
  });
}
