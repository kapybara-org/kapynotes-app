import 'dart:convert';

/// The to-dos a shared page hands over with Add to my to-dos (KAP-1080):
/// base64url JSON `{v:1, from, items:[{t, due?}]}` in the fragment of
/// `https://go.kapynotes.com/add#…` on a phone, or `kapynotes://add#…` from
/// a computer's browser. Any website can make such a link, so it is read as
/// untrusted, the way the page itself reads it: its size is checked before it
/// is decoded, and anything that isn't exactly this shape is refused whole.
class AddTodos {
  const AddTodos({required this.from, required this.items});

  /// What the to-dos came from: the shared page's title.
  final String from;
  final List<AddTodo> items;
}

/// One to-do from a link: its words, on one line, and its day if it has one.
class AddTodo {
  const AddTodo(this.text, {this.due});

  final String text;
  final DateTime? due;
}

/// What a link to Add to my to-dos held: its to-dos, or nothing that could
/// be read.
sealed class AddLink {
  const AddLink();
}

class AddLinkTodos extends AddLink {
  const AddLinkTodos(this.todos);

  final AddTodos todos;
}

/// A link to Add to my to-dos that holds none, or nothing readable.
class AddLinkEmpty extends AddLink {
  const AddLinkEmpty();
}

const addLinkVersion = 1;
const addLinkMaxItems = 24;
const addLinkMaxText = 300;

/// Room for 24 to-dos of 300 four-byte characters, escaped, in base64url:
/// the page's own bound, checked before anything is decoded.
const addLinkMaxFragment = 48000;

final _base64url = RegExp(r'^[A-Za-z0-9_-]+$');
final _day = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// Line breaks, tabs, other control characters, the marks that turn
/// text's direction and the character a note keeps a picture's place with,
/// all of which would let a to-do reach past its own line or read as
/// something it isn't.
final _unruly = RegExp(
  '[\u0000-\u001F\u007F-\u009F\u200E\u200F\u202A-\u202E\u2066-\u2069'
  '\u2028\u2029\uFFFC]',
);

/// [uri] as Add to my to-dos, or null for a link that is something else.
AddLink? readAddLink(Uri uri) {
  final add = switch (uri.scheme) {
    'kapynotes' => uri.host == 'add' && (uri.path.isEmpty || uri.path == '/'),
    'https' =>
      uri.host.toLowerCase() == 'go.kapynotes.com' &&
          (uri.path == '/add' || uri.path == '/add/'),
    _ => false,
  };
  if (!add) return null;
  final todos = _read(uri.fragment);
  return todos == null ? const AddLinkEmpty() : AddLinkTodos(todos);
}

AddTodos? _read(String fragment) {
  if (fragment.isEmpty ||
      fragment.length > addLinkMaxFragment ||
      !_base64url.hasMatch(fragment)) {
    return null;
  }
  final Object? value;
  try {
    value = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(fragment))),
    );
  } on FormatException {
    return null;
  }
  if (value is! Map<String, Object?> ||
      value['v'] != addLinkVersion ||
      value['items'] is! List<Object?>) {
    return null;
  }
  final from = _text(value['from']);
  final items = value['items']! as List<Object?>;
  if (from == null || items.isEmpty || items.length > addLinkMaxItems) {
    return null;
  }
  final todos = <AddTodo>[];
  for (final item in items) {
    if (item is! Map<String, Object?>) return null;
    final text = _text(item['t']);
    if (text == null) return null;
    final due = item['due'];
    if (item.containsKey('due') && due is! String) return null;
    final day = due is String ? _strictDay(due) : null;
    if (due is String && day == null) return null;
    todos.add(AddTodo(text, due: day));
  }
  return AddTodos(from: from, items: todos);
}

/// Plain words on one line, at most [addLinkMaxText] characters.
String? _text(Object? value) {
  if (value is! String) return null;
  final text = value.replaceAll(_unruly, ' ').replaceAll(RegExp(r'\s+'), ' ');
  final trimmed = text.trim();
  if (trimmed.isEmpty || trimmed.runes.length > addLinkMaxText) return null;
  return trimmed;
}

/// A real calendar day written as YYYY-MM-DD, and nothing looser.
DateTime? _strictDay(String value) {
  final match = _day.firstMatch(value);
  if (match == null) return null;
  final [y, m, d] = [for (var i = 1; i <= 3; i++) int.parse(match[i]!)];
  final day = DateTime(y, m, d);
  return day.year == y && day.month == m && day.day == d ? day : null;
}

/// How much of [AddTodos.from] a heading shows, so words planted in a link
/// can't fill the screen under our name: the page's own bound.
const addLinkHeadingMax = 60;

/// [from] cut to [addLinkHeadingMax] characters, with an ellipsis when cut.
String addLinkHeading(String from) {
  final chars = from.runes.toList();
  if (chars.length <= addLinkHeadingMax) return from;
  final cut = String.fromCharCodes(chars.take(addLinkHeadingMax - 1));
  return '${cut.trimRight()}…';
}
