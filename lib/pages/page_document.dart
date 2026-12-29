import 'dart:convert';

/// A note as a page anyone can open in a browser (KAP-1080): what the app
/// saw, as typed blocks, sealed under the link's key. Mirrors
/// `packages/contract/src/pages.ts` in kapynotes; the shared vectors in
/// test/pages/page_box_test.dart hold the two together.
///
/// The browser runs no markdown and no calculator, so everything here is
/// already as the app showed it. The server never reads any of it.
class PageDocument {
  const PageDocument({
    required this.id,
    required this.update,
    required this.kind,
    required this.title,
    required this.sender,
    required this.updatedAt,
    required this.meeting,
    required this.blocks,
    required this.pictures,
  });

  static const int version = 1;

  /// The page's own id: the reader refuses a document whose id isn't the
  /// URL's.
  final String id;

  /// 0 when made, one more with each Update.
  final int update;
  final PageKind kind;
  final String title;

  /// The name on the sender's account; null shows "Shared with Kapy Notes".
  final String? sender;
  final DateTime updatedAt;

  /// A meeting page's own parts, and only a meeting page's.
  final PageMeeting? meeting;
  final List<PageBlock> blocks;
  final List<PagePicture> pictures;

  /// In the contract's key order, so the same document makes the same bytes
  /// in every language.
  Map<String, Object?> toJson() => {
    'v': version,
    'id': id,
    'update': update,
    'kind': kind.name,
    'title': title,
    'sender': sender,
    'updatedAt': pageInstant(updatedAt),
    'meeting': meeting?.toJson(),
    'blocks': [for (final block in blocks) block.toJson()],
    'pictures': [for (final picture in pictures) picture.toJson()],
  };

  String encode() => jsonEncode(toJson());

  /// Reads a document back, as the contract's schema does: null unless it is
  /// whole, within every limit, and its links are only http, https or
  /// mailto. Untrusted: it came from the server.
  static PageDocument? fromJson(Object? raw) {
    try {
      if (raw is! Map || raw['v'] != version) return null;
      final kind = switch (raw['kind']) {
        'note' => PageKind.note,
        'meeting' => PageKind.meeting,
        _ => null,
      };
      final id = raw['id'];
      final update = raw['update'];
      final title = raw['title'];
      final sender = raw['sender'];
      final updatedAt = DateTime.tryParse('${raw['updatedAt']}');
      final blocks = raw['blocks'];
      final pictures = raw['pictures'];
      if (kind == null ||
          id is! String ||
          !pageIdPattern.hasMatch(id) ||
          update is! int ||
          update < 0 ||
          !_text(title, PageLimits.title) ||
          (sender != null && !_text(sender, PageLimits.name)) ||
          updatedAt == null ||
          blocks is! List ||
          blocks.length > PageLimits.blocks ||
          pictures is! List ||
          pictures.length > PageLimits.pictures) {
        return null;
      }
      final meeting = raw['meeting'] == null
          ? null
          : PageMeeting.fromJson(raw['meeting']);
      if ((kind == PageKind.meeting) != (meeting != null)) return null;
      final readPictures = [for (final p in pictures) PagePicture.fromJson(p)];
      final readBlocks = [for (final b in blocks) PageBlock.fromJson(b)];
      if (readPictures.contains(null) || readBlocks.contains(null)) {
        return null;
      }
      final page = PageDocument(
        id: id,
        update: update,
        kind: kind,
        title: title as String,
        sender: sender as String?,
        updatedAt: updatedAt,
        meeting: meeting,
        blocks: readBlocks.cast(),
        pictures: readPictures.cast(),
      );
      final named = page.blocks.whereType<PagePictureBlock>();
      if (named.any((block) => block.n >= page.pictures.length)) return null;
      return page;
    } catch (_) {
      return null;
    }
  }
}

enum PageKind { note, meeting }

/// The page's id: 16 random bytes, base64url, made by the server.
final pageIdPattern = RegExp(r'^[A-Za-z0-9_-]{22}$');

/// An instant as the contract writes it: UTC, with milliseconds.
String pageInstant(DateTime at) => at.toUtc().toIso8601String();

/// A day as the contract writes it: YYYY-MM-DD.
String pageDay(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// Every limit the contract holds a page to (pages.ts).
abstract final class PageLimits {
  static const int title = 300;
  static const int name = 100;
  static const int text = 20000;
  static const int link = 2000;
  static const int blocks = 5000;
  static const int runs = 500;
  static const int depth = 6;
  static const int columns = 20;
  static const int rows = 500;
  static const int cell = 2000;
  static const int people = 100;
  static const int items = 500;
  static const int turns = 5000;
  static const int pictures = 20;

  /// The sealed document's ciphertext, tag included.
  static const int documentBytes = 512 * 1024;

  /// One sealed picture as it is uploaded: nonce, ciphertext and tag.
  static const int pictureBytes = 1536 * 1024;

  /// The document and every picture together.
  static const int pageBytes = 15 * 1024 * 1024;
}

bool _text(Object? value, int max) => value is String && value.length <= max;

/// Cuts [text] to [max] UTF-16 units, as the contract measures, without
/// splitting a surrogate pair.
String pageCut(String text, int max) {
  if (text.length <= max) return text;
  var end = max;
  final last = text.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end--;
  return text.substring(0, end);
}

/// The schemes a link on a page may have. Anything else stays text.
bool pageLinkAllowed(String href) {
  if (href.length > PageLimits.link) return false;
  final uri = Uri.tryParse(href);
  return uri != null &&
      const {'http', 'https', 'mailto'}.contains(uri.scheme.toLowerCase());
}

/// A stretch of text with one style.
class PageRun {
  const PageRun(this.text, {this.bold = false, this.italic = false, this.href});

  final String text;
  final bool bold;
  final bool italic;
  final String? href;

  Map<String, Object?> toJson() => {
    'text': text,
    if (bold) 'bold': true,
    if (italic) 'italic': true,
    'href': ?href,
  };

  static PageRun? fromJson(Object? raw) {
    if (raw is! Map || !_text(raw['text'], PageLimits.text)) return null;
    final bold = raw['bold'] ?? false;
    final italic = raw['italic'] ?? false;
    final href = raw['href'];
    if (bold is! bool || italic is! bool) return null;
    if (href != null && (href is! String || !pageLinkAllowed(href))) {
      return null;
    }
    return PageRun(
      raw['text'] as String,
      bold: bold,
      italic: italic,
      href: href as String?,
    );
  }
}

List<PageRun>? _runs(Object? raw) {
  if (raw is! List || raw.length > PageLimits.runs) return null;
  final runs = [for (final run in raw) PageRun.fromJson(run)];
  return runs.contains(null) ? null : runs.cast();
}

int? _depth(Object? raw) =>
    raw is int && raw >= 0 && raw <= PageLimits.depth ? raw : null;

List<String>? _cells(Object? raw, int count, int max) {
  if (raw is! List || raw.length > count) return null;
  if (!raw.every((cell) => _text(cell, max))) return null;
  return raw.cast();
}

/// One block of a page, top to bottom.
sealed class PageBlock {
  const PageBlock();

  Map<String, Object?> toJson();

  static PageBlock? fromJson(Object? raw) {
    if (raw is! Map) return null;
    switch (raw['t']) {
      case 'heading':
        final level = raw['level'];
        final runs = _runs(raw['runs']);
        if (level is! int || level < 1 || level > 3 || runs == null) {
          return null;
        }
        return PageHeading(level, runs);
      case 'paragraph':
        final runs = _runs(raw['runs']);
        return runs == null ? null : PageParagraph(runs);
      case 'bullet':
        final depth = _depth(raw['depth']);
        final runs = _runs(raw['runs']);
        return depth == null || runs == null ? null : PageBullet(depth, runs);
      case 'numbered':
        final depth = _depth(raw['depth']);
        final n = raw['n'];
        final runs = _runs(raw['runs']);
        if (depth == null || n is! int || n < 0 || n > 1000000) return null;
        return runs == null ? null : PageNumbered(depth, n, runs);
      case 'check':
        final depth = _depth(raw['depth']);
        final done = raw['done'];
        final runs = _runs(raw['runs']);
        if (depth == null || done is! bool || runs == null) return null;
        return PageCheck(depth, done, runs);
      case 'quote':
        final runs = _runs(raw['runs']);
        return runs == null ? null : PageQuote(runs);
      case 'divider':
        return const PageDivider();
      case 'table':
        final header = _cells(
          raw['header'],
          PageLimits.columns,
          PageLimits.cell,
        );
        final rows = raw['rows'];
        if (header == null || rows is! List || rows.length > PageLimits.rows) {
          return null;
        }
        final read = [
          for (final row in rows)
            _cells(row, PageLimits.columns, PageLimits.cell),
        ];
        return read.contains(null) ? null : PageTable(header, read.cast());
      case 'sum':
        final line = raw['line'];
        final result = raw['result'];
        final total = raw['total'];
        if (!_text(line, PageLimits.cell) ||
            !_text(result, PageLimits.cell) ||
            total is! bool) {
          return null;
        }
        return PageSum(line as String, result as String, total: total);
      case 'picture':
        final n = raw['n'];
        final caption = raw['caption'];
        if (n is! int || n < 0 || n >= PageLimits.pictures) return null;
        if (caption != null && !_text(caption, PageLimits.cell)) return null;
        return PagePictureBlock(n, caption: caption as String?);
    }
    return null;
  }
}

class PageHeading extends PageBlock {
  const PageHeading(this.level, this.runs);
  final int level;
  final List<PageRun> runs;
  @override
  Map<String, Object?> toJson() => {
    't': 'heading',
    'level': level,
    'runs': [for (final run in runs) run.toJson()],
  };
}

class PageParagraph extends PageBlock {
  const PageParagraph(this.runs);
  final List<PageRun> runs;
  @override
  Map<String, Object?> toJson() => {
    't': 'paragraph',
    'runs': [for (final run in runs) run.toJson()],
  };
}

class PageBullet extends PageBlock {
  const PageBullet(this.depth, this.runs);
  final int depth;
  final List<PageRun> runs;
  @override
  Map<String, Object?> toJson() => {
    't': 'bullet',
    'depth': depth,
    'runs': [for (final run in runs) run.toJson()],
  };
}

class PageNumbered extends PageBlock {
  const PageNumbered(this.depth, this.n, this.runs);
  final int depth;
  final int n;
  final List<PageRun> runs;
  @override
  Map<String, Object?> toJson() => {
    't': 'numbered',
    'depth': depth,
    'n': n,
    'runs': [for (final run in runs) run.toJson()],
  };
}

class PageCheck extends PageBlock {
  const PageCheck(this.depth, this.done, this.runs);
  final int depth;
  final bool done;
  final List<PageRun> runs;
  @override
  Map<String, Object?> toJson() => {
    't': 'check',
    'depth': depth,
    'done': done,
    'runs': [for (final run in runs) run.toJson()],
  };
}

class PageQuote extends PageBlock {
  const PageQuote(this.runs);
  final List<PageRun> runs;
  @override
  Map<String, Object?> toJson() => {
    't': 'quote',
    'runs': [for (final run in runs) run.toJson()],
  };
}

class PageDivider extends PageBlock {
  const PageDivider();
  @override
  Map<String, Object?> toJson() => {'t': 'divider'};
}

class PageTable extends PageBlock {
  const PageTable(this.header, this.rows);
  final List<String> header;
  final List<List<String>> rows;
  @override
  Map<String, Object?> toJson() => {
    't': 'table',
    'header': header,
    'rows': rows,
  };
}

/// A calculator line: as written, and its result as the app showed it.
class PageSum extends PageBlock {
  const PageSum(this.line, this.result, {required this.total});
  final String line;
  final String result;
  final bool total;
  @override
  Map<String, Object?> toJson() => {
    't': 'sum',
    'line': line,
    'result': result,
    'total': total,
  };
}

/// Picture [n] of the document's pictures.
class PagePictureBlock extends PageBlock {
  const PagePictureBlock(this.n, {this.caption});
  final int n;
  final String? caption;
  @override
  Map<String, Object?> toJson() => {
    't': 'picture',
    'n': n,
    'caption': ?caption,
  };
}

/// A picture's size, and the SHA-256 of its sealed bytes, base64url. Never
/// a type: the reader shows every picture as one fixed type.
class PagePicture {
  const PagePicture({
    required this.sha256,
    required this.width,
    required this.height,
  });

  final String sha256;
  final int width;
  final int height;

  Map<String, Object?> toJson() => {
    'sha256': sha256,
    'width': width,
    'height': height,
  };

  static final _sha = RegExp(r'^[A-Za-z0-9_-]{43}$');

  static PagePicture? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final sha = raw['sha256'];
    final width = raw['width'];
    final height = raw['height'];
    if (sha is! String ||
        !_sha.hasMatch(sha) ||
        width is! int ||
        height is! int ||
        width < 1 ||
        height < 1 ||
        width > 10000 ||
        height > 10000) {
      return null;
    }
    return PagePicture(sha256: sha, width: width, height: height);
  }
}

/// A meeting's own parts. Guests by name only, never by address; what was
/// said only when the sender added it.
class PageMeeting {
  const PageMeeting({
    required this.start,
    required this.end,
    required this.people,
    required this.summary,
    required this.decisions,
    required this.todos,
    required this.said,
  });

  final DateTime start;
  final DateTime? end;
  final List<String> people;
  final List<String> summary;
  final List<String> decisions;
  final List<PageTodo> todos;
  final List<PageTurn>? said;

  Map<String, Object?> toJson() => {
    'start': pageInstant(start),
    'end': end == null ? null : pageInstant(end!),
    'people': people,
    'summary': summary,
    'decisions': decisions,
    'todos': [for (final todo in todos) todo.toJson()],
    'said': said == null ? null : [for (final turn in said!) turn.toJson()],
  };

  static PageMeeting? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final start = DateTime.tryParse('${raw['start']}');
    final endRaw = raw['end'];
    final end = endRaw == null ? null : DateTime.tryParse('$endRaw');
    final people = _cells(raw['people'], PageLimits.people, PageLimits.name);
    final summary = _cells(raw['summary'], PageLimits.items, PageLimits.text);
    final decisions = _cells(
      raw['decisions'],
      PageLimits.items,
      PageLimits.cell,
    );
    final todos = raw['todos'];
    final said = raw['said'];
    if (start == null ||
        (endRaw != null && end == null) ||
        people == null ||
        summary == null ||
        decisions == null ||
        todos is! List ||
        todos.length > PageLimits.items ||
        (said != null && (said is! List || said.length > PageLimits.turns))) {
      return null;
    }
    final readTodos = [for (final todo in todos) PageTodo.fromJson(todo)];
    final readSaid = said == null
        ? null
        : [for (final turn in said as List) PageTurn.fromJson(turn)];
    if (readTodos.contains(null) || (readSaid?.contains(null) ?? false)) {
      return null;
    }
    return PageMeeting(
      start: start,
      end: end,
      people: people,
      summary: summary,
      decisions: decisions,
      todos: readTodos.cast(),
      said: readSaid?.cast(),
    );
  }
}

/// A meeting's to-do. [who] null: not given to anyone. [sender]: the
/// sender's own, which the page offers nobody to add.
class PageTodo {
  const PageTodo({
    required this.text,
    required this.who,
    required this.sender,
    required this.due,
    required this.done,
  });

  final String text;
  final String? who;
  final bool sender;

  /// YYYY-MM-DD, or null.
  final String? due;
  final bool done;

  Map<String, Object?> toJson() => {
    'text': text,
    'who': who,
    'sender': sender,
    'due': due,
    'done': done,
  };

  static final _day = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  static PageTodo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final text = raw['text'];
    final who = raw['who'];
    final sender = raw['sender'];
    final due = raw['due'];
    final done = raw['done'];
    if (!_text(text, PageLimits.cell) ||
        (who != null && !_text(who, PageLimits.name)) ||
        sender is! bool ||
        (due != null && (due is! String || !_day.hasMatch(due))) ||
        done is! bool) {
      return null;
    }
    return PageTodo(
      text: text as String,
      who: who as String?,
      sender: sender,
      due: due as String?,
      done: done,
    );
  }
}

/// A turn of what was said: the sender's, or the others'.
class PageTurn {
  const PageTurn({required this.sender, required this.at, required this.text});

  final bool sender;
  final DateTime at;
  final String text;

  Map<String, Object?> toJson() => {
    'who': sender ? 'sender' : 'others',
    'at': pageInstant(at),
    'text': text,
  };

  static PageTurn? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final who = raw['who'];
    final at = DateTime.tryParse('${raw['at']}');
    final text = raw['text'];
    if ((who != 'sender' && who != 'others') ||
        at == null ||
        !_text(text, PageLimits.text)) {
      return null;
    }
    return PageTurn(sender: who == 'sender', at: at, text: text as String);
  }
}
