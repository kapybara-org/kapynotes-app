import 'dart:isolate';

import 'package:flutter/widgets.dart' show StringCharacters;

import '../core/share_inbox.dart' show SharedText;
import '../data/note.dart' show Note;
import 'clipboard_snapshot.dart';
import 'html_reader.dart';
import 'markdown_text.dart' show cleanPastedText;
import 'paste_converter.dart';
import 'paste_insertion.dart' show namedByHeading;
import 'paste_tree.dart';
import 'paste_writers.dart';

/// What the words other apps shared become in a note, read by what reads a
/// paste, so that sharing and pasting give the same: [words], as they go
/// at the end of a note, and [name], what they are called.
class SharedWords {
  const SharedWords({
    required this.words,
    required this.name,
    this.address,
    this.cut = false,
  });

  /// As they go at the end of a note, on lines of their own.
  final String words;

  /// The page's title for a link, else the first words: a new note's name
  /// and the name they go by in Kapy AI. Never empty.
  final String name;

  /// The address of a link shared on its own, and null for anything else.
  final String? address;

  /// Whether only the start of what was shared could be kept.
  final bool cut;

  /// A new note holding these words: named by an opening heading, as one
  /// pasted into a blank note is, or by a first line of plain words, which
  /// a shared note or message opens with; anything else, as a list, goes
  /// under [Note.untitled]. A link on its own is named by its page's title,
  /// with its address under it.
  String get newNote {
    if (address case final address?) {
      return name == address ? address : '$name\n$address';
    }
    if (namedByHeading(PasteOutput(text: words))?.text case final named?) {
      return named;
    }
    final first = words.split('\n').first;
    final plain =
        first.trim().isNotEmpty &&
        first.length <= 120 &&
        _plain(first) == first.trim() &&
        !_structure.hasMatch(first);
    return plain ? words : '${Note.blankBody}$words';
  }

  /// The longest [name].
  static const int nameMax = 60;

  /// [all] as one, in order, named as the first is, or null for none.
  static SharedWords? join(List<SharedWords> all) => switch (all) {
    [] => null,
    [final one] => one,
    [final first, ...] => SharedWords(
      words: all.map((shared) => shared.words).join('\n'),
      name: first.name,
      cut: all.any((shared) => shared.cut),
    ),
  };
}

/// [shared] as words for a note: for a [markdown] note, rich text with its
/// headings, lists, checklists and links, as pasting it gives; for any
/// other, its plain words. A link shared on its own is one line, named by
/// its page's title where the app gave one, else its address. Pictures the
/// words point at are left out, since nothing is fetched from an address.
/// Null when nothing in [shared] has words.
///
/// A long share is read away from the UI isolate.
Future<SharedWords?> readSharedWords(
  List<SharedText> shared, {
  required bool markdown,
}) {
  final size = shared.fold(
    0,
    (sum, text) => sum + (text.text?.length ?? 0) + (text.html?.length ?? 0),
  );
  if (size < 16 * 1024) {
    return Future.value(sharedWordsOf(shared, markdown: markdown));
  }
  return Isolate.run(() => sharedWordsOf(shared, markdown: markdown));
}

/// [readSharedWords], on this isolate.
SharedWords? sharedWordsOf(List<SharedText> shared, {required bool markdown}) {
  final parts = <String>[];
  String? name;
  String? address;
  var cut = false;
  for (final text in shared) {
    cut = cut || text.cut;
    final link = _loneLink(text);
    if (link != null) {
      parts.add(_linkLine(link.address, link.title, markdown: markdown));
      name ??= link.title ?? link.address;
      address = shared.length == 1 ? link.address : null;
      continue;
    }
    var words = _words(text, markdown: markdown);
    for (final link in text.links) {
      if (words.contains(link)) continue;
      final line = _linkLine(link, null, markdown: markdown);
      words = words.isEmpty ? line : '$words\n$line';
    }
    if (words.trim().isEmpty) continue;
    parts.add(words);
    name ??= _title(text.subject) ?? _firstWords(words);
  }
  if (parts.isEmpty) return null;
  return SharedWords(
    words: parts.join('\n'),
    name: _clip(name ?? '').isEmpty ? 'Shared text' : _clip(name!),
    address: address,
    cut: cut,
  );
}

/// The words of [text], without the pictures and blank lines at either
/// end.
String _words(SharedText text, {required bool markdown}) {
  final plain = text.text == null ? null : cleanPastedText(text.text!);
  final String words;
  if (markdown) {
    final converted = convertPaste(
      ClipboardSnapshot(text: plain, html: text.html),
    );
    words = converted.output.withoutPictures().text;
  } else if (plain != null && plain.trim().isNotEmpty) {
    words = plain;
  } else if (text.html case final html?) {
    words = writePlainPaste(
      HtmlPasteReader().read(html),
    ).withoutPictures().text;
  } else {
    words = '';
  }
  final lines = words.split('\n');
  while (lines.isNotEmpty && lines.first.trim().isEmpty) {
    lines.removeAt(0);
  }
  while (lines.isNotEmpty && lines.last.trim().isEmpty) {
    lines.removeLast();
  }
  return lines.join('\n');
}

/// The link [text] is, when it is one link and nothing else: one address
/// shared as a link, with no words or only its title beside it, or words
/// that are only an address, with the title the app gave, if any, before
/// or after it.
({String address, String? title})? _loneLink(SharedText text) {
  final words = (text.text ?? '').trim();
  final subject = _title(text.subject);
  if (text.links.length == 1) {
    final address = text.links.single;
    if (words.isEmpty || words == address) {
      return (address: address, title: _named(subject, address));
    }
    // A title shared beside its address, as a page's is: one short line
    // that isn't an address itself.
    if (!words.contains('\n') && words.length <= 200 && !_hasAddress(words)) {
      return (address: address, title: _named(_title(words), address));
    }
    return null;
  }
  if (text.links.isNotEmpty) return null;
  final match = _addressIn.allMatches(words).toList();
  if (match.length != 1) return null;
  final address = match.single[0]!;
  final rest = words
      .replaceRange(match.single.start, match.single.end, '')
      .replaceAll(_edges, ' ')
      .trim();
  if (rest.isEmpty) return (address: address, title: _named(subject, address));
  if (subject != null && _title(rest) == subject) {
    return (address: address, title: _named(subject, address));
  }
  return null;
}

String? _named(String? title, String address) =>
    title == null || title == address ? null : title;

/// One line for the link to [address]: named [title] in a markdown note,
/// and the title then the address in any other.
String _linkLine(String address, String? title, {required bool markdown}) {
  if (title == null) return address;
  if (!markdown) return '$title – $address';
  final escaped = title.replaceAllMapped(
    RegExp(r'[\\\[\]*_`<>]'),
    (match) => '\\${match[0]}',
  );
  return '[$escaped](${linkDestination(address)})';
}

/// [subject] as a title: on one line, with its spaces tidied, or null when
/// it has no words.
String? _title(String? subject) {
  final title = (subject ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  return title.isEmpty ? null : title;
}

/// The first line of [words] with words in it, without its markdown marks
/// or the quote marks around it, as Chrome's around a quote.
String? _firstWords(String words) {
  for (final line in words.split('\n')) {
    var plain = _plain(line);
    if (_quoted.firstMatch(plain) case final quote?) plain = quote[1]!.trim();
    if (_hasWords.hasMatch(plain)) return plain;
  }
  return null;
}

/// [line] without what marks it as a heading, an item, a task or a quote,
/// and with a link's words in place of the link.
String _plain(String line) => line
    .replaceFirst(
      RegExp(
        r'^[ \t]*((>[ \t]?)+)?([-*+][ \t]+|\d{1,9}[.)][ \t]+)?(\[[ xX]\][ \t]+)?(#{1,6}[ \t]+)?',
      ),
      '',
    )
    .replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (match) => match[1]!)
    .replaceAll(RegExp(r'[*_`]'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// [name] cut to [SharedWords.nameMax] characters, whole ones, at the last
/// space that fits, or mid-word only when nothing before has a space.
String _clip(String name) {
  final chars = name.trim().characters;
  if (chars.length <= SharedWords.nameMax) return name.trim();
  final kept = chars.take(SharedWords.nameMax).toString();
  final space = kept.lastIndexOf(RegExp(r'\s'));
  final cut = space > 0
      ? kept.substring(0, space)
      : chars.take(SharedWords.nameMax - 1).toString();
  return '${cut.trimRight()}…';
}

/// What makes a line more than plain words to a note: a quote, an item, a
/// task, a heading, a table row, a fence, a rule or display math.
final _structure = RegExp(
  r'^\s*(>|[-*+]\s|\d{1,9}[.)]\s|#{1,6}\s|\||```|~~~|\$\$|[☐☑]|(-{3,}|\*{3,}|_{3,})\s*$)',
);

/// Letters, digits or emoji: what a line needs to name something.
final _hasWords = RegExp(r'[\p{L}\p{N}\p{So}]', unicode: true);

bool _hasAddress(String words) => _addressIn.hasMatch(words);

final _addressIn = RegExp(r'https?://[^\s<>"]+[^\s<>".,;:!?)\]]');
final _quoted = RegExp(r'^["“„«]([^"“”„«»]*)["”»]$');
final _edges = RegExp(r'^[\s\-\u2013\u2014:|]+|[\s\-\u2013\u2014:|]+$');
