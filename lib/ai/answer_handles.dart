import '../data/note.dart';
import '../data/note_attachment.dart';
import 'kapy_attachment.dart';
import 'lookups.dart';

/// What a handle stands for, by the word its mark in a note's text starts
/// with.
enum AnswerMediaKind {
  picture('Picture'),
  drawing('Drawing'),
  video('Video'),
  recording('Recording'),
  audio('Audio'),
  file('File');

  const AnswerMediaKind(this.label);

  /// How a note's text marks it: `[Picture m3]`.
  final String label;

  /// What a file attached to a question is marked as.
  static AnswerMediaKind ofAttached(KapyAttachmentKind kind) => switch (kind) {
    KapyAttachmentKind.picture => picture,
    KapyAttachmentKind.video => video,
    KapyAttachmentKind.audio => audio,
    KapyAttachmentKind.file => file,
  };

  /// What a note's attachment is marked as; null for a meeting, which goes
  /// as its words rather than as media, one this app doesn't know, or a
  /// picture or video whose smaller copy is still being made.
  static AnswerMediaKind? ofNote(NoteAttachmentRef ref) => switch (ref) {
    NoteImageRef() when isShrinkingHash(ref.hash) => null,
    NoteImageRef() => picture,
    NoteVideoRef() when isShrinkingHash(ref.hash) => null,
    NoteVideoRef() => video,
    NoteVoiceRef() => recording,
    NoteFileRef() => file,
    NoteMeetingRef() || NoteUnknownRef() => null,
  };
}

/// One of the person's pictures, drawings, videos, recordings or files a
/// question sent: a note's, by the note and the attachment's hash, a note's
/// drawing by the note alone, or a file attached to the question by its
/// hash. [name] is a file's or an attached file's name, for its mark.
class AnswerMedia {
  const AnswerMedia.inNote(
    this.kind, {
    required String this.noteId,
    required String this.hash,
    this.name,
  });

  const AnswerMedia.drawingOf(String this.noteId)
    : kind = AnswerMediaKind.drawing,
      hash = null,
      name = null;

  const AnswerMedia.attached(this.kind, {required String this.hash, this.name})
    : noteId = null;

  final AnswerMediaKind kind;
  final String? noteId;
  final String? hash;
  final String? name;

  /// The handle an answer keeps for it on this device, which stays good
  /// after the question: `media/<noteId>/<hash>`, `drawing/<noteId>` or
  /// `file/<hash>`. It never goes to a model.
  String get kept => switch ((noteId, hash)) {
    (final note?, final hash?) => 'media/$note/$hash',
    (final note?, null) => 'drawing/$note',
    (null, final hash?) => 'file/$hash',
    (null, null) => '',
  };
}

/// A handle an answer kept on this device ([AnswerMedia.kept] or
/// `note/<noteId>`), read back. Null fields are the parts it doesn't have.
class AnswerKept {
  const AnswerKept._({this.noteId, this.hash, this.link = false});

  /// The note a picture, video, recording, file or drawing is in, or the
  /// note a link names.
  final String? noteId;

  /// A note's attachment, or a file attached to a question.
  final String? hash;

  /// Whether it is a link to the note [noteId].
  final bool link;

  bool get drawing => !link && hash == null;
  bool get attached => noteId == null;

  /// [handle], what follows `kapy:`, when it is one an answer keeps; null
  /// for anything else, such as a question's own `m3`.
  static AnswerKept? parse(String handle) {
    final match = _kept.firstMatch(handle);
    if (match == null) return null;
    return switch (match[1]) {
      'note' when match[3] == null => AnswerKept._(
        noteId: match[2],
        link: true,
      ),
      'drawing' when match[3] == null => AnswerKept._(noteId: match[2]),
      'file' when match[3] == null => AnswerKept._(hash: match[2]),
      'media' when match[3] != null => AnswerKept._(
        noteId: match[2],
        hash: match[3],
      ),
      _ => null,
    };
  }

  static final _kept = RegExp(
    r'^(note|drawing|file|media)/([A-Za-z0-9_-]+)(?:/([A-Za-z0-9_-]+))?$',
  );

  /// The media it names, when it names media, for [AnswerHandles] to find
  /// again.
  String? get media => link
      ? null
      : switch ((noteId, hash)) {
          (final note?, final hash?) => 'media/$note/$hash',
          (final note?, null) => 'drawing/$note',
          (null, final hash?) => 'file/$hash',
          (null, null) => null,
        };
}

/// A video, recording or file an answer shows by the handle it kept, found
/// again on this device: a note's own, with the note, or one attached to a
/// question.
sealed class AnswerMediaShown {
  const AnswerMediaShown();
}

/// A note's video, recording or file, while Kapy AI may read the note.
final class AnswerNoteMedia extends AnswerMediaShown {
  const AnswerNoteMedia({
    required this.noteId,
    required this.noteTitle,
    required this.ref,
  });

  final String noteId;

  /// What the note is called now, for the line under it.
  final String noteTitle;

  /// A [NoteVideoRef], [NoteVoiceRef] or [NoteFileRef].
  final NoteAttachmentRef ref;
}

/// A video, audio file or file attached to a question in this app.
final class AnswerAttachedMedia extends AnswerMediaShown {
  const AnswerAttachedMedia(this.file);
  final KapyAttachment file;
}

/// The short handles one question gives the model for the person's own
/// things, kept beside its [KapyLookups]: `m1`, `m2` … for each picture,
/// drawing, video, recording and file in the notes it sends and attached to
/// it, and `n1`, `n2` … for each note it sends, so a rich answer
/// (`AiAnswerRequest.rich`) can show one with `![words](kapy:m3)` and link
/// to one with `[words](kapy:n2)`.
///
/// They mean something for this question alone. [kept] turns them into the
/// handles an answer keeps on this device ([AnswerMedia.kept]), and
/// [forModel] turns those back into the next question's, or into words: a
/// note's id never goes to a model.
class AnswerHandles {
  AnswerHandles();

  /// The question's lookups, once it has them: a note's ref is then theirs,
  /// so it is the same in every round. Set before the first ref is given.
  KapyLookups? lookups;

  final Map<String, AnswerMedia> _media = {};
  final Map<String, String> _handleOf = {};
  final Map<String, String> _refOf = {};
  final Map<String, String> _idOf = {};

  /// [media]'s handle for this question, the same each time.
  String handleOf(AnswerMedia media) => _handleOf[media.kept] ??= () {
    final handle = 'm${_media.length + 1}';
    _media[handle] = media;
    return handle;
  }();

  /// What [handle] stands for, when this question gave it.
  AnswerMedia? mediaOf(String handle) => _media[handle];

  /// [noteId]'s ref for this question, the same each time and in every
  /// round of its lookups.
  String refOf(String noteId) {
    if (lookups case final lookups?) return lookups.refOf(noteId);
    return _refOf[noteId] ??= () {
      final ref = 'n${_refOf.length + 1}';
      _idOf[ref] = noteId;
      return ref;
    }();
  }

  /// The note [ref] stands for, when this question gave it.
  String? noteOf(String ref) => lookups?.noteOf(ref) ?? _idOf[ref];

  /// [media]'s mark in the text the model reads: `[Picture m3]`,
  /// `[File m7 "lease.pdf"]`, with [more] before its closing bracket, such
  /// as `, what's said`.
  String mark(AnswerMedia media, {String more = ''}) {
    final name = media.name?.replaceAll('"', "'");
    return '[${media.kind.label} ${handleOf(media)}'
        '${name == null ? '' : ' "$name"'}$more]';
  }

  /// [text], what a question reads of [note] (its [Note.readText], perhaps
  /// cut short), with each of the note's pictures, videos, recordings and
  /// files marked where it sits ([mark]), and its drawing's mark first. At
  /// most [most] characters, never ending inside a mark. [text] as it was
  /// when it isn't what the note reads, as for several notes read as one.
  String marked(Note note, String text, {required int most}) {
    final at = {for (final ref in note.attachments) ref.offset: ref};
    final drawing = note.drawing;
    final read = text.split('\n');
    final out = <String>[
      if (drawing != null && !drawing.isEmpty)
        mark(AnswerMedia.drawingOf(note.id)),
    ];
    var next = 0;
    var start = 0;
    var cut = false;
    for (final line in note.body.split('\n')) {
      final from = start;
      start += line.length + 1;
      final bare = line.replaceAll(NoteAttachmentRef.placeholder, '').trim();
      final written = StringBuffer();
      var marks = 0;
      for (var i = 0; i < line.length; i++) {
        final unit = line.codeUnitAt(i);
        final ref = unit == 0xFFFC ? at[from + i] : null;
        final kind = ref == null ? null : AnswerMediaKind.ofNote(ref);
        if (ref == null || kind == null) {
          if (unit != 0xFFFC) written.writeCharCode(unit);
          continue;
        }
        final media = AnswerMedia.inNote(
          kind,
          noteId: note.id,
          hash: ref.hash,
          name: ref is NoteFileRef ? ref.name : null,
        );
        final before = written.toString();
        final after = i + 1 < line.length ? line[i + 1] : ' ';
        written
          ..write(before.isEmpty || _spaced.hasMatch(before) ? '' : ' ')
          ..write(mark(media))
          ..write(_space.hasMatch(after) ? '' : ' ');
        marks++;
      }
      final shown = written.toString().trim();
      if (bare.isEmpty) {
        if (marks > 0) out.add(shown);
        continue;
      }
      if (next >= read.length) {
        cut = true;
        break;
      }
      final given = read[next];
      if (given == bare || given.startsWith('$bare → ')) {
        out.add('$shown${given.substring(bare.length)}');
        next++;
      } else if (next == read.length - 1 && bare.startsWith(given)) {
        out.add(given);
        next++;
        cut = true;
        break;
      } else {
        return text;
      }
    }
    if (!cut) out.addAll(read.skip(next));
    final all = out.join('\n');
    if (all.length <= most) return all;
    return all.substring(0, most).replaceFirst(_halfMark, '');
  }

  /// [answer], as the model wrote it for this question, as it is kept: each
  /// picture this question gave a handle for as its [AnswerMedia.kept]
  /// handle, each link to a note it gave a ref for as `kapy:note/<noteId>`,
  /// and any other `kapy:` picture or link as its words. A handle or ref
  /// only mentioned in passing, "(m1)", goes.
  String kept(String answer) => answer
      .replaceAllMapped(_pointed, (match) {
        final words = match[2]!;
        final target = match[3]!;
        if (match[1] == '!') {
          final media = _media[target];
          return media == null ? words : '![$words](kapy:${media.kept})';
        }
        final noteId = _ref.hasMatch(target) ? noteOf(target) : null;
        return noteId == null || words.trim().isEmpty
            ? words
            : '[$words](kapy:note/$noteId)';
      })
      .replaceAllMapped(_mentioned, (match) {
        final handle = match[1] ?? match[2] ?? match[3]!;
        final given = _ref.hasMatch(handle)
            ? noteOf(handle) != null
            : _media.containsKey(handle);
        return given ? '' : match[0]!;
      });

  /// [text], from the chat so far, as it goes to a model with this
  /// question: a picture an earlier answer showed by its kept handle as this
  /// question's handle when the question sent it again, and otherwise as its
  /// words, `[picture: receipt]`; a link to a note as this question's ref
  /// when it sent that note again ([notes]), and otherwise as its words.
  /// [kindOf] says what a note's attachment is, for those words.
  ///
  /// Nothing that names a note or a file on this device goes, not even cut
  /// short: a model never learns a note's id. Without [handles], as for this
  /// device's model or a change, each is its words.
  static String forModel(
    String text, {
    AnswerHandles? handles,
    Set<String> notes = const {},
    AnswerMediaKind? Function(String noteId, String hash)? kindOf,
  }) => text.replaceAllMapped(_anyKapy, (match) {
    final target = match[3];
    if (target == null) return '';
    final words = match[2]!;
    final kept = AnswerKept.parse(target);
    if (match[1] == '!') {
      final handle = kept?.media == null
          ? null
          : handles?._handleOf[kept!.media];
      if (handle != null) return '![$words](kapy:$handle)';
      final kind = switch (kept) {
        AnswerKept(link: false, drawing: true) => AnswerMediaKind.drawing,
        AnswerKept(link: false, attached: true) => AnswerMediaKind.file,
        AnswerKept(link: false, :final noteId?, :final hash?) =>
          kindOf?.call(noteId, hash) ?? AnswerMediaKind.picture,
        _ => AnswerMediaKind.picture,
      };
      final said = words.trim();
      return said.isEmpty ? '[${kind.name}]' : '[${kind.name}: $said]';
    }
    final noteId = kept?.link ?? false ? kept!.noteId : null;
    if (handles != null && noteId != null && notes.contains(noteId)) {
      return '[$words](kapy:${handles.refOf(noteId)})';
    }
    return words;
  });

  /// [text], an answer kept on this device, as it goes anywhere but the
  /// answer itself, copied or into a note: each of the person's pictures and
  /// each link to a note as its words, so no note's id is written where a
  /// note, and through it a model, could read it.
  static String words(String text) =>
      text.replaceAllMapped(_anyKapy, (match) => match[2]?.trim() ?? '');

  static final _space = RegExp(r'\s');
  static final _spaced = RegExp(r'\s$');
  static final _ref = RegExp(r'^n\d+$');

  /// A mark cut short at the end of a note's text.
  static final _halfMark = RegExp(
    r'\[(?:Picture|Drawing|Video|Recording|Audio|File) [^\]\n]*$',
  );

  /// A picture or a link to a `kapy:` handle: `!` for a picture (1), its
  /// words (2) and the handle (3).
  static final _pointed = RegExp(r'(!?)\[([^\]\n]*)\]\(\s*kapy:([^)\s]*)\s*\)');

  /// A handle the model named without showing it: "(m1)", "(kapy:m1)", or
  /// a note's mark copied out, "[Picture m3]".
  static final _mentioned = RegExp(
    r'[ \t]*\((?:kapy:)?([mn]\d+)\)'
    r'|[ \t]*\[(?:Picture|Drawing|Video|Recording|Audio|File) (m\d+)(?: "[^"\n]*")?\]'
    r'|kapy:([mn]\d+)\b',
  );

  /// [_pointed], or any other `kapy:` address standing alone.
  static final _anyKapy = RegExp(
    r'(!?)\[([^\]\n]*)\]\(\s*kapy:([^)\s]*)\s*\)|kapy:[^\s)\]]*[^\s)\].,;:!?]',
  );
}
