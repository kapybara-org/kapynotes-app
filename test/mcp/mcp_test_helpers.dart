import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_lines.dart';
import 'package:kapy_notes/data/task_repeat.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/mcp/mcp_settings.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/mcp_web_api.dart';
import 'package:kapy_notes/sync/sync_socket.dart';

class McpTestStore extends LocalStore {
  McpTestStore() : super(fileName: 'mcp-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}
}

class MemorySecrets implements SecureStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// A notes store with one note of each kind an assistant must treat
/// differently, and the library over it.
class McpFixture {
  McpFixture({bool canCreate = true, BlobStore? blobs}) : _blobs = blobs {
    library = McpLibrary(
      notes: notes,
      engine: () => engine,
      tags: tags,
      folders: folders,
      settings: settings,
      canCreate: () => canCreate,
      isLocked: (note) => locked.contains(note.id),
    );
    plain = notes
        .create(
          body:
              'Trip budget\nflights = 420\nhotel = 300\n☐ Book taxi\n☑ Pack bag',
          authored: false,
        )
        .id;
    hidden = notes
        .create(
          body: 'Secret diary\nnothing to see',
          hidden: true,
          authored: false,
        )
        .id;
    archived = notes
        .create(body: 'Old receipts\n- [ ] file taxes', authored: false)
        .id;
    notes.archive(archived);
    drawing = notes.create(drawing: true).id;
    shared = notes
        .create(
          body: 'Team plan\n☐ Ship it',
          spaceId: 'team',
          contentKey: Uint8List(32),
          authored: false,
        )
        .id;
  }

  final BlobStore? _blobs;
  final store = McpTestStore();
  late final NotesStore notes = NotesStore(store, blobs: _blobs);
  late final LayoutPrefs prefs = LayoutPrefs(store);
  late final McpSettings settings = McpSettings(prefs: prefs);
  late final TagStore tags = TagStore(store);
  late final FolderStore folders = FolderStore(store);
  final engine = CalcEngine();

  /// Notes Free holds read-only, past the note limit.
  final locked = <String>{};
  late final McpLibrary library;
  late final String plain;
  late final String hidden;
  late final String archived;
  late final String drawing;
  late final String shared;
}

/// The server's end of the relay, in memory.
class FakeRelaySocket implements SyncSocket {
  final _events = StreamController<SocketEvent>.broadcast(sync: true);
  final sent = <Map<String, Object?>>[];
  bool connected = false;
  bool closed = false;

  @override
  Stream<SocketEvent> get events => _events.stream;

  @override
  bool get isConnected => connected;

  @override
  void connect() {
    connected = true;
    _events.add(const SocketEvent.connected());
  }

  @override
  bool send(Map<String, Object?> message) {
    sent.add(jsonDecode(jsonEncode(message)) as Map<String, Object?>);
    return connected;
  }

  void receive(Map<String, Object?> message) =>
      _events.add(SocketEvent.message(message));

  /// The server hung up, or the try failed; the socket tries again.
  void drop() {
    connected = false;
    _events.add(const SocketEvent.disconnected());
  }

  @override
  Future<void> close() async {
    closed = true;
    connected = false;
  }
}

class FakeWebApi implements McpWebApi {
  final socket = FakeRelaySocket();
  var grants_ = <McpWebGrant>[];
  final levels = <String, String>{};
  final revoked = <String>[];

  @override
  SyncSocket openRelay() => socket;

  @override
  Future<List<McpWebGrant>> grants() async => grants_;

  @override
  Future<void> setLevel(String id, String level) async => levels[id] = level;

  @override
  Future<void> revoke(String id) async => revoked.add(id);
}

McpWebGrant webGrant(String id, {String level = 'change'}) => McpWebGrant(
  id: id,
  client: 'ChatGPT',
  host: 'chatgpt.com',
  level: level,
  createdAt: DateTime.utc(2026, 12, 5),
);

/// A task record for each line whose words are [words]: due on [next] at
/// 9:00 and repeating by [rule]. Every other line has none.
TaskEntry? Function(Note note, TaskLine line) repeatingTask(
  String words,
  TaskRepeat rule,
  DateTime next,
) => (note, line) {
  if (note.body.substring(line.textStart, line.end).trim() != words) {
    return null;
  }
  return TaskEntry(
    id: '${note.id}:${line.textStart}',
    noteId: note.id,
    anchor: '1:${line.textStart}',
    words: Stamped(words, 1),
    addedAt: 1,
    time: Stamped(TaskTime(next, 9 * 60, alert: false), 1),
    repeat: Stamped(rule, 1),
  );
};
