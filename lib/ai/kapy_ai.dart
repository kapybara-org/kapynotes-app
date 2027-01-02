import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart';

import '../calc/engine.dart';
import '../data/note_attachment.dart';
import '../recaps/recap_period.dart';
import 'answer_engine.dart';
import 'answer_handles.dart';
import 'meeting_brief.dart';
import 'answer_markdown.dart';
import 'kapy_attachment.dart';
import 'kapy_actions.dart';
import 'kapy_memory.dart';
import 'period_scope.dart';
import 'posts.dart';
import 'talk/kapy_talk.dart';
import 'talk/talk_audio.dart';
import 'talk/talk_hearing.dart';
import 'talk/talk_protocol.dart';
import 'talk/talk_socket.dart';
import 'task_note.dart';

export 'kapy_attachment.dart'
    show KapyAttachBatch, KapyAttachment, KapyAttachmentKind;

/// The shared contract between Kapy AI's engine (lib/ai/) and its UI
/// (lib/ui/kapy_ai/). The engine implements [KapyAi]; the UI only reads
/// these types and calls these members.

/// The whole of Kapy AI. On in every build packaging/release.sh and the
/// Windows CI and release jobs make, from 1.35.0, via KAPYNOTES_KAPY_AI.
/// Off in a local debug build and in tests unless they set it, so the suite
/// can still cover a build that does not ship it. When it is off there is
/// no toolbar button, no Cmd-J, no Settings group and no Cmd-K row.
bool kapyAiAvailable = const bool.fromEnvironment('KAPYNOTES_KAPY_AI');

/// One switch per local tool, so either can be turned off in one line if its
/// maker's rules change. Both run only the person's own signed-in CLI.
const bool claudeCodeAvailable = true;
const bool codexAvailable = true;

/// Where an answer is made.
enum KapyModelKind { device, cloud, codex, claudeCode, openRouter }

/// One row of the model picker, and the model a chat answers with.
@immutable
class KapyModel {
  const KapyModel({required this.kind, required this.id, required this.label});

  /// The one Kapy AI Cloud row. It never names the model behind it.
  static const KapyModel cloud = KapyModel(
    kind: KapyModelKind.cloud,
    id: 'cloud',
    label: 'Kapy AI Cloud',
  );

  /// The device's own translator: what a translation made on this device
  /// keeps as its model. Never offered in the picker and never asked a
  /// question, so no answer engine is behind it.
  static const KapyModel translator = KapyModel(
    kind: KapyModelKind.device,
    id: 'translator',
    label: 'Translator on this device',
  );

  final KapyModelKind kind;

  /// Stable across launches: 'apple', 'gemma', 'cloud', or the account's own
  /// model id ('gpt-5.5', 'sonnet', 'google/gemini-3.8-flash').
  final String id;

  /// Stored with the chat. The picker shows [plainLabel], never this, so a
  /// name saved by an older build does not reach the screen.
  final String label;

  /// [plainLabel] made whole and shorter, for a composer too narrow for it,
  /// or null when it has none.
  String? get shortLabel => switch (kind) {
    KapyModelKind.cloud => 'Cloud',
    KapyModelKind.device when id != 'apple' => 'This device',
    _ => null,
  };

  /// What a person sees: the feature, not the model behind it.
  String get plainLabel => switch (kind) {
    KapyModelKind.device =>
      id == 'apple' ? 'Apple Intelligence' : 'On this device',
    KapyModelKind.cloud => 'Kapy AI Cloud',
    KapyModelKind.codex => 'Codex',
    KapyModelKind.claudeCode => switch (id) {
      'opus' => 'Claude Code, deeper',
      _ => 'Claude Code',
    },
    KapyModelKind.openRouter => switch (id) {
      'google/gemini-3.8-flash' => 'Fast',
      'openai/gpt-5.5' => 'Strong',
      'anthropic/claude-sonnet-5.5' => 'Careful',
      _ => 'Your key',
    },
  };

  /// The quiet line under an answer. [device] is the platform's word for the
  /// computer ('Mac', 'PC').
  String sourceLine(String device) => switch (kind) {
    KapyModelKind.device => 'On this device',
    KapyModelKind.cloud => 'Kapy AI Cloud',
    KapyModelKind.codex => 'Codex on this $device',
    KapyModelKind.claudeCode => 'Claude Code on this $device',
    KapyModelKind.openRouter => 'Through your key',
  };

  /// The picker's subline for the models a key offers. A name alone does not
  /// say which one to pick, so each says what it is good for. Null when the
  /// model is not one of these.
  String? get goodFor => switch (id) {
    'google/gemini-3.8-flash' => 'Quick answers and short notes',
    'openai/gpt-5.5' => 'Harder questions and planning',
    'anthropic/claude-sonnet-5.5' => 'Long writing and summaries',
    _ => null,
  };

  /// The picker's subline for an account model. The ones that don't look at
  /// pictures say so.
  String whereItRuns(String device) => switch (kind) {
    KapyModelKind.codex ||
    KapyModelKind.claudeCode => 'On this $device · words only',
    KapyModelKind.openRouter => 'Through your key',
    KapyModelKind.device => 'Answers stay on this $device · words only',
    KapyModelKind.cloud => 'Kapy AI Cloud',
  };

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'id': id,
    'label': label,
  };

  static KapyModel? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = KapyModelKind.values.asNameMap()[raw['kind']];
    final id = raw['id'];
    final label = raw['label'];
    if (kind == null || id is! String || label is! String) return null;
    return KapyModel(kind: kind, id: id, label: label);
  }

  @override
  bool operator ==(Object other) =>
      other is KapyModel && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);
}

/// The on-device model of this device.
enum DeviceModelStatus {
  /// Apple Intelligence, ready: no download and no button.
  builtIn,
  notDownloaded,
  downloading,
  ready,

  /// Apple Intelligence is on this platform but not ready, and Gemma cannot
  /// run here either. [DeviceModelState.note] says what would work.
  needsSystemFeature,

  /// This device can't run one ("This phone can't run one").
  unavailable,
}

@immutable
class DeviceModelState {
  const DeviceModelState({
    required this.status,
    this.model,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.note,
  });

  final DeviceModelStatus status;

  /// Apple Intelligence or Gemma; null when nothing here can answer.
  final KapyModel? model;

  /// Why nothing on this device can answer, when Apple Intelligence is on
  /// the platform but not ready and Gemma cannot run. Shown instead of a
  /// device row.
  final String? note;
  final int receivedBytes;
  final int totalBytes;
}

/// Kapy AI Cloud's monthly allowance. Pro only.
@immutable
class CloudUsage {
  const CloudUsage({
    required this.remaining,
    required this.limit,
    required this.resetsAt,
    this.lookups = false,
  });

  final int remaining;
  final int limit;
  final DateTime resetsAt;

  /// Whether Kapy AI Cloud looks things up on the device now. Until it says
  /// so, the app sends the latest notes when nothing matches well.
  final bool lookups;
}

/// What a question asked of Kapy AI Cloud may do about the web, from the
/// Settings switch and whether this device agreed to the notice: [off]
/// never searches, [ask] stops at the notice the first time the model would
/// search, and [on] searches when the model decides to.
enum KapyWebSearch { off, ask, on }

/// What became of the web for an answer: it [searched], or wanted to and
/// didn't because searching is switched [off] or too few [credits] were left.
enum KapyWebStatus { searched, off, credits }

/// A page a search found: its address, and its title as the search gave it.
typedef KapySource = ({String url, String title});

/// The web as an answer's line under it says it: "Searched the web for
/// “…”" with the [sources] it found, "Nothing found" when it found none, or
/// why it didn't search. Kept in the answer's record, which builds that do
/// not know it read as a plain answer.
@immutable
class KapyWeb {
  const KapyWeb({
    required this.status,
    this.words = const [],
    this.sources = const [],
  });

  final KapyWebStatus status;

  /// The search words, each searched on its own: at most two.
  final List<String> words;

  /// The pages a search found.
  final List<KapySource> sources;

  /// Search words the server may send in one question, and characters each.
  static const int wordsMax = 2;
  static const int wordsChars = 100;

  /// Words from the notes a notice names, at most.
  static const int fromNotesMax = 20;

  /// Characters of the server's mark on a notice, at most.
  static const int agreedChars = 200;

  /// Pages an answer keeps, characters of each address, and of each title
  /// kept, which is cut there.
  static const int sourcesMax = 10;
  static const int sourceChars = 2000;
  static const int titleChars = 300;

  KapyWeb withSources(List<KapySource> sources) =>
      KapyWeb(status: status, words: words, sources: sources);

  Map<String, Object?> toJson() => {
    'status': status.name,
    if (words.isNotEmpty) 'words': words,
    if (sources.isNotEmpty)
      'sources': [
        for (final source in sources)
          {'url': source.url, 'title': source.title},
      ],
  };

  /// A page as a reply gives it, when it has a web address the panel can
  /// open; its title cut to [titleChars].
  static KapySource? sourceOf(Object? raw) {
    if (raw case {'url': final String url}
        when url.length <= sourceChars &&
            (Uri.tryParse(url)?.isScheme('https') ?? false)) {
      final title = raw['title'] is String
          ? (raw['title'] as String).trim()
          : '';
      return (
        url: url,
        title: title.length <= titleChars
            ? title
            : title.substring(0, titleChars),
      );
    }
    return null;
  }

  static KapyWeb? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final status = KapyWebStatus.values.asNameMap()[raw['status']];
    if (status == null) return null;
    List<String> strings(String key, int max, int chars) => [
      for (final item in (raw[key] as List?) ?? const [])
        if (item is String && item.trim().isNotEmpty && item.length <= chars)
          item,
    ].take(max).toList();
    final words = strings('words', wordsMax, wordsChars);
    if (status == KapyWebStatus.searched && words.isEmpty) return null;
    return KapyWeb(
      status: status,
      words: words,
      sources: status == KapyWebStatus.searched
          ? [
              for (final source in (raw['sources'] as List?) ?? const [])
                ?sourceOf(source),
            ].take(sourcesMax).toList()
          : const [],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is KapyWeb && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// One search while an answer is on its way: its words, and whether it is
/// [done] ("Searched the web for …") or still running ("Searching the web
/// for …").
typedef KapySearchLine = ({String words, bool done});

/// Codex and Claude Code are desktop only; phones offer only OpenRouter.
enum KapyAccountKind { codex, claudeCode, openRouter }

/// [KapyAccountStatus.connecting] is Codex or Claude Code being looked for.
enum KapyAccountStatus { notConnected, connecting, connected, error }

/// Why Codex or Claude Code, found on this computer, cannot be used.
enum KapyToolTrouble {
  /// It ran and said nobody is signed in.
  signedOut,

  /// A newer Codex than the one the app has read.
  unsupportedVersion,

  /// It could not be started, or ended without saying anything usable.
  couldNotRun,

  /// It did not answer before the timeout.
  tooSlow,
}

@immutable
class KapyAccountState {
  const KapyAccountState({
    required this.kind,
    required this.status,
    this.models = const [],
    this.detail,
    this.enabled = true,
    this.trouble,
  });

  final KapyAccountKind kind;
  final KapyAccountStatus status;

  /// Why Codex or Claude Code is an error. Null otherwise.
  final KapyToolTrouble? trouble;

  /// The models this account offers, by name. Empty unless connected.
  final List<KapyModel> models;

  /// The key's last four characters for OpenRouter.
  final String? detail;

  /// Codex's and Claude Code's switch: whether Kapy may use it.
  final bool enabled;
}

/// A note an answer read. Opening it opens the note.
@immutable
class KapyNoteRef {
  const KapyNoteRef({
    required this.noteId,
    required this.title,
    required this.edited,
    this.media,
  });

  final String noteId;
  final String title;
  final DateTime edited;

  /// What the answer looked at beyond the note's words, or null when nothing.
  final KapyMediaRead? media;
}

/// What an @ mention points at: a note, a day's notes or a folder's.
enum KapyMentionKind { note, day, folder }

/// Something the person picked for a question to read, with @ or Add: a
/// note, every note of a day, or every note in a folder. [noteIds] are the
/// notes it meant when it was asked, read in that order.
@immutable
class KapyMention {
  const KapyMention({
    required this.kind,
    required this.id,
    required this.label,
    this.noteIds = const [],
    int? beyond,
  }) : beyond = (beyond ?? 0) < 0 ? 0 : beyond ?? 0;

  final KapyMentionKind kind;

  /// The note's or the folder's id, or the day as yyyy-mm-dd.
  final String id;

  /// What its chip says: the note's title, "Today", "3 Dec", the folder's
  /// name.
  final String label;
  final List<String> noteIds;

  /// How many more notes the day or folder held than [notesMax], which the
  /// answer counts among those it left out.
  final int beyond;

  /// The most notes one day or folder brings, so a question stays a question.
  static const int notesMax = 40;

  /// The most a question picks besides "This note".
  static const int perQuestion = 12;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'id': id,
    'label': label,
    if (noteIds.isNotEmpty) 'noteIds': noteIds,
    if (beyond > 0) 'beyond': beyond,
  };

  static KapyMention? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = KapyMentionKind.values.asNameMap()[raw['kind']];
    final id = raw['id'];
    final label = raw['label'];
    if (kind == null || id is! String || label is! String) return null;
    return KapyMention(
      kind: kind,
      id: id,
      label: label,
      noteIds: [
        for (final noteId in (raw['noteIds'] as List?) ?? const [])
          if (noteId is String) noteId,
      ].take(notesMax).toList(),
      beyond: switch (raw['beyond']) {
        final int beyond when beyond > 0 => beyond,
        _ => 0,
      },
    );
  }

  static List<KapyMention> listOf(Object? raw) => [
    for (final item in raw is List ? raw : const [])
      ?KapyMention.fromJson(item),
  ];

  @override
  bool operator ==(Object other) =>
      other is KapyMention && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);
}

/// What a picture an answer looked at was, as the model is told it.
enum KapyMediaKind { picture, drawing, video, file }

/// The pictures, drawings, videos and files of one note an answer looked at:
/// "2 pictures · a drawing · budget.pdf".
///
/// Counts, and each file by the start of its hash rather than its name, so
/// that a chat record, which never changes, holds nothing of what the note
/// says: each device names the files from its own copy of the note, and a
/// note hidden since names none.
@immutable
class KapyMediaRead {
  const KapyMediaRead({
    this.pictures = 0,
    this.drawings = 0,
    this.videos = 0,
    this.files = const [],
  });

  final int pictures;
  final int drawings;
  final int videos;

  /// [fileKey] of each file looked at, in the note's order.
  final List<String> files;

  bool get isEmpty =>
      pictures == 0 && drawings == 0 && videos == 0 && files.isEmpty;

  /// How a file is known in a record: the first 12 characters of its hash,
  /// enough to tell the files of one note apart.
  static String fileKey(String hash) =>
      hash.length <= 12 ? hash : hash.substring(0, 12);

  Map<String, Object?> toJson() => {
    if (pictures > 0) 'p': pictures,
    if (drawings > 0) 'd': drawings,
    if (videos > 0) 'v': videos,
    if (files.isNotEmpty) 'f': files,
  };

  /// Null for anything that is not a record of at least one thing.
  static KapyMediaRead? fromJson(Object? raw) {
    if (raw is! Map) return null;
    int count(Object? value) => value is int && value > 0 ? value : 0;
    final read = KapyMediaRead(
      pictures: count(raw['p']),
      drawings: count(raw['d']),
      videos: count(raw['v']),
      files: [
        for (final file in (raw['f'] is List ? raw['f'] as List : const []))
          if (file is String && file.isNotEmpty && file.length <= 12) file,
      ],
    );
    return read.isEmpty ? null : read;
  }

  @override
  bool operator ==(Object other) =>
      other is KapyMediaRead &&
      other.pictures == pictures &&
      other.drawings == drawings &&
      other.videos == videos &&
      listEquals(other.files, files);

  @override
  int get hashCode =>
      Object.hash(pictures, drawings, videos, Object.hashAll(files));
}

/// The recording a chat asks about: the note it is in and its hash. Kept in
/// the chat's sealed record, which builds that do not know it keep as is.
@immutable
class KapyRecordingRef {
  const KapyRecordingRef({required this.noteId, required this.hash});

  final String noteId;
  final String hash;

  Map<String, Object?> toJson() => {'noteId': noteId, 'hash': hash};

  static KapyRecordingRef? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final noteId = raw['noteId'];
    final hash = raw['hash'];
    if (noteId is! String || hash is! String) return null;
    return KapyRecordingRef(noteId: noteId, hash: hash);
  }

  @override
  bool operator ==(Object other) =>
      other is KapyRecordingRef && other.noteId == noteId && other.hash == hash;

  @override
  int get hashCode => Object.hash(noteId, hash);
}

/// [media] as the sources box says it: "2 pictures · a drawing · a video ·
/// budget.pdf", each file by its name in [names] (by [KapyMediaRead.fileKey])
/// and as "a file" where this device doesn't know it.
String kapyMediaLine(KapyMediaRead media, Map<String, String> names) {
  String count(int n, String one) => n == 1 ? 'a $one' : '$n ${one}s';
  final unnamed = media.files.where((key) => names[key] == null).length;
  return [
    if (media.pictures > 0)
      media.pictures == 1 ? '1 picture' : '${media.pictures} pictures',
    if (media.drawings > 0) count(media.drawings, 'drawing'),
    if (media.videos > 0) count(media.videos, 'video'),
    for (final key in media.files) ?names[key],
    if (unnamed > 0) count(unnamed, 'file'),
  ].join(' · ');
}

/// A message's left-out lines as a record holds them: strings alone, as many
/// as an answer makes and each as long as the cloud contract takes.
List<String> leftOutOf(Object? raw) => [
  if (raw is List)
    for (final line in raw.take(6))
      if (line is String && line.isNotEmpty && line.length <= 200) line,
];

enum KapyRole { user, assistant }

/// What became of an answer's change to the notes.
enum KapyActStatus {
  /// Made, and can be undone this session.
  applied,

  /// Held for the person's Apply.
  suggested,

  /// Taken back.
  undone,

  /// A suggestion the person turned down.
  dismissed,
}

/// What an answer changed, or suggests changing, in the open note and as a
/// new note: lines [added], [changed] and [removed], [tasks] added, the
/// note it made, the [lines] Show changes lists, and the pages a search
/// found ([sources]). Kept in the answer's record, which builds that do not
/// know read as a plain answer.
@immutable
class KapyAct {
  const KapyAct({
    required this.status,
    this.removesMost = false,
    this.added = 0,
    this.changed = 0,
    this.removed = 0,
    this.tasks = 0,
    this.noteId,
    this.newNoteId,
    this.taskNoteId,
    this.task,
    this.lines = const [],
    this.sources = const [],
    this.done = const [],
    this.steps = const [],
    this.refused = const [],
  });

  final KapyActStatus status;

  /// A suggestion held because it would take out most of the note, rather
  /// than because the question didn't ask for it.
  final bool removesMost;
  final int added;
  final int changed;
  final int removed;
  final int tasks;

  /// The note it changes.
  final String? noteId;

  /// The note it made.
  final String? newNoteId;

  /// The note it made from what the person sent, with [task] in it.
  final String? taskNoteId;

  /// The task in [taskNoteId], and the day it's for.
  final KapyTaskMade? task;

  /// Each line the change takes out, then each it puts in.
  final List<({bool added, String text})> lines;
  final List<String> sources;

  /// A line for each thing it did in the app beyond writing: "Pinned
  /// “Pricing”", "Set “Theme” to Dusk".
  final List<String> done;

  /// What it made ready for the person's own tap.
  final List<KapyStep> steps;

  /// Why something it was asked to do wasn't done.
  final List<String> refused;

  KapyAct copyWith({
    KapyActStatus? status,
    List<({bool added, String text})>? lines,
    List<String>? sources,
  }) => KapyAct(
    status: status ?? this.status,
    removesMost: removesMost,
    added: added,
    changed: changed,
    removed: removed,
    tasks: tasks,
    noteId: noteId,
    newNoteId: newNoteId,
    taskNoteId: taskNoteId,
    task: task,
    lines: lines ?? this.lines,
    sources: sources ?? this.sources,
    done: done,
    steps: steps,
    refused: refused,
  );

  Map<String, Object?> toJson() => {
    'status': status.name,
    if (removesMost) 'removesMost': true,
    if (added > 0) 'added': added,
    if (changed > 0) 'changed': changed,
    if (removed > 0) 'removed': removed,
    if (tasks != 0) 'tasks': tasks,
    'noteId': ?noteId,
    'newNoteId': ?newNoteId,
    'taskNoteId': ?taskNoteId,
    'task': ?task?.toJson(),
    if (lines.isNotEmpty)
      'lines': [
        for (final line in lines) '${line.added ? '+' : '-'}${line.text}',
      ],
    if (sources.isNotEmpty) 'sources': sources,
    if (done.isNotEmpty) 'done': done,
    if (steps.isNotEmpty) 'steps': [for (final step in steps) step.toJson()],
    if (refused.isNotEmpty) 'refused': refused,
  };

  static KapyAct? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final status = KapyActStatus.values.asNameMap()[raw['status']];
    if (status == null) return null;
    int count(String key) => switch (raw[key]) {
      final int value when value.abs() <= 100000 => value,
      _ => 0,
    };
    List<String> strings(String key, int max) => [
      for (final item in (raw[key] as List?) ?? const [])
        if (item is String && item.isNotEmpty && item.length <= 2000) item,
    ].take(max).toList();
    String? id(String key) => raw[key] is String ? raw[key] as String : null;
    return KapyAct(
      status: status,
      removesMost: raw['removesMost'] == true,
      added: count('added'),
      changed: count('changed'),
      removed: count('removed'),
      tasks: count('tasks'),
      noteId: id('noteId'),
      newNoteId: id('newNoteId'),
      taskNoteId: id('taskNoteId'),
      task: KapyTaskMade.fromJson(raw['task']),
      lines: [
        for (final line in strings('lines', 40))
          if (line.startsWith('+') || line.startsWith('-'))
            (added: line.startsWith('+'), text: line.substring(1)),
      ],
      sources: strings('sources', 10),
      done: strings('done', kapyActionsMax),
      steps: [
        for (final step in (raw['steps'] as List?) ?? const [])
          ?KapyStep.fromJson(step),
      ].take(kapyActionsMax).toList(),
      refused: strings('refused', kapyActionsMax + 1),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is KapyAct && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

@immutable
class KapyMessage {
  const KapyMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.at,
    this.read = const [],
    this.matching = 0,
    this.latest = 0,
    this.looked = false,
    this.model,
    this.readTo,
    this.leftOut = const [],
    this.credits,
    this.act,
    this.web,
    this.mentions = const [],
    this.attached = const [],
    this.end,
  });

  final String id;
  final KapyRole role;
  final String text;
  final DateTime at;

  /// For an answer: the notes it read ("Read 3 of the 7 matching notes").
  final List<KapyNoteRef> read;
  final int matching;

  /// For an answer: how many of [read] are the person's recent notes rather
  /// than ones that match ("Read 2 matching notes and your 6 latest").
  final int latest;

  /// For an answer: whether Kapy AI Cloud looked notes up itself, so [read]
  /// holds notes it asked for, not only ones that match ("Read 6 notes").
  final bool looked;

  /// For an answer: what wrote it, for its source line.
  final KapyModel? model;

  /// For an answer about a recording too long to read whole: how far into
  /// it the answer read ("Read the first 12 minutes of 48").
  final Duration? readTo;

  /// For an answer: what it couldn't look at, as the sources box says it
  /// ("Left out 3 pictures. Kapy AI looks at up to 8 in one answer.").
  final List<String> leftOut;

  /// For a Kapy AI Cloud answer: the credits it took, when the server said.
  final int? credits;

  /// For an answer to a question that asked for a change: what it changed.
  final KapyAct? act;

  /// For a Kapy AI Cloud answer: what it searched the web for and found, or
  /// why it didn't search when it wanted to.
  final KapyWeb? web;

  /// The pages [web] found: for a change, the ones its card lists.
  List<String> get pages => web?.sources.isNotEmpty ?? false
      ? [for (final source in web!.sources) source.url]
      : act?.sources ?? const [];

  /// For a question: what was picked for it to read, with @ or Add.
  final List<KapyMention> mentions;

  /// For a question: the files attached to it, which it reads first.
  final List<KapyAttachment> attached;

  /// For an answer that never finished: why. Null for a whole one.
  final KapyEnd? end;

  /// What it says as shown, copied and saved: an answer that never finished
  /// as Markdown that draws as finished ([finishedAnswer]). Empty when
  /// nothing of it could show.
  String get shown => end == null ? text : finishedAnswer(text);

  KapyMessage withAct(KapyAct act) => _with(text: text, act: act);

  /// The same answer with only [text] of its words, its changes kept.
  KapyMessage withText(String text) => _with(text: text, act: act);

  KapyMessage _with({required String text, required KapyAct? act}) =>
      KapyMessage(
        id: id,
        role: role,
        text: text,
        at: at,
        read: read,
        matching: matching,
        latest: latest,
        looked: looked,
        model: model,
        readTo: readTo,
        leftOut: leftOut,
        credits: credits,
        act: act,
        web: web,
        mentions: mentions,
        attached: attached,
        end: end,
      );
}

/// Why an answer stopped short: the person stopped it, or the connection or
/// the model failed partway, which offers Try again.
enum KapyEnd { stopped, cut }

@immutable
class KapyChat {
  const KapyChat({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.model,
    this.messages = const [],
    DateTime? titleAt,
    DateTime? modelAt,
    this.recording,
    this.recap,
    this.scope,
    this.talk,
  }) : titleAt = titleAt ?? createdAt,
       modelAt = modelAt ?? createdAt;

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// The pick sticks to the chat.
  final KapyModel model;
  final List<KapyMessage> messages;

  /// When the title and the model were last set, which is how two devices
  /// that changed one each both keep theirs. [updatedAt] cannot say: an
  /// answer moves it too.
  final DateTime titleAt;
  final DateTime modelAt;

  /// The recording this chat asks about, which it reads instead of the
  /// notes. Null for a chat about the notes.
  final KapyRecordingRef? recording;

  /// A recap's record (lib/recaps/recap_record.dart), as the chat record
  /// carries it. A chat with one is a recap, opened as a story and kept out
  /// of the chat list.
  final Map<String, Object?>? recap;

  /// The period this chat is about, which it reads instead of every note:
  /// its notes, tasks and voice notes, and its recap once made. Null for a
  /// chat about all the notes. Kept in the chat's sealed record, which
  /// builds that do not know it keep as is.
  final RecapPeriod? scope;

  /// When the talk with Kapy AI this chat holds began: its questions were
  /// heard and its answers spoken. Null for a typed chat. Kept in the chat's
  /// sealed record, which builds that do not know it keep as is.
  final DateTime? talk;

  /// How long the talk went on, to its last answer; null for a typed chat.
  Duration? get talked {
    final began = talk;
    if (began == null) return null;
    final last = messages.isEmpty ? began : messages.last.at;
    return last.isAfter(began) ? last.difference(began) : Duration.zero;
  }
}

/// What holds up the last question, drawn inline under it (kapy-ai-7/8).
/// Null [KapyAi.pending] with [KapyAi.answering] false means nothing does.
sealed class KapyPending {
  const KapyPending();
}

/// "Before the first answer": once per device. Go ahead · Use this device.
/// A [recording] chat's is worded for its transcript, and agreeing to it
/// covers recording chats alone; the panel's covers both.
class KapyCloudConsent extends KapyPending {
  const KapyCloudConsent({this.recording = false, this.device = true});

  final bool recording;

  /// Whether this device's model may answer instead. Not for a translation,
  /// which is only made in the cloud.
  final bool device;
}

/// "Goes to OpenAI / Anthropic / OpenRouter" (Codex / Claude Code / key):
/// once per account.
/// Go ahead · Pick another.
class KapyAccountConsent extends KapyPending {
  const KapyAccountConsent(this.account);
  final KapyAccountKind account;
}

/// Before a search Kapy AI Cloud wants to agree first: the [first] on this
/// device, or one whose [words] take words from the notes, named in
/// [fromNotes]. Search · Answer without searching, or for a question that
/// asks for a [change], Change without searching. [agreed] is the server's
/// mark, sent back with the words on Search.
class KapyWebSearchAsk extends KapyPending {
  const KapyWebSearchAsk(
    this.words, {
    this.fromNotes = const [],
    this.agreed,
    this.change = false,
    this.first = true,
  });
  final List<String> words;
  final List<String> fromNotes;
  final String? agreed;
  final bool change;
  final bool first;
}

/// Gemma picked before it is downloaded: Download 2.6 GB · Not now.
class KapyDownloadAsk extends KapyPending {
  const KapyDownloadAsk(this.totalBytes);
  final int totalBytes;
}

/// "Getting Gemma ready", with a 14 px pie. Cancel.
class KapyDownloading extends KapyPending {
  const KapyDownloading({required this.received, required this.total});
  final int received;
  final int total;
}

/// "No credits left until 1 Dec". Use the device model.
class KapyLimitReached extends KapyPending {
  const KapyLimitReached({required this.resetsAt, this.fallback});
  final DateTime resetsAt;
  final KapyModel? fallback;
}

/// "You're offline". Use the device model · Try again.
class KapyOffline extends KapyPending {
  const KapyOffline({this.fallback});
  final KapyModel? fallback;
}

/// "Can't reach Kapy AI right now": online, but the service refused, dropped
/// or was too slow. What else could answer · Try again.
class KapyUnreachable extends KapyPending {
  const KapyUnreachable({required this.model, this.fallbacks = const []});
  final KapyModel model;
  final List<KapyModel> fallbacks;
}

/// A signed-out Codex or Claude Code, or a rejected OpenRouter key.
class KapyAccountError extends KapyPending {
  const KapyAccountError({
    required this.account,
    required this.model,
    this.fallbacks = const [],
  });
  final KapyAccountKind account;
  final KapyModel model;
  final List<KapyModel> fallbacks;
}

/// Kapy AI Cloud won't answer for this person yet: Sign in when nobody is
/// signed in or the session ended, Upgrade without Pro, and Use your own
/// account either way.
class KapyCloudLocked extends KapyPending {
  const KapyCloudLocked({
    required this.signIn,
    required this.upgrade,
    this.fallbacks = const [],
  });
  final bool signIn;
  final bool upgrade;
  final List<KapyModel> fallbacks;
}

/// Anything else that stopped an answer, with the models that could answer
/// instead for the person to choose from. Try again only when [retry].
class KapyFailed extends KapyPending {
  const KapyFailed(
    this.message, {
    this.fallbacks = const [],
    this.retry = true,
  });
  final String message;
  final List<KapyModel> fallbacks;
  final bool retry;
}

/// A translation being written: the parts that have come back, stitched in
/// order, and how many there are in all. Never a whole translation: that
/// joins the chat once every part is in.
@immutable
class KapyTranslationDraft {
  const KapyTranslationDraft({
    required this.text,
    required this.done,
    required this.parts,
  });

  final String text;
  final int done;
  final int parts;
}

/// Kapy AI: chats, models, accounts and answers.
/// What Kapy AI remembered or forgot from one of the person's messages, for
/// the quiet line under it, with Undo until it is undone.
@immutable
class KapyMemoryNote {
  const KapyMemoryNote({
    this.remembered = const [],
    this.forgot = const [],
    this.undone = false,
    this.firstNoticed = false,
  });

  final List<String> remembered;
  final List<String> forgot;

  /// Whether Undo took it back, so the line says so in place of what the
  /// answer above it still claims.
  final bool undone;

  /// Whether this is the first time Kapy AI kept something on this device
  /// without being told to remember it, so a second line says where to see
  /// them all.
  final bool firstNoticed;

  KapyMemoryNote get undo =>
      KapyMemoryNote(remembered: remembered, forgot: forgot, undone: true);

  /// The second line under the first thing kept without "remember", until
  /// Undo takes it back.
  String? get hint => firstNoticed && !undone ? firstNoticedHint : null;

  /// [fact] after "Remembered:": one Kapy AI Cloud wrote to the person,
  /// "You are vegetarian", reads "you are vegetarian"; a name stays as it is.
  static String _inLine(String fact) =>
      RegExp(r"^You(r|'|’|\s)").hasMatch(fact) ? 'y${fact.substring(1)}' : fact;

  static const String firstNoticedHint =
      'Kapy AI remembers things like this by itself. See them all, or turn '
      'Memory off, in Settings\u00A0›\u00A0Kapy\u00A0AI.';

  /// "Remembered: Gunjan is my colleague", "Forgot: I live in Pune", or
  /// "Forgot 12 things"; once undone, "Not remembered" or "Still remembered".
  String get line => undone
      ? (remembered.isNotEmpty ? 'Not remembered' : 'Still remembered')
      : [
          if (remembered.isNotEmpty)
            'Remembered: ${[for (final fact in remembered) _inLine(fact)].join('; ')}',
          if (forgot.length == 1)
            'Forgot: ${forgot.single}'
          else if (forgot.isNotEmpty)
            'Forgot ${forgot.length} things',
        ].join(' · ');
}

/// A draft kept in a note ([KapyAi.saveDraftAsNote],
/// [KapyAi.addDraftToNote]): the note it went into, or why it couldn't, and
/// what takes it back, which says false once what it put there has changed:
/// a new note changed at all, or the stretch added to a note.
typedef KapyDraftKept = ({
  String? noteId,
  String? refused,
  bool Function()? undo,
});

abstract class KapyAi extends ChangeNotifier {
  /// The talk with Kapy AI going on, or ended and still shown.
  KapyTalk? get talk => null;

  /// The note the talk is about; null for all the notes.
  String? get talkNoteId => null;

  /// Whether this account may talk with Kapy, as the server last said: the
  /// Talk button shows only then.
  bool get talkOffered => false;

  /// The voice a call uses, one of [talkVoices]. Kept on the device.
  String get talkVoice => talkVoices.keys.first;
  set talkVoice(String value) {}

  TalkSensitivity get talkSensitivity => TalkSensitivity.normal;
  set talkSensitivity(TalkSensitivity value) {}

  /// Asks the server again whether this account may talk, unless it said
  /// within the last few hours: at launch and each time the app comes back.
  void checkTalk() {}

  /// Starts a talk, about the note [noteId] when the person is in one. As
  /// [opening] [TalkOpening.day], the call from the evening question: Kapy
  /// asks how the day was, reads no notes, makes nothing, and keeps no chat.
  KapyTalk? startTalk(
    TalkAudio audio, {
    String? noteId,
    TalkConnector? connect,
    TalkOpening opening = TalkOpening.ask,
  }) => null;

  /// Puts the talk away, ending it if it still goes on, and opens the chat
  /// that keeps its words.
  void closeTalk() {}

  /// Whether a talk goes on now, wherever the person is in the app.
  bool get inCall => switch (talk) {
    final talk? => talk.stopped == null,
    null => false,
  };

  /// Puts the talk away as [closeTalk] does, but leaves the chat on screen as
  /// it is: the call was ended away from its own view. The chat that keeps
  /// its words, or null when it kept none.
  String? hangUp() => null;

  /// Opens the chat that keeps the talk's words while the talk goes on.
  void openTalkChat() {}

  /// The Settings switch. Off hides the toolbar button, ⌘J does nothing and
  /// ⌘K reads "Search". Chats are kept.
  bool get enabled;
  set enabled(bool value);

  bool get isPro;

  /// What new chats start with. Pro: Kapy AI Cloud. Free: the device model.
  KapyModel get defaultModel;
  set defaultModel(KapyModel model);

  DeviceModelState get device;
  void downloadDeviceModel();
  void cancelDeviceDownload();

  /// Whether downloading the device model now would spend mobile data.
  Future<bool> deviceDownloadOnMobileData();

  /// Downloads the device model once on Wi-Fi, and drops the question
  /// waiting for it: asking again answers it.
  void downloadDeviceModelOnWifi();
  Future<void> removeDeviceModel();

  /// Null on Free, and until the server has answered once.
  CloudUsage? get cloudUsage;

  /// Whether the account has Pro through its trial, which still offers
  /// Upgrade.
  bool get onTrial => false;

  /// The days of Pro a new account starts with, said on the locked card to
  /// somebody who is not signed in; null where that isn't theirs to start,
  /// as billing decides it.
  int? get newAccountTrialDays => null;

  /// Done once Kapy AI has looked at which models this device has, which
  /// [recapHold] and [recapEngine] answer from.
  Future<void> ready() async {}

  /// What stops [model] from making a recap now: Kapy AI Cloud locked, or an
  /// account of the person's own that can't answer. Null when nothing does.
  /// Consent is never among them, because the recap drawer shows its own
  /// privacy line beside Create recap.
  KapyPending? recapHold(KapyModel model) => null;

  /// What a recap's calls go through with [model]: the same engine its
  /// answers use. Null where there is none.
  AnswerEngine? recapEngine(KapyModel model) => null;

  /// Every account offered on this platform: Codex and Claude Code on
  /// desktop only (and only while their switches are on), OpenRouter
  /// everywhere.
  List<KapyAccountState> get accounts;

  /// Whether the chats are syncing to the account's other devices right now:
  /// Pro, and signed in with sync on. False keeps them on this device.
  bool get chatsSync => false;

  /// What Kapy AI remembers, for Settings → Kapy AI → Memory. Null where
  /// nothing is kept.
  KapyMemories? get memories => null;

  /// What Kapy AI remembered or forgot from the person's message
  /// [messageId], while the app is open, for the line under it.
  KapyMemoryNote? memoryNote(String messageId) => null;

  /// Takes back [memoryNote] of [messageId]: what it remembered is forgotten
  /// and what it forgot comes back.
  void undoMemory(String messageId) {}

  /// Whether the book holds a recap, which [clearHistory] deletes with the
  /// chats although it shows in the timeline rather than the chat list.
  bool get hasRecaps => false;

  /// Newest first.
  List<KapyChat> get chats;
  KapyChat? get current;

  /// The model the composer shows: the current chat's, or [defaultModel].
  KapyModel get model;

  /// Picks a model for the current chat (or the next new one).
  void pickModel(KapyModel model);

  void newChat();
  void openChat(String id);
  void renameChat(String id, String title);
  void deleteChat(String id);
  Future<void> clearHistory();

  /// Asks [question], from all the person's notes. Hidden notes are never
  /// read.
  ///
  /// With [recording], the question is about that recording alone: it goes
  /// on the current chat when that chat is about the same recording, and
  /// starts one that is otherwise. Its answers read the recording's
  /// transcript, with times and speakers, rather than the notes.
  ///
  /// [period] is the composer's period chip: the question goes on the
  /// current chat when that chat is about the same period, or about none
  /// when [period] is null, and starts one that is otherwise. A chat about a
  /// period reads only what the period holds ([periods]).
  ///
  /// [mentions] are what was picked for it with @, Add or a drag: they are
  /// what it reads, in full when they fit.
  ///
  /// [onScreen] is the note open beside it, which nothing tags: it is read
  /// first when the question points at it or holds its words, and a change
  /// that names no other note goes to it ([retrieve]).
  ///
  /// [attached] are the files attached to it with [attachFiles] or
  /// [attachPicture], read before any note. With some, [question] may be
  /// empty.
  Future<void> ask(
    String question, {
    String? onScreen,
    KapyRecordingRef? recording,
    RecapPeriod? period,
    List<KapyMention> mentions = const [],
    List<KapyAttachment> attached = const [],
  });

  /// Keeps [files] on this device for the next question, at most [room] of
  /// them, each within what a note could hold for this person.
  Future<KapyAttachBatch> attachFiles(
    List<XFile> files, {
    int room = KapyAttachment.perQuestion,
  }) async => const KapyAttachBatch();

  /// Keeps a picture from the clipboard for the next question.
  Future<KapyAttachBatch> attachPicture(
    Uint8List bytes, {
    String name = 'Pasted picture.png',
  }) async => const KapyAttachBatch();

  /// An attachment the composer let go of before it was sent: its bytes
  /// may go.
  void letGo(KapyAttachment attachment) {}

  /// An attachment a sent question carried, back in the composer to ask
  /// again: its bytes stay while it waits there, whatever happens to the
  /// chat.
  void holdAgain(KapyAttachment attachment) {}

  /// The file holding [attachment]'s bytes, or null on a device that
  /// doesn't hold them, as on one the question synced to.
  Future<File?> attachmentFile(KapyAttachment attachment) async => null;

  /// Opens a copy of [attachment] in the app the system uses for its type,
  /// on a desktop that holds it. False when it couldn't.
  Future<bool> openAttachment(KapyAttachment attachment) async => false;

  /// [attached] as a note holds them, in the same order, their bytes copied
  /// into the notes' store, for Add to a note and New note. Throws a
  /// refusal the person can read when a file isn't on this device; empty
  /// where Kapy AI keeps no files.
  Future<List<NoteAttachmentRef>> noteMedia(
    List<KapyAttachment> attached,
  ) async => const [];

  /// Gathers what a period holds, for a chat about it. Home sets it, since
  /// it holds the notes' days, the tasks, the tags and the folders. Null
  /// reads nothing, and a chat about a period cannot be answered.
  KapyPeriodReader? periods;

  /// Where Kapy AI's actions reach the app: opening notes, days, recaps
  /// and Settings, and the steps only the person takes. Home sets it. Null
  /// offers none of those.
  KapyHost? host;

  /// Takes [step], which an answer made ready, now that the person tapped
  /// it: the app's own flow runs, with its own confirmation.
  void takeStep(KapyStep step) {
    if (host case final host?) unawaited(host.take(step));
  }

  /// What [period] holds now, for the empty chat and an answer's card.
  KapyPeriodRead? readPeriod(RecapPeriod period) => periods?.call(period);

  /// Home calls it when what a period holds changed without a note changing,
  /// as a tag or a folder does, so a period is read afresh.
  void periodsChanged() => notifyListeners();

  /// The empty chat's third suggestion when opened from [noteId], drawn from
  /// that note ("Draft the weekly report email"). Null shows only the two
  /// that fit any note.
  String? suggestionFor(String noteId) => null;

  /// [noteId]'s text as written, so a next step can tell an answer's list
  /// from the note's own lines. Empty when the note is gone.
  String noteText(String noteId) => '';

  /// What a link in [answer] may come from: the question it answered and the
  /// notes it read that are still here and not hidden. Empty makes no link
  /// live.
  String linkSources(KapyChat chat, KapyMessage answer) => '';

  /// The title now of the note an answer links to (`kapy:note/<noteId>`),
  /// while Kapy AI may still read it; null for a note this device doesn't
  /// know, deleted or hidden, whose link is then its words.
  String? linkedNote(String noteId) => null;

  /// The picture an answer shows by the handle it kept (`AnswerKept`): a
  /// note's picture or drawing, or a picture attached to a question, while
  /// Kapy AI may still read it and its bytes are on this device. Null, or a
  /// picture that comes to nothing, shows its words.
  Future<Uint8List?>? answerPicture(String handle) => null;

  /// The video, recording or file an answer shows by the handle it kept
  /// (`AnswerKept`): a note's, while Kapy AI may still read the note and the
  /// note still holds it, or one attached to a question in this app. Null
  /// for anything else, which shows its words.
  AnswerMediaShown? answerMedia(String handle) => null;

  /// What the note's own calculator shows for a sum in an answer: each line's
  /// result and the total ([answerCalcResults]). Null where there is no
  /// calculator, and the sum shows its lines as they were written.
  ({Map<int, LineResult> lines, LineResult? total})? answerCalc(
    AnswerCalc calc,
  ) => null;

  /// Where a question that asks to get ready for a meeting finds it, the
  /// last note with the same people and what's still open (F11). Set by the
  /// window that holds the calendar; null where there is none.
  KapyMeetingReader? meetings;

  /// For an answer about a meeting, the meetings, notes and tasks it may
  /// name, each a link that opens it (V10); null for any other answer, which
  /// shows the notes it read. Held in memory only: a meeting's details never
  /// leave this device.
  List<KapyLink>? linksOf(KapyMessage answer) => null;

  /// The sources box's line under each note [answer] looked at more of than
  /// its words, by note id: "2 pictures · a drawing · budget.pdf".
  Map<String, String> mediaLines(KapyMessage answer) => const {};

  /// What an answer on its way is doing, when it is more than reading the
  /// notes: "Writing it into the note…".
  String? get working => null;

  /// While an answer is on its way, each search Kapy AI Cloud runs for it,
  /// in order. Empty otherwise.
  List<KapySearchLine> get searching => const [];

  /// What Kapy AI is looking up on this device for the answer under way,
  /// such as "Looking for “lease”", until the answer starts.
  String? get looking => null;

  /// Settings › Kapy AI › Search the web, on this device. On by default;
  /// Kapy AI Cloud still asks once before the first search.
  bool get webSearch => false;
  set webSearch(bool value) {}

  /// Whether [answer]'s change can be taken back: it was made this session.
  bool canUndo(KapyMessage answer) => false;

  /// Takes back all of [answer]'s change.
  void undo(KapyMessage answer) {}

  /// Marks the task in the note [answer] made from what the person sent, so
  /// the note shows it washed when it opens.
  void markTask(KapyMessage answer) {}

  /// Answers the question held at a notice before a search without
  /// searching, this once: the next question asks again.
  Future<void> answerWithoutSearching() async {}

  /// Whether [answer]'s held suggestion can still be applied: it was made
  /// this session.
  bool canApply(KapyMessage answer) => false;

  /// Makes [answer]'s held suggestion, as one step.
  void applySuggestion(KapyMessage answer) {}

  /// Turns down [answer]'s held suggestion.
  void dismissSuggestion(KapyMessage answer) {}

  /// Whether [answer], in [chat] about a recording, read its transcript to
  /// the end. One that does not say where it stopped did only when the
  /// transcript fits what its model reads: a build older than recording
  /// chats drops that mark from an answer it sends again, after signing in.
  bool readWhole(KapyChat chat, KapyMessage answer) => answer.readTo == null;

  /// True while an answer is being written.
  bool get answering;

  /// While the current chat's answer is a translation being written in
  /// parts, the parts so far; null otherwise.
  KapyTranslationDraft? get draft => null;

  /// While an answer is being written, the chat it is for and what it says
  /// so far; null otherwise.
  ({String chatId, String text})? get streamed => null;

  /// Stop: ends the answer being written and keeps what it says so far.
  void stopAnswer() {}

  /// Lets go of the words read out of the notes' pictures, recordings and
  /// files, for when the account's data is removed from this device.
  void forgetMediaWords() {}
  KapyPending? get pending;

  /// What already stands between the chosen way to answer and an answer,
  /// before anything is asked: Kapy AI Cloud chosen without Pro. A new chat
  /// says so up front, with the ways on, rather than after a question.
  KapyCloudLocked? get lockedUpFront => null;

  /// The pending state's primary action: Go ahead (remembered), Download,
  /// Try again.
  Future<void> proceed();

  /// Use [model] for this chat and answer the held question with it. When
  /// nothing is held and the last question has its answer, [model] writes
  /// that answer again, as [tryAgain] does.
  Future<void> answerWith(KapyModel model);

  /// Whether [answer], the latest in [chat], can be written again: an answer
  /// that changed nothing, in a chat about the notes, while nothing else is
  /// being answered or held.
  bool canTryAgain(KapyChat chat, KapyMessage answer) => false;

  /// Try again: writes the latest answer again, with [model] when given,
  /// after the one there. Both stay, as versions of one answer, since a
  /// message is never taken back from the other devices; the chat so far
  /// that later questions send holds only the last.
  Future<void> tryAgain({KapyModel? model}) async {}

  /// Whether [answer] can be kept as a note of its own, by New note.
  bool canSaveAsNote(KapyMessage answer) => false;

  /// New note: makes a note of [answer], titled with the question that asked
  /// for it, and keeping only the web addresses its sources hold. The new
  /// note's id, or what stopped it being made.
  ({String? noteId, String? refused}) saveAsNote(
    KapyChat chat,
    KapyMessage answer,
  ) => (noteId: null, refused: null);

  /// Asks to change the draft [draftId] of [chat] in the person's [words],
  /// such as "shorter" or "add a column": a question like any other on that
  /// chat, counted as any is, that sends the draft's latest version with
  /// it. The draft its answer writes is the next version of the same draft.
  ///
  /// With [version], the answer holding a version other than the latest,
  /// that version is the one sent and changed.
  Future<void> askAboutDraft(
    KapyChat chat,
    String draftId,
    String words, {
    String? version,
  }) async {}

  // Posts from a day (KAP-1079)

  /// The network the next post is written for: the one written for last,
  /// LinkedIn the first time.
  PostNetwork get postNetwork => PostNetwork.linkedin;

  /// Whether a post has been asked for on this device before: until then
  /// Make a post says what one costs.
  bool get postsMade => false;

  /// Whether Make a post is offered on the note [noteId]: a day's My day
  /// with something in it, or any other note of [postNoteWords] words or
  /// more, never hidden, archived or deleted, while Kapy AI is on and there
  /// are notes to read.
  bool canMakePost(String noteId) => false;

  /// Make a post: a new chat asks for a post from the note [noteId] for
  /// [network], or [postNetwork], counted as any question is. Its answer is
  /// a draft titled “Post from Fri 8 Jan” for a day's My day and “Post from
  /// Lisbon trip”, its name's, for any other note, whose versions are networks, or on a
  /// thin note one question. The window shows the chat at once
  /// ([takePostAsked]) and the panel the draft once written
  /// ([takePostWritten]). My day's chip, Share's More and Kapy AI's
  /// suggestion come here; a post asked for in words in any chat is asked
  /// the same way, from the notes it is about.
  Future<void> makePost(String noteId, {PostNetwork? network}) async {}

  /// The next version of the post draft [draftId] of [chat], written for
  /// [network] from the same notes, counted as any question is. A network
  /// already written shows its version again instead, which costs nothing
  /// and needs no call.
  Future<void> writePostFor(
    KapyChat chat,
    String draftId,
    PostNetwork network,
  ) async {}

  /// "Another post": a new post on [chat] from the notes [draftId] came
  /// from, about the story [label] names, when every word of it is theirs.
  Future<void> makeAnotherPost(
    KapyChat chat,
    String draftId,
    String label,
  ) async {}

  /// The notes the post draft [draftId] of [chat] came from, while Kapy AI
  /// may read each; empty for any other draft, or when one is hidden or
  /// gone since.
  List<String> postSources(KapyChat chat, String draftId) => const [];

  /// Whether the post draft [draftId] of [chat] came from a day's My day,
  /// whose "Another post" is "from this day" rather than "from this note".
  bool postFromDay(KapyChat chat, String draftId) => false;

  /// Those notes' words, for the check that marks a sentence "Not in your
  /// note" and traces "Another post"; null while one can't be read.
  String? postNoteText(KapyChat chat, String draftId) => null;

  /// The chat of a post just asked for, for the window to show: once.
  ({String chatId})? takePostAsked() => null;

  /// A post just written, for the panel to open its draft: once.
  ({String chatId, String draftId})? takePostWritten() => null;

  /// Keeps [text], the person's own version of the draft [draftId] of
  /// [chat], as its next version: a question saying it was changed by hand
  /// and an answer holding the whole draft, which sync as any others. No
  /// model is asked and nothing is counted. False when [chat] holds no such
  /// draft, while an answer is being written, or when [text] is empty or
  /// the latest version as it is.
  bool saveDraftEdit(KapyChat chat, String draftId, String text) => false;

  /// Whether a draft can be kept in a note here: there are notes to keep it
  /// in.
  bool get canKeepDrafts => false;

  /// Keeps the version of the draft [draftId] that the answer [messageId]
  /// of [chat] holds as a note of its own, titled with the draft's title, as
  /// New note keeps an answer.
  KapyDraftKept saveDraftAsNote(
    KapyChat chat,
    String draftId,
    String messageId,
  ) => (noteId: null, refused: null, undo: null);

  /// Adds that version to the end of the note [noteId], as one step.
  KapyDraftKept addDraftToNote(
    KapyChat chat,
    String draftId,
    String messageId,
    String noteId,
  ) => (noteId: null, refused: null, undo: null);

  /// Cancel / Not now: drops the pending state and keeps the question.
  void dismissPending();

  /// OpenRouter: validates [key] with OpenRouter, then keeps it in the
  /// keychain. Returns false when OpenRouter rejected it.
  Future<bool> saveOpenRouterKey(String key);
  Future<void> removeOpenRouterKey();

  Future<void> checkCodex();
  void allowCodex(bool allowed);

  Future<void> checkClaudeCode();
  void allowClaudeCode(bool allowed);
}
