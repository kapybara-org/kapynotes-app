import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../data/note_attachment.dart';
import '../data/note_days.dart';
import '../meetings/meeting_words.dart' show meetingYou;
import '../print/note_print.dart';
import 'page_document.dart';

/// Which of a meeting's parts go on its page: the summary, the decisions and
/// the to-dos by person to start with; what was said only when the sender
/// adds it. The sound has no switch at all: it never goes.
class MeetingParts {
  const MeetingParts({
    this.summary = true,
    this.decisions = true,
    this.todos = true,
    this.said = false,
  });

  final bool summary;
  final bool decisions;
  final bool todos;
  final bool said;

  MeetingParts copyWith({
    bool? summary,
    bool? decisions,
    bool? todos,
    bool? said,
  }) => MeetingParts(
    summary: summary ?? this.summary,
    decisions: decisions ?? this.decisions,
    todos: todos ?? this.todos,
    said: said ?? this.said,
  );

  @override
  bool operator ==(Object other) =>
      other is MeetingParts &&
      other.summary == summary &&
      other.decisions == decisions &&
      other.todos == todos &&
      other.said == said;

  @override
  int get hashCode => Object.hash(summary, decisions, todos, said);
}

/// A meeting as its page tells it: the call itself, and what it came to.
class MeetingPageSource {
  const MeetingPageSource({
    required this.record,
    required this.event,
    required this.parts,
  });

  final NoteMeetingRef record;

  /// The calendar event the note is for, when it has one: its guests' names.
  final NoteMeeting? event;
  final MeetingParts parts;
}

/// A page before it is sealed: the document with its pictures still to be
/// sealed and named, and whether anything stayed in the note.
class PageDraft {
  const PageDraft({
    required this.document,
    required this.pictures,
    required this.leftOut,
  });

  /// With no pictures named yet: sealing names them.
  final PageDocument document;

  /// Each picture as it goes on the page: smaller, a JPEG, no location or
  /// camera data. In the order the document's picture blocks name them.
  final List<PagePictureBytes> pictures;

  /// What stays in the note, which Share says under the link.
  final PageLeftOut leftOut;
}

/// What of a note stays out of its page: pictures past the limit or that
/// this device can't read, videos, files and recordings.
class PageLeftOut {
  const PageLeftOut({
    this.pictures = 0,
    this.picturesIn = 0,
    this.videos = false,
    this.files = false,
    this.recordings = false,
  });

  /// Before the pictures are read: every one past the limit stays out, and
  /// the rest are taken to go on.
  factory PageLeftOut.of(NotePrint print) {
    var pictures = 0;
    var videos = false;
    var files = false;
    var recordings = false;
    for (final block in print.blocks) {
      switch (block) {
        case PrintImage() || PrintDrawing():
          pictures++;
        case PrintAttachment(:final kind):
          switch (kind) {
            case PrintAttachmentKind.video:
              videos = true;
            case PrintAttachmentKind.file:
              files = true;
            case PrintAttachmentKind.recording:
              recordings = true;
          }
        case PrintLine() ||
            PrintTable() ||
            PrintCode() ||
            PrintRule() ||
            PrintFormula():
          break;
      }
    }
    final kept = pictures.clamp(0, PageLimits.pictures);
    return PageLeftOut(
      pictures: pictures - kept,
      picturesIn: kept,
      videos: videos,
      files: files,
      recordings: recordings,
    );
  }

  static const none = PageLeftOut();

  /// Pictures that stay out, and pictures that go on.
  final int pictures;
  final int picturesIn;
  final bool videos;
  final bool files;
  final bool recordings;

  /// The one sentence under the link (words.md §2), naming only what stays
  /// out, in the order pictures, videos, files, recordings. Null when
  /// everything goes on.
  String? get line {
    final picture = pictures == 0
        ? null
        : pictures + picturesIn == 1
        ? 'the picture'
        : pictures == 1
        ? 'one picture'
        : picturesIn > 0
        ? 'some pictures'
        : 'pictures';
    final kinds = [
      ?picture,
      if (videos) 'videos',
      if (files) 'files',
      if (recordings) 'recordings',
    ];
    if (kinds.isEmpty) return null;
    final list = kinds.length == 1
        ? kinds.single
        : '${kinds.take(kinds.length - 1).join(', ')} and ${kinds.last}';
    final one = kinds.length == 1 && pictures == 1;
    return '${list[0].toUpperCase()}${list.substring(1)} '
        '${one ? 'stays' : 'stay'} in the note.';
  }
}

class PagePictureBytes {
  const PagePictureBytes(this.bytes, this.width, this.height);

  final Uint8List bytes;
  final int width;
  final int height;
}

/// Writes [print], the note as the app reads it, as a page document.
///
/// A plain note is its whole text; a meeting is its meeting's parts that the
/// sender chose, and in this version not the lines typed into it. Pictures
/// are read through [bytesOf] and made smaller here; a drawing comes as the
/// picture [drawing] makes of it. Videos, files and recordings never go.
Future<PageDraft> buildPageDraft({
  required NotePrint print,
  required String id,
  required int update,
  required String? sender,
  required DateTime now,
  required Future<Uint8List?> Function(String hash) bytesOf,
  Future<Uint8List?> Function()? drawing,
  MeetingPageSource? meeting,
  bool Function(String taskId)? taskDone,
}) async {
  final title = pageCut(print.titleText, PageLimits.title);
  if (meeting != null) {
    return PageDraft(
      document: PageDocument(
        id: id,
        update: update,
        kind: PageKind.meeting,
        title: title,
        sender: sender == null ? null : pageCut(sender, PageLimits.name),
        updatedAt: now,
        meeting: _meeting(meeting, sender: sender, taskDone: taskDone),
        blocks: const [],
        pictures: const [],
      ),
      pictures: const [],
      leftOut: PageLeftOut.none,
    );
  }
  final blocks = <PageBlock>[];
  final pictures = <PagePictureBytes>[];
  var picturesOut = 0;
  var videos = false;
  var files = false;
  var recordings = false;
  Future<void> picture(Future<Uint8List?> Function() bytes) async {
    if (pictures.length >= PageLimits.pictures) {
      picturesOut++;
      return;
    }
    final read = await bytes();
    final made = read == null ? null : await compute(preparePagePicture, read);
    if (made == null) {
      picturesOut++;
      return;
    }
    blocks.add(PagePictureBlock(pictures.length));
    pictures.add(made);
  }

  for (final block in print.blocks) {
    if (blocks.length >= PageLimits.blocks) break;
    switch (block) {
      case PrintLine():
        blocks.add(_line(block));
      case PrintTable(:final rows):
        if (rows.isEmpty) continue;
        String cell(List<PrintRun> runs) =>
            pageCut(runs.map((run) => run.text).join(), PageLimits.cell);
        List<String> row(List<List<PrintRun>> cells) => [
          for (final cells in cells.take(PageLimits.columns)) cell(cells),
        ];
        blocks.add(
          PageTable(row(rows.first), [
            for (final rest in rows.skip(1).take(PageLimits.rows)) row(rest),
          ]),
        );
      case PrintCode(:final lines):
        for (final line in lines) {
          blocks.add(PageParagraph([_run(line)]));
        }
      case PrintRule():
        blocks.add(const PageDivider());
      case PrintFormula(:final tex):
        blocks.add(PageParagraph([_run(tex)]));
      case PrintImage(:final image):
        await picture(() => bytesOf(image.hash));
      case PrintDrawing():
        await picture(drawing ?? () async => null);
      case PrintAttachment(:final kind):
        switch (kind) {
          case PrintAttachmentKind.video:
            videos = true;
          case PrintAttachmentKind.file:
            files = true;
          case PrintAttachmentKind.recording:
            recordings = true;
        }
    }
  }
  return PageDraft(
    document: PageDocument(
      id: id,
      update: update,
      kind: PageKind.note,
      title: title,
      sender: sender == null ? null : pageCut(sender, PageLimits.name),
      updatedAt: now,
      meeting: null,
      blocks: blocks,
      pictures: const [],
    ),
    pictures: pictures,
    leftOut: PageLeftOut(
      pictures: picturesOut,
      picturesIn: pictures.length,
      videos: videos,
      files: files,
      recordings: recordings,
    ),
  );
}

PageRun _run(String text) => PageRun(pageCut(text, PageLimits.text));

/// A line's words and styles. A link goes live only when it is http, https
/// or mailto; any other stays its words.
List<PageRun> _runs(List<PrintRun> runs) => [
  for (final run in runs.take(PageLimits.runs))
    if (run.text.isNotEmpty)
      PageRun(
        pageCut(run.text, PageLimits.text),
        bold: run.bold,
        italic: run.italic,
        href: switch (run.address) {
          final href? when pageLinkAllowed(href) => href,
          _ => null,
        },
      ),
];

PageBlock _line(PrintLine line) {
  final runs = _runs(line.runs);
  final depth = math.min(line.depth, PageLimits.depth);
  if (line.result case final result? when result.text.isNotEmpty) {
    return PageSum(
      pageCut(line.runs.map((run) => run.text).join(), PageLimits.cell),
      pageCut(result.text, PageLimits.cell),
      total: result.isTotal,
    );
  }
  if (line.kind == PrintLineKind.heading) {
    return PageHeading(line.level.clamp(1, 3), runs);
  }
  return switch (line.marker) {
    PrintBullet() => PageBullet(depth, runs),
    PrintNumber(:final label) => PageNumbered(
      depth,
      math.min(int.tryParse(label.replaceAll(RegExp(r'\D'), '')) ?? 1, 1000000),
      runs,
    ),
    PrintCheckbox(:final checked) => PageCheck(depth, checked, runs),
    null when line.quote > 0 => PageQuote(runs),
    null => PageParagraph(runs),
  };
}

PageMeeting _meeting(
  MeetingPageSource source, {
  required String? sender,
  required bool Function(String taskId)? taskDone,
}) {
  final record = source.record;
  final outline = record.outline;
  final parts = source.parts;
  final event = source.event;
  final start = DateTime.fromMillisecondsSinceEpoch(
    event?.start ?? record.startedAt,
    isUtc: true,
  );
  final end = event != null
      ? DateTime.fromMillisecondsSinceEpoch(event.end, isUtc: true)
      : record.durationMs > 0
      ? DateTime.fromMillisecondsSinceEpoch(
          record.startedAt + record.durationMs,
          isUtc: true,
        )
      : null;
  final me = sender == null ? null : _firstName(sender);
  final said = parts.said ? record.transcript?.segments : null;
  return PageMeeting(
    start: start,
    end: end,
    people: [
      for (final person in (event?.people ?? const []).take(PageLimits.people))
        if (person.name.trim().isNotEmpty)
          pageCut(person.name.trim(), PageLimits.name),
    ],
    summary: !parts.summary || outline == null
        ? const []
        : [
            for (final paragraph in outline.summary.split(RegExp(r'\n\s*\n')))
              if (paragraph.trim().isNotEmpty)
                pageCut(paragraph.trim(), PageLimits.text),
          ],
    decisions: !parts.decisions || outline == null
        ? const []
        : [
            for (final decision in outline.decisions)
              pageCut(decision.t, PageLimits.cell),
          ],
    todos: !parts.todos || outline == null
        ? const []
        : [
            for (final todo in outline.todos)
              PageTodo(
                text: pageCut(todo.t, PageLimits.cell),
                who: todo.who == 'You'
                    ? me
                    : todo.who == null
                    ? null
                    : pageCut(todo.who!, PageLimits.name),
                sender: todo.who == 'You',
                due: todo.due,
                done:
                    todo.task != null && (taskDone?.call(todo.task!) ?? false),
              ),
          ],
    said: said == null
        ? null
        : [
            for (final segment in said.take(PageLimits.turns))
              if (segment.t.trim().isNotEmpty)
                PageTurn(
                  sender: segment.speaker == meetingYou,
                  at: DateTime.fromMillisecondsSinceEpoch(
                    record.startedAt + segment.s,
                    isUtc: true,
                  ),
                  text: pageCut(segment.t.trim(), PageLimits.text),
                ),
          ],
  );
}

String _firstName(String name) {
  final first = name.trim().split(RegExp(r'\s+')).first;
  return pageCut(first.isEmpty ? name.trim() : first, PageLimits.name);
}

/// The longest side of a page's picture.
const int pagePictureSide = 1600;

/// A picture as it goes on a page: at most [pagePictureSide] on its longest
/// side, a JPEG at 80, on white where it was see-through. Drawing it again
/// leaves its location and camera data behind. Null when it isn't a picture
/// this can read. Runs off the main isolate.
PagePictureBytes? preparePagePicture(Uint8List bytes) {
  final img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } on Object {
    // A decoder that trips over bytes it half recognises: not a picture.
    return null;
  }
  if (decoded == null) return null;
  final longest = math.max(decoded.width, decoded.height);
  var working = decoded;
  if (longest > pagePictureSide) {
    final scale = pagePictureSide / longest;
    working = img.copyResize(
      decoded,
      width: math.max(1, (decoded.width * scale).round()),
      height: math.max(1, (decoded.height * scale).round()),
      interpolation: img.Interpolation.cubic,
    );
  }
  final flat = img.Image(
    width: working.width,
    height: working.height,
    numChannels: 3,
  );
  img.fill(flat, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(flat, working);
  return PagePictureBytes(
    img.encodeJpg(flat, quality: 80),
    flat.width,
    flat.height,
  );
}
