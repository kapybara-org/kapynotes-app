import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../data/local_store.dart';
import '../sync/key_store.dart';
import '../sync/mcp_web_api.dart';
import 'mcp_clients.dart';
import 'mcp_library.dart';
import 'mcp_relay.dart';
import 'mcp_server.dart';
import 'mcp_tools.dart';

/// One app that has been given a token, and what it may do.
typedef McpConnection = ({
  String tokenHash,
  DateTime createdAt,
  DateTime? lastUsedAt,
  McpLevel level,
});

/// One line of Recent changes: which app, what it changed or tried to,
/// and when. Holds a note's title at most, never its text. [client] is the
/// app's key and [app] its name as the person knows it.
typedef McpActivity = ({
  String client,
  String app,
  String text,
  DateTime at,
  bool refused,
});

/// The MCP switch, its server, the apps given tokens, and what they did.
///
/// Off until the person turns it on. The address stays the same from launch
/// to launch, because every app's config holds it; when its port is taken it
/// moves to another and says so. Tokens are never stored: their SHA-256
/// digests go to the platform keystore, so a token exists only in the app it
/// was given to. Nothing here syncs: each computer runs its own server.
class McpService extends ChangeNotifier {
  McpService({
    required LocalStore store,
    required SecureStore secrets,
    required McpLibrary library,
    McpWebApi? Function()? web,
    Future<String> Function()? appVersion,
    DateTime Function()? now,
    Random? random,
    Future<Directory> Function()? scratch,
    bool Function()? waitingReady,
  }) : _store = store,
       _secrets = secrets,
       _web = web ?? (() => null),
       _waitingReady = waitingReady ?? (() => true),
       _appVersion = appVersion ?? _installedVersion,
       _now = now ?? DateTime.now,
       _random = random ?? Random.secure(),
       _scratch = scratch ?? _temporary {
    _server = McpServer(
      tools: McpTools(library),
      authenticate: _authenticate,
      level: _levelOf,
      onCall: _onCall,
    );
  }

  final LocalStore _store;
  final SecureStore _secrets;
  final DateTime Function() _now;
  final Random _random;
  final Future<Directory> Function() _scratch;
  late final McpServer _server;

  /// The server's side of assistants on the web while the person is signed
  /// in, or null.
  final McpWebApi? Function() _web;
  final Future<String> Function() _appVersion;

  /// Whether this device has caught up with the person's other devices, so
  /// a waiting change finds the notes it was asked about.
  final bool Function() _waitingReady;

  static Future<String> _installedVersion() async =>
      (await PackageInfo.fromPlatform()).version;
  bool _webEnabled = false;
  McpWebApi? _webApi;
  McpRelay? _relay;
  List<McpWebGrant> _grants = const [];
  String? _webProblem;
  DateTime? _lastActive;
  bool _wasAvailable = false;
  bool _foreground = true;
  bool _wasReady = false;
  Future<void>? _applying;
  bool _applyAgain = false;
  DateTime? _lastClaim;
  Timer? _waitingRetry;

  /// The waiting changes this device made, by id, with when: a change is
  /// never made twice, though the server hands it out again when this
  /// device couldn't say it was done.
  Map<String, int> _made = {};

  /// The key Recent changes knows an assistant on the web by.
  static String webClient(String grant) => 'web:$grant';

  static const String _prefsKey = 'mcp.v1';
  static const String _activityKey = 'mcp.activity.v1';
  static const String _secretKey = 'mcp.clients.v1';
  static const String _madeKey = 'mcp.waiting.v1';
  static const int activityLimit = 50;

  /// How often an open device looks for changes that waited for it, beyond
  /// opening, coming back to the screen and signing in.
  static const Duration waitingEvery = Duration(minutes: 10);

  /// Longer than the server keeps a waiting change.
  static const Duration _madeKept = Duration(days: 31);
  static const int _claimMax = 50;

  /// How long Claude's extension file may wait to be installed.
  static const Duration extensionKept = Duration(minutes: 10);

  /// Where a port is first chosen: below the range both macOS and Windows
  /// hand out for outgoing connections, so one of those can't take it later.
  static const int _firstPort = 40000;
  static const int _portSpan = 9000;

  bool _enabled = false;
  int? _port;
  bool _moved = false;
  String? _problem;
  Map<McpClientKind, McpConnection> _connections = {};
  List<McpActivity> _activity = [];

  /// How to take back this session's changes, by their activity line. Kept
  /// in memory only: an old title is all some of them hold, and that stays
  /// on this device for as long as the app is open.
  final Map<McpActivity, McpUndo> _undos = {};
  File? _extension;
  Timer? _extensionExpiry;
  Future<void> _stopped = Future<void>.value();

  bool get enabled => _enabled;

  /// Whether the server is answering right now.
  bool get running => _server.port != null;

  /// `127.0.0.1:port` while running.
  String? get address => running ? '127.0.0.1:${_server.port}' : null;
  String? get url => running ? 'http://${address!}${McpServer.path}' : null;

  /// Set when the saved port was taken at start and the server moved, so
  /// every app needs its config again.
  bool get moved => _moved;

  /// Why the server isn't running although it is on.
  String? get problem => _problem;

  Map<McpClientKind, McpConnection> get connections =>
      Map.unmodifiable(_connections);
  List<McpActivity> get activity => List.unmodifiable(_activity);

  /// Completes once [dispose] has let go of the port.
  @visibleForTesting
  Future<void> get stopped => _stopped;

  Future<void> load() async {
    await _clearScratch();
    final prefs = _store.read<Map<String, Object?>>(_prefsKey) ?? const {};
    _enabled = prefs['enabled'] == true;
    _webEnabled = prefs['web'] == true;
    _port = prefs['port'] as int?;
    final used = prefs['used'] as Map<String, Object?>? ?? const {};
    final levels = prefs['levels'] as Map<String, Object?>? ?? const {};
    // Before levels, one switch let every app change notes or none.
    final before = prefs.containsKey('writes')
        ? (prefs['writes'] == true ? McpLevel.change : McpLevel.read)
        : McpLevel.change;
    _activity = [
      for (final raw in _store.read<List<Object?>>(_activityKey) ?? const [])
        ?_activityFrom(raw),
    ];
    _made = {
      for (final MapEntry(:key, :value)
          in (_store.read<Map<String, Object?>>(_madeKey) ?? const {}).entries)
        if (value is int) key: value,
    };
    try {
      final saved = await _secrets.read(_secretKey);
      _connections = {
        for (final raw in saved == null ? const [] : jsonDecode(saved) as List)
          if (raw case {
            'kind': final String kind,
            'hash': final String hash,
            'created': final int created,
          })
            ?McpClientKind.named(kind): (
              tokenHash: hash,
              createdAt: DateTime.fromMillisecondsSinceEpoch(created),
              lastUsedAt: switch (used[kind]) {
                final int at => DateTime.fromMillisecondsSinceEpoch(at),
                _ => null,
              },
              level: McpLevel.named(levels[kind]) ?? before,
            ),
      };
    } catch (_) {
      // An unreadable keystore leaves no app connected; each connects again.
      _connections = {};
    }
    if (_enabled) await _start();
    accountChanged();
    notifyListeners();
  }

  /// Whether the person lets assistants on the web reach their notes
  /// through this computer.
  bool get webEnabled => _webEnabled;

  /// Whether they can: only while signed in.
  bool get webAvailable => _web() != null;

  /// Whether calls from assistants on the web reach this computer now.
  bool get webConnected => _relay?.ready ?? false;

  /// Whether reaching the server failed, and it is being tried again.
  bool get webRetrying => _relay?.retrying ?? false;

  /// Why the list of assistants on the web couldn't be read, if it couldn't.
  String? get webProblem => _webProblem;

  /// The assistants on the web the person let in, newest first.
  List<McpWebGrant> get webGrants => _grants;

  Future<void> setWebEnabled(bool on) async {
    if (on == _webEnabled) return;
    _webEnabled = on;
    // So changes stop waiting for this device.
    if (!on) _relay?.off();
    _savePrefs();
    accountChanged();
    notifyListeners();
  }

  /// A phone keeps the relay only while Kapy Notes is on screen, and looks
  /// for waiting changes each time it comes back.
  void setForeground(bool foreground) {
    if (foreground == _foreground) return;
    _foreground = foreground;
    if (foreground) _lastClaim = null;
    accountChanged();
  }

  /// Opens or closes the relay as the person signs in or out, and as they
  /// turn assistants on the web on or off; and makes the changes that
  /// waited, once this device has caught up.
  void accountChanged() {
    final available = webAvailable;
    if (available != _wasAvailable) {
      _wasAvailable = available;
      if (!available) _lastClaim = null;
      notifyListeners();
    }
    final ready = available && _foreground && _waitingReady();
    final last = _lastClaim;
    if (ready &&
        !_wasReady &&
        (last == null || _now().difference(last) >= waitingEvery)) {
      unawaited(applyWaiting());
    }
    _wasReady = ready;
    final api = _webEnabled && _foreground ? _web() : null;
    if (identical(api, _webApi) && (api == null) == (_relay == null)) return;
    final old = _relay;
    _relay = null;
    _webApi = api;
    if (old != null) unawaited(old.close());
    if (api == null) {
      _grants = const [];
      _webProblem = null;
      notifyListeners();
      return;
    }
    final relay = McpRelay(
      socket: api.openRelay(),
      appVersion: _appVersion,
      run: _runWeb,
      onGrants: () => unawaited(refreshWebGrants()),
      onChange: notifyListeners,
    );
    _relay = relay;
    relay.start();
    unawaited(refreshWebGrants());
  }

  /// Reads the list of assistants on the web again.
  Future<void> refreshWebGrants() async {
    final api = _webApi;
    if (api == null) return;
    try {
      final grants = await api.grants();
      if (!identical(api, _webApi)) return;
      _grants = grants;
      _webProblem = null;
    } catch (_) {
      if (!identical(api, _webApi)) return;
      _webProblem = 'Couldn’t reach Kapy Notes to list them. Try again later.';
    }
    notifyListeners();
  }

  /// Lets an assistant on the web read only, or read and change.
  Future<void> setWebLevel(String grant, McpLevel level) async {
    await _webApi?.setLevel(grant, level.name);
    await refreshWebGrants();
  }

  /// Takes an assistant on the web's access away: its next call is refused.
  Future<void> revokeWeb(String grant) async {
    await _webApi?.revoke(grant);
    await refreshWebGrants();
  }

  /// Tells the server the person is using this computer, at most once a
  /// minute, so assistants on the web reach this one of theirs.
  void markActive() {
    final now = _now();
    final last = _lastActive;
    if (last != null && now.difference(last) < const Duration(minutes: 1)) {
      return;
    }
    _lastActive = now;
    _relay?.active();
  }

  /// One call from an assistant on the web: at the level the server sent,
  /// or lower when this app last heard the person lowered it, within the
  /// same limits as an assistant on this computer. A connection this app
  /// hasn't listed yet is looked up once, and only reads until it is.
  Future<Map<String, Object?>> _runWeb(McpRelayCall call) async {
    final client = webClient(call.grant);
    McpWebGrant? grantOf() =>
        _grants.where((grant) => grant.id == call.grant).firstOrNull;
    var known = grantOf();
    if (known == null) {
      await refreshWebGrants();
      known = grantOf();
    }
    final level = known == null || known.level == 'read'
        ? McpLevel.read
        : call.level;
    _webNames[client] = known?.client ?? call.client;
    if (!_server.takeCall(client)) return _slowDown;
    return await _server.runTool(client, call.name, call.args, level) ??
        _slowDown;
  }

  /// Makes the changes assistants on the web asked for while no device of
  /// the person's answered: each one at the level its connection has now,
  /// with the same rules, Undo and Recent changes as one made live. One
  /// that can't be made shows in Recent changes as one that couldn't, and
  /// one over the limit on changes a minute waits a minute more.
  Future<void> applyWaiting() {
    if (_applying case final running?) {
      _applyAgain = true;
      return running;
    }
    return _applying = _applyAll().whenComplete(() => _applying = null);
  }

  Future<void> _applyAll() async {
    do {
      _applyAgain = false;
      final api = _web();
      if (api == null || !api.canOpenWaiting) return;
      _lastClaim = _now();
      for (var round = 0; round < 20; round++) {
        final List<McpWaitingChange> changes;
        final List<McpWebGrant> grants;
        try {
          changes = await api.claimWaiting();
          if (changes.isEmpty) break;
          grants = await api.grants();
        } catch (_) {
          return;
        }
        final done = <String>[];
        var paused = false;
        for (final change in changes) {
          if (!await _make(api, change, grants)) {
            paused = true;
            break;
          }
          done.add(change.id);
        }
        try {
          await api.finishWaiting(done);
        } catch (_) {
          return;
        }
        if (paused) {
          _waitingRetry?.cancel();
          _waitingRetry = Timer(
            const Duration(minutes: 1),
            () => unawaited(applyWaiting()),
          );
          return;
        }
        if (changes.length < _claimMax) break;
      }
    } while (_applyAgain);
  }

  /// Makes one waiting change, or finds it can't be made: false only when
  /// it should wait, for the limit on changes a minute.
  Future<bool> _make(
    McpWebApi api,
    McpWaitingChange change,
    List<McpWebGrant> grants,
  ) async {
    if (_made.containsKey(change.id)) return true;
    final sealed = change.sealed;
    if (sealed == null) {
      _remember(change.id);
      record(
        client: webClient('?'),
        app: change.expiredClient!,
        text:
            'Asked for a change on ${_day(change.askedAt!)} that wasn’t made, '
            'because Kapy Notes didn’t open within 30 days',
        at: _now(),
        refused: true,
      );
      return true;
    }
    Map<String, Object?>? call;
    try {
      final opened = await api.openWaiting(sealed);
      if (opened != null) call = _waitingCallOf(opened, change.id);
    } catch (_) {
      call = null;
    }
    if (call == null) {
      _remember(change.id);
      record(
        client: webClient('?'),
        app: 'An assistant',
        text: 'Couldn’t make a change it asked for',
        at: _now(),
        refused: true,
      );
      return true;
    }
    final grantId = call['grant']! as String;
    final grant = grants.where((each) => each.id == grantId).firstOrNull;
    final name = call['name']! as String;
    final noteId = call['note'] as String?;
    // Removed since: the server drops its changes, and this one was already
    // on its way.
    if (grant == null ||
        (noteId != null && _server.tools.library.notes.byId(noteId) != null)) {
      _remember(change.id);
      return true;
    }
    final client = webClient(grant.id);
    _webNames[client] = grant.client;
    final answer = await _server.runTool(
      client,
      name,
      call['args']! as Map<String, Object?>,
      grant.level == 'read' ? McpLevel.read : McpLevel.named(call['level'])!,
      noteId: noteId,
    );
    if (answer == null) return false;
    _remember(change.id);
    return true;
  }

  static const List<String> _months = [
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

  static String _day(DateTime at) => '${at.day} ${_months[at.month - 1]}';

  static final RegExp _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  /// The call inside a waiting change, as `McpWaitingCall` in
  /// packages/contract/src/mcp.ts has it, or null for anything else. It
  /// must name the change it came in, so a box can't stand in for another.
  static Map<String, Object?>? _waitingCallOf(List<int> bytes, String id) {
    final Object? raw;
    try {
      raw = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      return null;
    }
    if (raw is! Map<String, Object?>) return null;
    return switch (raw) {
      {
        'v': 1,
        'id': final String claimed,
        'grant': final String _,
        'level': final String level,
        'name': final String name,
        'args': Map<String, Object?>(),
      }
          when claimed == id &&
              McpLevel.named(level) != null &&
              McpTools.writeTools.contains(name) &&
              switch (raw['note']) {
                null => true,
                final String note =>
                  name == 'create_note' && _uuid.hasMatch(note),
                _ => false,
              } =>
        raw,
      _ => null,
    };
  }

  void _remember(String id) {
    final now = _now();
    final oldest = now.subtract(_madeKept).millisecondsSinceEpoch;
    _made = {
      for (final MapEntry(:key, :value) in _made.entries)
        if (value > oldest) key: value,
      id: now.millisecondsSinceEpoch,
    };
    _store.putNow(_madeKey, _made);
  }

  static const Map<String, Object?> _slowDown = {
    'content': [
      {'type': 'text', 'text': McpServer.slowDown},
    ],
    'isError': true,
  };

  /// The names assistants on the web go by, for Recent changes.
  final Map<String, String> _webNames = {};

  Future<void> setEnabled(bool on) async {
    if (on == _enabled) return;
    _enabled = on;
    _moved = false;
    if (on) {
      await _start();
    } else {
      _problem = null;
      await _server.stop();
    }
    _savePrefs();
    notifyListeners();
  }

  /// Lets [kind] read only, or read and change, from its next request.
  void setLevel(McpClientKind kind, McpLevel level) {
    final connection = _connections[kind];
    if (connection == null || connection.level == level) return;
    _connections = {
      ..._connections,
      kind: (
        tokenHash: connection.tokenHash,
        createdAt: connection.createdAt,
        lastUsedAt: connection.lastUsedAt,
        level: level,
      ),
    };
    _savePrefs();
    notifyListeners();
  }

  /// Gives [kind] a new token, retiring any it had, and returns it once. It
  /// keeps the level it had, and may read and change when it's new.
  Future<String> connect(McpClientKind kind) async {
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    final token = 'kapy_${base64Url.encode(bytes).replaceAll('=', '')}';
    _connections = {
      ..._connections,
      kind: (
        tokenHash: _digest(token),
        createdAt: _now(),
        lastUsedAt: null,
        level: _connections[kind]?.level ?? McpLevel.change,
      ),
    };
    await _saveConnections();
    _savePrefs();
    notifyListeners();
    return token;
  }

  /// Takes [kind]'s token away: its very next request is refused.
  Future<void> revoke(McpClientKind kind) async {
    if (!_connections.containsKey(kind)) return;
    _connections = {..._connections}..remove(kind);
    await _saveConnections();
    _savePrefs();
    notifyListeners();
  }

  /// Writes Claude's extension, which holds its token in clear, to a folder
  /// of its own under the temporary directory, to be opened at once. It is
  /// deleted when Claude first calls in, after [extensionKept] at most, when
  /// the app closes, and at the next launch if the app never got to.
  Future<File> writeClaudeExtension(List<int> bytes) async {
    discardClaudeExtension();
    final root = await (await _scratch()).create(recursive: true);
    final file = File('${(await root.createTemp()).path}/Kapy Notes.mcpb');
    _extension = file;
    _extensionExpiry = Timer(extensionKept, discardClaudeExtension);
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  void discardClaudeExtension() {
    _extensionExpiry?.cancel();
    _extensionExpiry = null;
    final file = _extension;
    _extension = null;
    try {
      file?.parent.deleteSync(recursive: true);
    } on FileSystemException catch (_) {}
  }

  static Future<Directory> _temporary() async =>
      Directory('${(await getTemporaryDirectory()).path}/kapy-mcpb');

  Future<void> _clearScratch() async {
    try {
      final root = await _scratch();
      if (await root.exists()) await root.delete(recursive: true);
    } catch (_) {
      // Best effort: the next launch tries again.
    }
  }

  /// Whether [entry]'s change can still be taken back: it was made this
  /// session, and nothing has changed it since.
  bool canUndo(McpActivity entry) => _undos[entry]?.possible() ?? false;

  /// Takes [entry]'s change back, once.
  void undo(McpActivity entry) {
    final undo = _undos.remove(entry);
    if (undo != null && undo.possible()) {
      try {
        undo.run();
      } on McpRefusal {
        // Something changed it in between; the line stays as it was.
      }
    }
    notifyListeners();
  }

  void clearActivity() {
    _undos.clear();
    _activity = [];
    _store.putNow(_activityKey, const <Object?>[]);
    notifyListeners();
  }

  Future<void> _start() async {
    _problem = null;
    final saved = _port;
    final candidates = [
      ?saved,
      for (var i = 0; i < 12; i++) _firstPort + _random.nextInt(_portSpan),
    ];
    for (final port in candidates) {
      try {
        await _server.start(port);
        _moved = saved != null && port != saved;
        _port = port;
        _savePrefs();
        return;
      } on SocketException {
        continue;
      }
    }
    _problem = 'Kapy Notes couldn’t open a connection on this computer.';
  }

  String? _authenticate(String token) {
    final digest = _digest(token);
    String? found;
    for (final MapEntry(key: kind, value: connection) in _connections.entries) {
      if (_sameDigest(digest, connection.tokenHash)) found = kind.name;
    }
    return found;
  }

  McpLevel _levelOf(String client) =>
      _connections[McpClientKind.named(client)]?.level ?? McpLevel.read;

  void _onCall(
    String client, {
    String? activity,
    bool change = false,
    bool refused = false,
    McpUndo? undo,
  }) {
    if (_webNames[client] case final app?) {
      if (activity != null && change) {
        record(
          client: client,
          app: app,
          text: activity,
          at: _now(),
          refused: refused,
          undo: undo,
        );
      }
      return;
    }
    final kind = McpClientKind.named(client);
    final connection = _connections[kind];
    if (kind == null || connection == null) return;
    if (kind == McpClientKind.claudeDesktop) discardClaudeExtension();
    final at = _now();
    _connections = {
      ..._connections,
      kind: (
        tokenHash: connection.tokenHash,
        createdAt: connection.createdAt,
        lastUsedAt: at,
        level: connection.level,
      ),
    };
    if (activity != null && change) {
      record(
        client: kind.name,
        app: kind.label,
        text: activity,
        at: at,
        refused: refused,
        undo: undo,
      );
    }
    _savePrefs(now: false);
    notifyListeners();
  }

  /// Adds a line to Recent changes, with the way to take it back.
  void record({
    required String client,
    required String app,
    required String text,
    required DateTime at,
    required bool refused,
    McpUndo? undo,
  }) {
    final entry = (
      client: client,
      app: app,
      text: text,
      at: at,
      refused: refused,
    );
    _activity = [entry, ..._activity.take(activityLimit - 1)];
    _undos.removeWhere((each, _) => !_activity.contains(each));
    if (undo != null) _undos[entry] = undo;
    _store.put(_activityKey, [
      for (final entry in _activity)
        {
          'client': entry.client,
          'app': entry.app,
          'text': entry.text,
          'at': entry.at.millisecondsSinceEpoch,
          if (entry.refused) 'refused': true,
        },
    ]);
    notifyListeners();
  }

  /// A saved line, or null for one from before Recent activity became
  /// Recent changes, which kept reads too and no app name.
  static McpActivity? _activityFrom(Object? raw) => switch (raw) {
    {
      'client': final String client,
      'app': final String app,
      'text': final String text,
      'at': final int at,
    } =>
      (
        client: client,
        app: app,
        text: text,
        at: DateTime.fromMillisecondsSinceEpoch(at),
        refused: raw['refused'] == true,
      ),
    _ => null,
  };

  void _savePrefs({bool now = true}) {
    final value = {
      'enabled': _enabled,
      'web': _webEnabled,
      'port': ?_port,
      'levels': {
        for (final MapEntry(:key, :value) in _connections.entries)
          key.name: value.level.name,
      },
      'used': {
        for (final MapEntry(:key, :value) in _connections.entries)
          if (value.lastUsedAt case final at?)
            key.name: at.millisecondsSinceEpoch,
      },
    };
    now ? _store.putNow(_prefsKey, value) : _store.put(_prefsKey, value);
  }

  Future<void> _saveConnections() => _secrets.write(
    _secretKey,
    jsonEncode([
      for (final MapEntry(:key, :value) in _connections.entries)
        {
          'kind': key.name,
          'hash': value.tokenHash,
          'created': value.createdAt.millisecondsSinceEpoch,
        },
    ]),
  );

  static String _digest(String token) =>
      sha256.convert(utf8.encode(token)).toString();

  /// Compares two digests in time that doesn't depend on where they differ.
  static bool _sameDigest(String a, String b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return difference == 0;
  }

  @override
  void dispose() {
    _waitingRetry?.cancel();
    discardClaudeExtension();
    final relay = _relay;
    _relay = null;
    if (relay != null) unawaited(relay.close());
    _stopped = _server.stop();
    super.dispose();
  }
}
