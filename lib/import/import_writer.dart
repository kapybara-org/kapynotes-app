import 'dart:typed_data';

import '../data/folders.dart';
import '../data/note.dart';
import '../data/note_attachment.dart';
import '../data/note_format.dart';
import '../data/notes_store.dart';
import '../data/tags.dart';
import '../images/image_ingest.dart';
import '../sync/aead.dart';
import 'import_model.dart';

/// What an import would do with one item.
enum ImportFate {
  /// Not here yet: it will be made.
  fresh,

  /// Made by an earlier import and now in Recently deleted: it goes back.
  putBack,

  /// Made by an earlier import and still here.
  alreadyHere,

  /// Made by an earlier import and deleted for good since.
  deletedSince,
}

/// What an import would do with [note], given what earlier imports left in
/// [notes]. A note whose own key never came in is here already when a note
/// one of its [ImportedNote.formerKeys] names is, and deleted since when one
/// was deleted for good; one only in Recently deleted doesn't count.
ImportFate importFateOf(
  ImportedNote note,
  NotesStore notes, {
  Set<String>? stones,
}) {
  final gone = stones ?? {for (final stone in notes.tombstones) stone.id};
  final id = notes.importedId(note.key);
  final here = notes.byId(id);
  if (here != null) {
    return here.isTrashed ? ImportFate.putBack : ImportFate.alreadyHere;
  }
  if (gone.contains(id)) return ImportFate.deletedSince;
  var former = ImportFate.fresh;
  for (final key in note.formerKeys) {
    final formerId = notes.importedId(key);
    final then = notes.byId(formerId);
    if (then != null && !then.isTrashed) return ImportFate.alreadyHere;
    if (then == null && gone.contains(formerId)) {
      former = ImportFate.deletedSince;
    }
  }
  return former;
}

class ImportPlanEntry {
  const ImportPlanEntry(this.note, this.id, this.fate);

  final ImportedNote note;
  final String id;
  final ImportFate fate;
}

/// What an import will do, worked out before any of it is done, so the
/// preview can say it.
class ImportPlan {
  const ImportPlan({
    required this.read,
    required this.entries,
    required this.rootFolder,
    required this.maxFileBytes,
    required this.noteLimit,
    required this.noteCount,
    required this.storageRoom,
    this.unfiled = 0,
  });

  /// Plans [read] against [notes]. [noteLimit] and [noteCount] are the plan's
  /// editable-note limit and how many notes count against it now, null when
  /// there is no limit. [storageRoom] is the room left in the account's
  /// storage, null when nothing is uploaded.
  factory ImportPlan.of(
    ImportRead read,
    NotesStore notes, {
    required int maxFileBytes,
    int? noteLimit,
    int noteCount = 0,
    int? storageRoom,
    FolderStore? folders,
  }) {
    final stones = {for (final stone in notes.tombstones) stone.id};
    final entries = <ImportPlanEntry>[];
    final seen = <String>{};
    for (final note in read.notes) {
      final id = notes.importedId(note.key);
      if (!seen.add(id)) continue;
      entries.add(
        ImportPlanEntry(note, id, importFateOf(note, notes, stones: stones)),
      );
    }
    final rootFolder = _rootFolder(read);
    final plan = ImportPlan(
      read: read,
      entries: entries,
      rootFolder: rootFolder,
      maxFileBytes: maxFileBytes,
      noteLimit: noteLimit,
      noteCount: noteCount,
      storageRoom: storageRoom,
    );
    if (folders == null) return plan;
    return ImportPlan(
      read: read,
      entries: entries,
      rootFolder: rootFolder,
      maxFileBytes: maxFileBytes,
      noteLimit: noteLimit,
      noteCount: noteCount,
      storageRoom: storageRoom,
      unfiled: _unfiledIn(plan.writing, rootFolder, folders),
    );
  }

  /// How many notes [_file] will leave in My notes because filing them would
  /// pass the folder cap: it plays the same layout against the room left.
  static int _unfiledIn(
    Iterable<ImportPlanEntry> writing,
    String rootFolder,
    FolderStore folders,
  ) {
    var room = folders.room;
    final layout = _layOut(writing, rootFolder, folders.tree, (_, _) {
      if (room < 1) return null;
      room--;
      return 'planned-$room';
    });
    var unfiled = 0;
    for (final MapEntry(key: folderId, value: ids) in layout.notes.entries) {
      if (folderId == null) {
        unfiled += ids.length;
        continue;
      }
      final adds = ids.where((id) => folders.tree.folderOf(id) == null).length;
      final fit = adds < room ? adds : room;
      room -= fit;
      unfiled += adds - fit;
    }
    return unfiled;
  }

  final ImportRead read;
  final List<ImportPlanEntry> entries;

  /// The folder the import lands in, such as "From Evernote".
  final String rootFolder;
  final int maxFileBytes;
  final int? noteLimit;
  final int noteCount;
  final int? storageRoom;

  /// Notes that will wait in My notes because there's no room for more
  /// folders, or for filing more notes in them.
  final int unfiled;

  Iterable<ImportPlanEntry> get writing => entries.where(
    (e) => e.fate == ImportFate.fresh || e.fate == ImportFate.putBack,
  );

  int get noteTotal => writing.length;

  int get taskTotal => writing.fold(0, (sum, e) => sum + e.note.tasks);

  /// Open tasks that will get their date as their own time.
  int get timedTaskTotal =>
      writing.fold(0, (sum, e) => sum + e.note.times.length);

  /// Open tasks with a day and no time, which get the minute an import
  /// gives them.
  int get dayOnlyTotal => writing.fold(
    0,
    (sum, e) => sum + e.note.times.where((t) => t.dayOnly).length,
  );

  /// Open tasks whose repeat stays as words, which Kapy Notes can't follow.
  int get repeatsInWords =>
      writing.fold(0, (sum, e) => sum + e.note.repeatsInWords);

  Iterable<ImportedFile> get _files => writing
      .where((e) => e.fate == ImportFate.fresh)
      .expand((e) => e.note.content.files.map((place) => place.file));

  int get fileTotal => _files.where((f) => f.size <= maxFileBytes).length;

  int get fileBytes => _files
      .where((f) => f.size <= maxFileBytes)
      .fold(0, (sum, f) => sum + f.size);

  /// Files over the size a note may hold, by name, which are left out.
  List<String> get tooBig => [
    for (final f in _files)
      if (f.size > maxFileBytes) f.name,
  ];

  int count(ImportFate fate) => entries.where((e) => e.fate == fate).length;

  /// Whether nothing would be made or put back.
  bool get nothingNew => noteTotal == 0;

  /// How many of the notes this makes would be read-only on the person's
  /// plan. Imports keep their own dates, so these are the ones that lock.
  int get readOnly {
    final limit = noteLimit;
    if (limit == null) return 0;
    final over = noteCount + noteTotal - limit;
    return over <= 0 ? 0 : (over > noteTotal ? noteTotal : over);
  }

  /// Imported pins carry over only while no limit applies: a pinned import
  /// would otherwise take an editable place from the person's own notes.
  bool get pinsCarry => noteLimit == null;

  /// Bytes that won't fit in the account's storage.
  int get storageShort {
    final room = storageRoom;
    if (room == null) return 0;
    final short = fileBytes - room;
    return short > 0 ? short : 0;
  }

  static String _rootFolder(ImportRead read) {
    if (read.app != ImportApp.other) return read.app.folderName;
    final names = read.inputNames;
    return names.length == 1 && !names.single.contains('.')
        ? 'From ${names.single}'
        : 'Imported';
  }
}

/// What an import did, kept for its Undo.
class ImportResult {
  ImportResult({required this.rootFolderId});

  final List<String> made = [];
  final List<String> putBack = [];
  final List<String> folders = [];
  final List<String> tags = [];
  final List<String> pinned = [];
  final List<String> tooBig = [];

  /// Files that couldn't be read when their note was written, by name: the
  /// note came without them.
  final List<String> unread = [];
  String? rootFolderId;
  int unfiled = 0;
  bool stopped = false;

  int get notes => made.length + putBack.length;
}

/// Writes [plan] into the stores: notes in batches, then their folders,
/// tags and pins. [stopped] is asked between notes; what is written by then
/// stays, and [ImportResult] can undo it.
Future<ImportResult> writeImport(
  ImportPlan plan, {
  required NotesStore notes,
  FolderStore? folders,
  TagStore? tags,
  void Function(int done, int total)? progress,
  bool Function()? stopped,
  int batch = 200,
}) async {
  final result = ImportResult(rootFolderId: null);
  final writing = plan.writing.toList();
  final pending = <Note>[];
  final written = <ImportPlanEntry>[];
  void flush() {
    if (pending.isEmpty) return;
    notes.importNotes(List.of(pending));
    pending.clear();
  }

  var done = 0;
  for (final entry in writing) {
    if (stopped?.call() ?? false) {
      result.stopped = true;
      break;
    }
    if (entry.fate == ImportFate.putBack) {
      notes.putBackAll([entry.id]);
      result.putBack.add(entry.id);
    } else {
      pending.add(await _noteOf(entry, plan, notes, result));
      result.made.add(entry.id);
      written.add(entry);
      if (pending.length >= batch) flush();
    }
    progress?.call(++done, writing.length);
  }
  flush();

  folders?.hold();
  tags?.hold();
  try {
    if (folders != null) _file(written, plan, folders, result);
    if (tags != null) _tag(written, tags, result);
  } finally {
    folders?.release();
    tags?.release();
  }
  if (plan.pinsCarry) {
    final pins = [
      for (final entry in written)
        if (entry.note.pinned && !entry.note.archived) entry.id,
    ];
    if (pins.isNotEmpty) {
      notes.pinAll(pins, pinned: true);
      result.pinned.addAll(pins);
    }
  }
  return result;
}

/// Takes an import back: its notes go to Recently deleted, where Put back
/// still works for 30 days, and the folders and tags it made go.
void undoImport(
  ImportResult result, {
  required NotesStore notes,
  FolderStore? folders,
  TagStore? tags,
}) {
  if (result.pinned.isNotEmpty) notes.pinAll(result.pinned, pinned: false);
  notes.trashAll([...result.made, ...result.putBack]);
  for (final id in result.tags) {
    tags?.delete(id);
  }
  for (final id in result.folders.reversed) {
    folders?.delete(id);
  }
}

Future<Note> _noteOf(
  ImportPlanEntry entry,
  ImportPlan plan,
  NotesStore notes,
  ImportResult result,
) async {
  final content = entry.note.content;
  final dropped = <int>{};
  final refs = <NoteAttachmentRef>[];
  for (final place in content.files) {
    final file = place.file;
    if (file.size > plan.maxFileBytes) {
      dropped.add(place.offset);
      result.tooBig.add(file.name);
      continue;
    }
    final Uint8List bytes;
    try {
      bytes = await file.read();
    } on Exception {
      dropped.add(place.offset);
      result.unread.add(file.name);
      continue;
    }
    if (bytes.length > plan.maxFileBytes) {
      dropped.add(place.offset);
      result.tooBig.add(file.name);
      continue;
    }
    refs.add(await _store(place.offset, file, bytes, notes));
  }

  var text = content.text;
  var formats = content.formats;
  var placed = refs;
  if (dropped.isNotEmpty) {
    int moved(int offset) =>
        offset - dropped.where((cut) => cut < offset).length;
    final out = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      if (!dropped.contains(i)) out.writeCharCode(text.codeUnitAt(i));
    }
    text = out.toString();
    formats = normalizeNoteFormats([
      for (final f in formats)
        NoteFormatRange(
          start: moved(f.start),
          end: moved(f.end),
          format: f.format,
        ),
    ], text.length);
    placed = [for (final ref in refs) ref.copyWith(offset: moved(ref.offset))];
  }

  final note = entry.note;
  return Note(
    id: entry.id,
    body: text,
    formats: formats,
    attachments: placed,
    createdAt: note.createdAt,
    updatedAt: note.updatedAt,
    archivedAt: note.archived ? note.updatedAt : null,
  );
}

Future<NoteAttachmentRef> _store(
  int offset,
  ImportedFile file,
  Uint8List bytes,
  NotesStore notes,
) async {
  if (file.isImage) {
    final image = await ingestImage(
      source: bytes,
      sourceMime: file.mime,
      store: notes.blobs,
    );
    if (image.isOk) return image.image!.ref.copyWith(offset: offset);
  }
  final dot = file.name.lastIndexOf('.');
  final hash = await notes.blobs.put(
    bytes,
    extension: dot > 0 ? file.name.substring(dot) : '',
  );
  return NoteFileRef(
    offset: offset,
    hash: hash,
    key: randomKey(),
    mime: file.mime,
    bytes: bytes.length,
    name: file.name.length > NoteFileRef.maxNameLength
        ? file.name.substring(0, NoteFileRef.maxNameLength)
        : file.name,
  );
}

/// Where [entries] go under [rootFolder]: that folder, and the folder each
/// note lands in, found by name in [tree] before [make] is asked for a new
/// one, so a second import adds to the first. Notes whose folder couldn't be
/// made are under null.
({String? root, Map<String?, List<String>> notes}) _layOut(
  Iterable<ImportPlanEntry> entries,
  String rootFolder,
  FolderTree tree,
  String? Function(String name, String? parentId) make,
) {
  final made = <(String?, String), String?>{};
  String? folderFor(String name, String? parentId) {
    final clean = name.length > folderNameMax
        ? name.substring(0, folderNameMax).trim()
        : name.trim();
    if (clean.isEmpty) return parentId;
    final lower = clean.toLowerCase();
    for (final folder in tree.childrenOf(parentId)) {
      if (folder.name.toLowerCase() == lower) return folder.id;
    }
    return made.putIfAbsent((parentId, lower), () => make(clean, parentId));
  }

  final root = folderFor(rootFolder, null);
  final layout = <String?, List<String>>{};
  for (final entry in entries) {
    var path = entry.note.folder.where((p) => p.trim().isNotEmpty).toList();
    const room = folderDepthMax - 1;
    if (path.length > room) {
      path = [...path.take(room - 1), path.skip(room - 1).join(' / ')];
    }
    var at = root;
    for (final name in path) {
      at = at == null ? null : folderFor(name, at);
    }
    layout.putIfAbsent(at, () => []).add(entry.id);
  }
  return (root: root, notes: layout);
}

/// Files each note under the import's own folder. Past the folder cap, the
/// notes that don't fit stay in My notes, as [ImportPlan.unfiled] said.
void _file(
  List<ImportPlanEntry> written,
  ImportPlan plan,
  FolderStore folders,
  ImportResult result,
) {
  final layout = _layOut(written, plan.rootFolder, folders.tree, (
    name,
    parentId,
  ) {
    final made = folders.create(name, parentId: parentId);
    if (made != null) result.folders.add(made.id);
    return made?.id;
  });
  result.rootFolderId = layout.root;
  for (final MapEntry(key: folderId, value: ids) in layout.notes.entries) {
    if (folderId == null) {
      result.unfiled += ids.length;
      continue;
    }
    final adds = [
      for (final id in ids)
        if (folders.tree.folderOf(id) == null) id,
    ];
    final fit = [
      for (final id in ids)
        if (folders.tree.folderOf(id) != null) id,
      ...adds.take(folders.room),
    ];
    result.unfiled += ids.length - fit.length;
    if (folders.file(fit, folderId) != null) result.unfiled += fit.length;
  }
}

void _tag(List<ImportPlanEntry> written, TagStore tags, ImportResult result) {
  final byName = <String, String?>{};
  String? tagFor(String name) {
    final clean = name.length > tagNameMax
        ? name.substring(0, tagNameMax).trim()
        : name.trim();
    if (clean.isEmpty) return null;
    return byName.putIfAbsent(clean.toLowerCase(), () {
      final found = tags.named(clean);
      if (found != null) return found.id;
      final made = tags.create(clean);
      if (made != null) result.tags.add(made.id);
      return made?.id;
    });
  }

  for (final entry in written) {
    final ids = <String>[];
    for (final name in entry.note.tags) {
      final id = tagFor(name);
      if (id != null && !ids.contains(id)) ids.add(id);
      if (ids.length == noteTagsMax) break;
    }
    if (ids.isNotEmpty) tags.setTags(entry.id, ids);
  }
}
