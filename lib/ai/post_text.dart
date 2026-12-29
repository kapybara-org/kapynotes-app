/// What keeps a post (KAP-1079) to its rules whichever model wrote it, the
/// app's copy of the server's server/src/post-text.ts: no dash used as a
/// pause, and the claim check behind "Not in your note". Kapy AI Cloud's
/// answers already come through the server's; the device's own model and
/// the person's own accounts come through these. Nothing here logs text.
library;

const _pauseDashes = '\u2013\u2014\u2015\u2e3a\u2e3b';

final _range = RegExp('(\\d)[ \\t]*[\\u2012$_pauseDashes][ \\t]*(?=\\d)');
final _listMark = RegExp('(^|\\n)([ \\t]*)[$_pauseDashes][ \\t]*');
final _pause = RegExp(
  '[ \\t]*[$_pauseDashes]+[ \\t]*|(?<=\\S)[ \\t]+--?[ \\t]+(?=\\S)|'
  '(?<=\\S)--(?=\\S)',
);
final _closing = RegExp('[)\\]}\'"”’,.;:!?।]');
final _stop = RegExp('[,.;:!?।]');
final _opening = RegExp('[(\\[{\'"“‘]');

/// [text] with every dash used as a pause taken out, in any language:
/// - between two numbers an en or em dash is a range, and becomes "-"
///   ("25–35");
/// - at the start of a line it is a list mark, and becomes "- ";
/// - anywhere else an en or em dash, a spaced "-" or "--" between words, is
///   a pause: it becomes ", ", or a space after a comma or full stop, or
///   goes at the end of a line or before closing punctuation.
/// A hyphen inside a word ("well-paid") stays.
String withoutDashes(String text) => text
    .replaceAllMapped(_range, (match) => '${match[1]}-')
    .replaceAllMapped(_listMark, (match) => '${match[1]}${match[2]}- ')
    .replaceAllMapped(_pause, (match) {
      final all = match.input;
      final before = match.start == 0 ? null : all[match.start - 1];
      final after = match.end >= all.length ? null : all[match.end];
      if (before == null ||
          before == '\n' ||
          after == null ||
          after == '\n' ||
          after == '\r') {
        return '';
      }
      if (_closing.hasMatch(after)) return '';
      if (_stop.hasMatch(before)) return ' ';
      if (_opening.hasMatch(before)) return '';
      return ', ';
    });

/// [withoutDashes] over an answer that comes in pieces: [push] gives back
/// what can be shown now and holds the end of a piece that the next one
/// could still change (spaces, dashes, a hyphen); [end] gives back the
/// rest. Shown pieces put together are [withoutDashes] of the whole.
class DashFilter {
  String _held = '';
  String _last = '';

  static final _tail = RegExp(
    '[ \\t\\u00a0\\u2012\\u2013\\u2014\\u2015\\u2e3a\\u2e3b-]*\$',
  );

  String push(String piece) {
    _held += piece;
    final tail = _tail.firstMatch(_held)!.start;
    final ready = _held.substring(0, tail);
    _held = _held.substring(tail);
    return _show(ready);
  }

  String end() {
    final rest = _held;
    _held = '';
    return _show(rest, last: true);
  }

  String _show(String ready, {bool last = false}) {
    if (ready.isEmpty) return '';
    final context = _last;
    var shown = withoutDashes(context + ready).substring(context.length);
    if (last) shown = shown.replaceFirst(RegExp(r'[ \t]+$'), '');
    if (shown.isNotEmpty) _last = shown[shown.length - 1];
    return shown;
  }
}

/// [pieces], an answer as it comes, through a [DashFilter]: what a model
/// writes is shown with no dash as a pause, as the server shows Kapy AI
/// Cloud's.
Stream<String> streamWithoutDashes(Stream<String> pieces) async* {
  final filter = DashFilter();
  await for (final piece in pieces) {
    final shown = filter.push(piece);
    if (shown.isNotEmpty) yield shown;
  }
  final rest = filter.end();
  if (rest.isNotEmpty) yield rest;
}

// ---------------------------------------------------------------------------
// The claim check ("Not in your note")

/// What a sentence of a post claims that its note doesn't.
enum ClaimKind { number, name, feeling, result, lesson, time }

/// A sentence of a post, where it starts and ends in the post for the draft
/// to mark, and what it claims that the note doesn't.
typedef NewClaim = ({
  int start,
  int end,
  List<({ClaimKind kind, String word})> claims,
});

const Map<String, double> _numberWords = {
  'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6, 'seven': 7, //
  'eight': 8, 'nine': 9, 'ten': 10, 'eleven': 11, 'twelve': 12,
  'thirteen': 13, 'fourteen': 14, 'fifteen': 15, 'sixteen': 16,
  'seventeen': 17, 'eighteen': 18, 'nineteen': 19, 'twenty': 20,
  'thirty': 30, 'forty': 40, 'fifty': 50, 'sixty': 60, 'seventy': 70,
  'eighty': 80, 'ninety': 90, 'hundred': 100, 'thousand': 1000,
  'million': 1e6, 'billion': 1e9, 'dozen': 12, 'lakh': 1e5, 'crore': 1e7,
  'half': 0.5, 'twice': 2, 'double': 2, 'triple': 3,
  'दो': 2, 'तीन': 3, 'चार': 4, 'पाँच': 5, 'पांच': 5, 'छह': 6, 'सात': 7,
  'आठ': 8, 'नौ': 9, 'दस': 10, 'बीस': 20, 'पचास': 50, 'सौ': 100,
  'हज़ार': 1000, 'हजार': 1000, 'लाख': 1e5, 'करोड़': 1e7,
};

/// Feelings that mean much the same: a post may say any of a group the note
/// holds one of, and none of a group it doesn't.
const List<List<String>> _feelings = [
  [
    'happy',
    'glad',
    'good',
    'great',
    'khush',
    'accha',
    'achha',
    'खुश',
    'अच्छा',
    'joy',
    'pleased',
  ],
  ['proud', 'pride', 'garv', 'गर्व'],
  ['grateful', 'thankful', 'gratitude', 'shukriya', 'आभारी', 'धन्यवाद'],
  ['excited', 'thrilled', 'pumped', 'buzzing', 'delighted'],
  [
    'nervous',
    'scared',
    'anxious',
    'afraid',
    'terrified',
    'fear',
    'worried',
    'dar',
    'डर',
    'घबराहट',
    'घबरा',
  ],
  ['sad', 'upset', 'gutted', 'heartbroken', 'dukhi', 'दुखी', 'udaas', 'उदास'],
  [
    'angry',
    'annoyed',
    'annoying',
    'frustrated',
    'irritated',
    'furious',
    'gussa',
    'गुस्सा',
  ],
  ['relieved', 'relief', 'sukoon', 'राहत'],
  ['tired', 'exhausted', 'drained', 'thak', 'thaka', 'थकान', 'थका'],
  ['love', 'loved', 'adore', 'pyaar', 'प्यार'],
  ['embarrassed', 'ashamed', 'humiliating', 'humbling', 'sharam', 'शर्म'],
  ['stung', 'hurt', 'painful'],
];

/// Results, each with the other forms of the same word: a post may use any
/// form the note has one of.
const List<List<String>> _results = [
  ['win', 'won', 'wins'], ['lose', 'lost', 'loses'], ['sign', 'signed'], //
  ['close', 'closed'], ['hire', 'hired'], ['fire', 'fired'],
  ['sell', 'sold', 'sales'], ['book', 'booked'],
  ['renew', 'renewed', 'renewal'], ['double', 'doubled'],
  ['triple', 'tripled'], ['grow', 'grew', 'growth', 'grown'],
  ['launch', 'launched'], ['ship', 'shipped'], ['viral'], ['revenue'],
  ['profit', 'profits'], ['best'], ['worst'], ['biggest', 'largest'],
  ['fastest'], ['million', 'millions'],
  ['promote', 'promoted', 'promotion'], ['fund', 'funded', 'funding'],
  ['award', 'awarded'], ['pay', 'paid'],
];

const List<List<String>> _lessons = [
  ['lesson', 'lessons'], ['learn', 'learned', 'learnt', 'learning'], //
  ['takeaway'], ['secret'], ['truth'], ['sikha', 'seekha', 'सीख', 'सीखा'],
];

/// When something happened: a post may name a time of day, a day or a month
/// only when the note does. A short form ("oct") counts for the note, never
/// for the post, where "sat" or "may" mean something else.
const List<List<String>> _times = [
  ['morning', 'subah', 'सुबह'], ['afternoon', 'dopahar', 'दोपहर'], //
  ['evening', 'shaam', 'शाम'], ['night', 'tonight', 'raat', 'रात'],
  ['yesterday'], ['tomorrow'], ['weekend'], ['monday', 'mon'],
  ['tuesday', 'tue'], ['wednesday', 'wed'], ['thursday', 'thu'],
  ['friday', 'fri'], ['saturday', 'sat'], ['sunday', 'sun'],
  ['january', 'jan'], ['february', 'feb'], ['march', 'mar'],
  ['april', 'apr'], ['may'], ['june', 'jun'], ['july', 'jul'],
  ['august', 'aug'], ['september', 'sep', 'sept'], ['october', 'oct'],
  ['november', 'nov'], ['december', 'dec'],
];

const _sentenceStartOk = {
  'I',
  "I'm",
  "I've",
  "I'd",
  "I'll",
  'LinkedIn',
  'X',
  'OK',
};

/// Words that often start a sentence a post adds around the note's facts:
/// a capitalised word at the start of a sentence counts as a name only when
/// it is neither in the note nor one of these.
final Set<String> _starters =
    ("a an the this that these those it its it's i'm we we're our you your "
            'they their he she his her my me us them there here so and but or then '
            'now still also just even only yet both each every all most some no not '
            'nobody none one two first last next today tonight yesterday tomorrow '
            'when while after before since until because if though although as at by '
            'for from in into of on to with without about over under again once '
            'twice what why how who which where whatever honestly finally actually '
            'really plus turns turned same different another other more less much '
            'many few lots half new old big small good bad best worst never always '
            'maybe sometimes often anyway well yes ok okay thanks thank sold lost won '
            'made took got went came did had was were is are be being been do does '
            'done have has say said says asked told tried kept found started stopped '
            'moved ran wrote built shipped wanted needed felt thought knew learned '
            'learnt left back home work mine yours ours redid '
            'ab aaj phir fir toh to bas sirf kuch isliye isi iss is woh wo usne '
            'unhone humne maine mera meri mere hamara hamari aapke aapka aap kal sab '
            'sabse pehle jab agar lekin par aur ek yeh ye kya kaise kyun kabhi abhi '
            'haan nahi naya nayi team koi hum aage unka unki uska uski iska apna apni')
        .split(' ')
        .toSet();

final _latin = RegExp(r"^[a-z][a-z'’]*$");

String _stem(String word) => _latin.hasMatch(word)
    ? word
          .replaceFirst(RegExp(r"['’]s$"), '')
          .replaceFirst(RegExp(r'(?:ing|ed|es|s|ly)$'), '')
    : word;

final _token = RegExp(r"[\p{L}\p{N}][\p{L}\p{M}\p{N}'’.,]*", unicode: true);

List<String> _tokens(String text) => [
  for (final match in _token.allMatches(text))
    match[0]!.replaceFirst(RegExp(r'[.,]+$'), ''),
];

/// Every number in [text], as values: "€6,000" and "6000" are one, "18k" is
/// 18000, "३" is 3, "three" is 3, "25-35" is 25 and 35.
List<double> numbersIn(String text) {
  final western = text.replaceAllMapped(
    RegExp('[०-९]'),
    (match) => '${match[0]!.codeUnitAt(0) - 0x966}',
  );
  final values = <double>[];
  for (final match in RegExp(
    r'\d+(?:[.,]\d+)*(?:\s?[kK]\b)?',
  ).allMatches(western)) {
    var raw = match[0]!.replaceAll(RegExp(r'\s'), '');
    final thousands = RegExp(r'[kK]$').hasMatch(raw);
    raw = raw.replaceFirst(RegExp(r'[kK]$'), '');
    final grouped = RegExp(r'^\d{1,3}(?:[.,]\d{3})+$').hasMatch(raw);
    final value = double.tryParse(
      grouped ? raw.replaceAll(RegExp('[.,]'), '') : raw.replaceFirst(',', '.'),
    );
    if (value != null && value.isFinite) {
      values.add(thousands ? value * 1000 : value);
    }
  }
  for (final match in RegExp(
    r'[\p{L}\p{M}]+',
    unicode: true,
  ).allMatches(western.toLowerCase())) {
    final value = _numberWords[match[0]];
    if (value != null) values.add(value);
  }
  return values;
}

final _sentenceSplit = RegExp('(?<=[.!?।])["\'”’)]*\\s+|\\n+', unicode: true);
final _quotesAhead = RegExp('^["\'”’)]*');
final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// [post]'s sentences, where they start and end: each ends at . ! ? or ।
/// (and any closing quote after it) or a line break.
List<({int start, int end})> sentenceRanges(String post) {
  final ranges = <({int start, int end})>[];
  var start = 0;
  for (final match in _sentenceSplit.allMatches(post)) {
    ranges.add((
      start: start,
      end: match.start + _quotesAhead.firstMatch(match[0]!)!.end,
    ));
    start = match.end;
  }
  ranges.add((start: start, end: post.length));
  return [
    for (final (:start, :end) in ranges)
      if (post.substring(start, end) case final text) ...[
        if ((
              start: start + text.length - text.trimLeft().length,
              end: start + text.trimRight().length,
            )
            case final range
            when range.end > range.start &&
                _letterOrDigit.hasMatch(post.substring(range.start, range.end)))
          range,
      ],
  ];
}

final _hashtag = RegExp(r'#[\p{L}\p{M}\p{N}_]+', unicode: true);
final _camel = RegExp(r'^[A-Z]?[a-z]+[A-Z]');
final _capital = RegExp(r'^\p{Lu}', unicode: true);
final _acronym = RegExp(r'^\p{Lu}{2,}$', unicode: true);
final _ordinal = RegExp(r'^(?:first|second|third|fourth|fifth|tenth)$');

/// The claim check behind "Not in your note": each sentence of [post] that
/// claims something [source] (the note or notes, and the person's own
/// questions) doesn't hold, with what it claims. A claim is a number whose
/// value isn't in the source; a name, a capitalised word, acronym or
/// CamelCase word that the source doesn't have (at the start of a sentence
/// only when it isn't a common opening word); a feeling, a result, a lesson
/// or a time of day or week from a group of words the source has none of.
/// New wording, a new first line or a new order claims nothing and passes.
List<NewClaim> claimsNotInNote(String post, String source) {
  final known = {
    for (final token in _tokens(source)) _stem(token.toLowerCase()),
  };
  final numbers = numbersIn(source).toSet();
  final felt = [
    for (final group in _feelings)
      if (group.any((word) => known.contains(_stem(word)))) group,
  ];
  final flagged = <NewClaim>[];
  final text = post.replaceAllMapped(_hashtag, (tag) => ' ' * tag[0]!.length);
  for (final range in sentenceRanges(text)) {
    final sentence = text.substring(range.start, range.end);
    final claims = <({ClaimKind kind, String word})>[
      for (final value in numbersIn(sentence))
        if (!numbers.contains(value))
          (kind: ClaimKind.number, word: _number(value)),
    ];
    for (final (index, word) in _tokens(sentence).indexed) {
      if (RegExp(r'^\d').hasMatch(word)) continue;
      final lower = word.toLowerCase();
      final isKnown = known.contains(_stem(lower));
      final camel = _camel.hasMatch(word);
      final capital =
          _capital.hasMatch(word) && !_sentenceStartOk.contains(word);
      final acronym = _acronym.hasMatch(word);
      final day = _times.any((group) => group.contains(lower));
      final opening =
          index == 0 &&
          (_starters.contains(lower) ||
              RegExp(r'(?:ed|ing)$').hasMatch(lower) ||
              RegExp("['’]").hasMatch(word));
      final counted =
          _numberWords.containsKey(lower) || _ordinal.hasMatch(lower);
      final name = !counted && (camel || acronym || (capital && !opening));
      if (!isKnown && !day && name) {
        claims.add((kind: ClaimKind.name, word: word));
      }
      final feeling = _feelings
          .where(
            (group) =>
                group.contains(lower) ||
                group.any(
                  (term) =>
                      _latin.hasMatch(term) && _stem(term) == _stem(lower),
                ),
          )
          .firstOrNull;
      if (feeling != null && !felt.contains(feeling)) {
        claims.add((kind: ClaimKind.feeling, word: word));
      }
      final result = _results
          .where((group) => group.contains(lower))
          .firstOrNull;
      if (result != null &&
          !result.any((form) => known.contains(_stem(form)))) {
        claims.add((kind: ClaimKind.result, word: word));
      }
      final lesson = _lessons
          .where((group) => group.contains(lower))
          .firstOrNull;
      if (lesson != null &&
          !lesson.any((form) => known.contains(_stem(form)))) {
        claims.add((kind: ClaimKind.lesson, word: word));
      }
      final time = RegExp(r'^[a-z]{1,3}$').hasMatch(lower)
          ? null
          : _times.where((group) => group.contains(lower)).firstOrNull;
      if (time != null && !time.any((form) => known.contains(_stem(form)))) {
        claims.add((kind: ClaimKind.time, word: word));
      }
    }
    if (claims.isNotEmpty) {
      flagged.add((start: range.start, end: range.end, claims: claims));
    }
  }
  return flagged;
}

/// [value] as the server's `String(value)` writes it: "45", "0.5".
String _number(double value) =>
    value == value.truncateToDouble() ? '${value.toInt()}' : '$value';
