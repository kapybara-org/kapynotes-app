import 'page_document.dart';

/// What the person's own mail app gets when Share's button says Email 2
/// people (words.md §5): to whom, the subject and the message. Kapy Notes
/// sends nothing itself.
class PageEmail {
  const PageEmail({
    required this.to,
    required this.subject,
    required this.body,
  });

  final List<String> to;
  final String subject;
  final String body;

  /// The draft as a mailto: link, every part escaped, with the line breaks
  /// mail wants.
  Uri get mailto {
    String part(String text) => Uri.encodeComponent(text);
    return Uri.parse(
      'mailto:${to.map(part).join(',')}'
      '?subject=${part(subject)}'
      '&body=${part(body.replaceAll('\n', '\r\n'))}',
    );
  }
}

/// How long a mailto: link may be where the mail app is handed one on the
/// command line or through the shell: Windows and Linux.
const int pageEmailShortLength = 2000;

/// "Hi Arjun,", "Hi Arjun and Nadia,", "Hi everyone," for three or more,
/// by first name; somebody without a name isn't named.
String pageGreeting(List<String?> names) {
  if (names.length >= 3) return 'Hi everyone,';
  final first = [
    for (final name in names)
      if (name != null && name.trim().isNotEmpty)
        name.trim().split(RegExp(r'\s+')).first,
  ];
  return first.isEmpty ? 'Hi,' : 'Hi ${first.join(' and ')},';
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _day(DateTime day) =>
    '${_weekdays[day.weekday - 1]} ${day.day} ${_months[day.month - 1]}';

/// A meeting's email: the summary, what was decided and the to-dos, and the
/// link to all the notes. [short] is the one for Windows and Linux, whose
/// mail apps take a short message: the summary and the link, where the
/// decisions and to-dos are.
PageEmail meetingEmail({
  required List<String> to,
  required List<String?> names,
  required PageMeeting meeting,
  required Uri link,
  required String? sender,
  required DateTime now,
  bool short = false,
}) {
  final start = meeting.start.toLocal();
  final today = DateTime(now.year, now.month, now.day);
  final on = DateTime(start.year, start.month, start.day);
  final when = on == today
      ? 'today'
      : on == today.subtract(const Duration(days: 1))
      ? 'yesterday'
      : 'on ${_day(start)}';
  final signed = _firstName(sender);
  String body(String summary) => [
    pageGreeting(names),
    '',
    'Here are the notes from our call $when.',
    if (summary.isNotEmpty) ...['', summary],
    if (short) ...[
      '',
      'The decisions and to-dos are here: $link',
    ] else ...[
      if (meeting.decisions.isNotEmpty) ...[
        '',
        'Decided',
        for (final decision in meeting.decisions) '• $decision',
      ],
      if (meeting.todos.isNotEmpty) ...[
        '',
        'To-dos',
        for (final todo in meeting.todos)
          '• ${todo.who == null ? '' : '${todo.who}: '}${todo.text}'
              '${todo.done ? ' (done)' : ''}',
      ],
      '',
      'All the notes: $link',
    ],
    if (signed != null) ...['', signed],
  ].join('\n');
  final subject = 'Notes from our call, ${_day(start)}';
  var summary = meeting.summary.join('\n\n');
  var draft = PageEmail(to: to, subject: subject, body: body(summary));
  while (short && summary.isNotEmpty && _tooLong(draft)) {
    summary = _shorter(summary);
    draft = PageEmail(to: to, subject: subject, body: body(summary));
  }
  return draft;
}

/// A note's email: its text as Copy as text writes it, without the title
/// the subject already is, and the link to the whole note. [short] cuts the
/// text at a line end to fit Windows' and Linux's mail apps.
PageEmail noteEmail({
  required List<String> to,
  required List<String?> names,
  required String title,
  required String text,
  required Uri link,
  required String? sender,
  bool short = false,
}) {
  final signed = _firstName(sender);
  String body(String text) => [
    pageGreeting(names),
    '',
    if (text.isNotEmpty) ...[text, ''],
    'The whole note: $link',
    if (signed != null) ...['', signed],
  ].join('\n');
  final subject = title.trim().isNotEmpty
      ? title.trim()
      : signed == null
      ? 'A note'
      : 'A note from $signed';
  var kept = text.trim();
  var draft = PageEmail(to: to, subject: subject, body: body(kept));
  while (short && kept.isNotEmpty && _tooLong(draft)) {
    kept = _shorter(kept);
    draft = PageEmail(to: to, subject: subject, body: body(kept));
  }
  return draft;
}

bool _tooLong(PageEmail draft) =>
    draft.mailto.toString().length > pageEmailShortLength;

/// [text] a line shorter, or a word shorter when it is one line, ending in
/// "…".
String _shorter(String text) {
  final open = text.endsWith('…') ? text.substring(0, text.length - 1) : text;
  final line = open.lastIndexOf('\n');
  final word = open.lastIndexOf(' ');
  final cut = line > 0 ? line : word;
  return cut <= 0 ? '' : '${open.substring(0, cut).trimRight()}…';
}

String? _firstName(String? name) {
  final trimmed = name?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed.split(RegExp(r'\s+')).first;
}
