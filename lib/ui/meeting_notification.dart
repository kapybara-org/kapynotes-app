import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

import '../core/region_time.dart';
import '../meetings/meeting_control.dart';
import 'meeting_control.dart';

/// How much a notice asks for attention.
enum NoticeUrgency { low, normal, critical }

/// One notification as the desktop shows it: words, buttons, and whether it
/// stays.
@immutable
class DesktopNotice {
  const DesktopNotice({
    required this.title,
    this.body = '',
    this.actions = const [],
    this.urgency = NoticeUrgency.normal,
    this.resident = false,
    this.transient = false,
  });

  final String title;
  final String body;

  /// Each button's key and its words, in order.
  final List<(String, String)> actions;
  final NoticeUrgency urgency;

  /// Stays up, through a button pressed, until it is replaced or closed:
  /// a recording's. Never expires.
  final bool resident;

  /// Says something once and goes: kept out of the notification list.
  final bool transient;

  @override
  bool operator ==(Object other) =>
      other is DesktopNotice &&
      other.title == title &&
      other.body == body &&
      listEquals(other.actions, actions) &&
      other.urgency == urgency &&
      other.resident == resident &&
      other.transient == transient;

  @override
  int get hashCode =>
      Object.hash(title, body, Object.hashAll(actions), urgency, resident);

  @override
  String toString() => 'DesktopNotice($title | $body | $actions)';
}

/// Why the desktop closed a notification, as the spec numbers them.
enum NoticeClosed {
  expired,
  dismissed,
  closedByApp,
  other;

  static NoticeClosed from(int reason) => switch (reason) {
    1 => expired,
    2 => dismissed,
    3 => closedByApp,
    _ => other,
  };
}

/// The desktop's notification server: org.freedesktop.Notifications.
abstract class DesktopNotifications {
  /// What the server can do: "actions", "persistence", "body-markup"… Empty
  /// when there is no server.
  Future<Set<String>> capabilities();

  /// Shows [notice] in place of [replaces], or as a new one, and answers its
  /// number. Throws when it can't be shown.
  Future<int> show(DesktopNotice notice, {int replaces = 0});

  Future<void> close(int id);

  /// A button pressed: the notice's number and the button's key.
  Stream<(int, String)> get actions;

  /// What the desktop hands over just before a button's press, for the
  /// window it brings forward: the notice's number and the token.
  Stream<(int, String)> get activationTokens;

  Stream<(int, NoticeClosed)> get closed;

  /// The server went away or another took its place: what it showed is gone.
  Stream<void> get serverChanged;

  /// Whether the desktop shows this app's notifications at all: GNOME lets
  /// a person switch them off per app, and then draws nothing while still
  /// answering every call.
  Future<bool> allowed();

  /// Whether [allowed] may have changed.
  Stream<void> get allowedChanged;
}

/// The notification server on the session bus.
class DbusNotifications implements DesktopNotifications {
  DbusNotifications({DBusClient? client})
    : _client = client ?? DBusClient.session();

  final DBusClient _client;
  static const _interface = 'org.freedesktop.Notifications';
  late final _server = DBusRemoteObject(
    _client,
    name: _interface,
    path: DBusObjectPath('/org/freedesktop/Notifications'),
  );
  bool? _markup;

  @override
  Future<Set<String>> capabilities() async {
    try {
      final reply = await _server.callMethod(
        _interface,
        'GetCapabilities',
        const [],
        replySignature: DBusSignature('as'),
      );
      final capabilities = reply.values.first.asStringArray().toSet();
      _markup = capabilities.contains('body-markup');
      return capabilities;
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<int> show(DesktopNotice notice, {int replaces = 0}) async {
    _markup ??= (await capabilities()).contains('body-markup');
    final body = _markup!
        ? notice.body
              .replaceAll('&', '&amp;')
              .replaceAll('<', '&lt;')
              .replaceAll('>', '&gt;')
        : notice.body;
    final reply = await _server.callMethod(_interface, 'Notify', [
      const DBusString('Kapy Notes'),
      DBusUint32(replaces),
      const DBusString('com.kapybara.kapynotes'),
      DBusString(notice.title),
      DBusString(body),
      DBusArray.string([
        for (final (key, words) in notice.actions) ...[key, words],
      ]),
      DBusDict.stringVariant({
        'urgency': DBusByte(notice.urgency.index),
        'desktop-entry': const DBusString('com.kapybara.kapynotes'),
        if (notice.resident) 'resident': const DBusBoolean(true),
        if (notice.transient) 'transient': const DBusBoolean(true),
      }),
      DBusInt32(notice.resident ? 0 : -1),
    ], replySignature: DBusSignature('u'));
    return reply.values.first.asUint32();
  }

  @override
  Future<void> close(int id) async {
    try {
      await _server.callMethod(_interface, 'CloseNotification', [
        DBusUint32(id),
      ], replySignature: DBusSignature(''));
    } catch (_) {
      // Already gone.
    }
  }

  @override
  late final Stream<(int, String)> actions =
      DBusRemoteObjectSignalStream(
            object: _server,
            interface: _interface,
            name: 'ActionInvoked',
            signature: DBusSignature('us'),
          )
          .map(
            (signal) =>
                (signal.values[0].asUint32(), signal.values[1].asString()),
          )
          .asBroadcastStream();

  @override
  late final Stream<(int, String)> activationTokens =
      DBusRemoteObjectSignalStream(
            object: _server,
            interface: _interface,
            name: 'ActivationToken',
            signature: DBusSignature('us'),
          )
          .map(
            (signal) =>
                (signal.values[0].asUint32(), signal.values[1].asString()),
          )
          .asBroadcastStream();

  @override
  late final Stream<void> serverChanged = _client.nameOwnerChanged
      .where((change) => change.name == _interface)
      .map((_) {})
      .asBroadcastStream();

  /// GNOME's switch for this app's notifications, by the app's id as the
  /// desktop-entry hint gives it, made canonical.
  static const appSettings =
      'org.gnome.desktop.notifications.application:'
      '/org/gnome/desktop/notifications/application/com-kapybara-kapynotes/';

  @override
  Future<bool> allowed() async {
    try {
      final read = await Process.run('gsettings', [
        'get',
        appSettings,
        'enable',
      ]);
      // No gsettings or no such schema: not GNOME, nothing switched off.
      if (read.exitCode != 0) return true;
      return '${read.stdout}'.trim() != 'false';
    } catch (_) {
      return true;
    }
  }

  /// Whether a dconf write, of [changes] under [prefix], reaches the app's
  /// settings: one of them, or a folder above them reset whole.
  static bool touchesSettings(String prefix, Iterable<String> changes) {
    const ours =
        '/org/gnome/desktop/notifications/application/com-kapybara-kapynotes/';
    return changes.any((change) {
      final path = '$prefix$change';
      return path.startsWith(ours) ||
          (path.endsWith('/') && ours.startsWith(path));
    });
  }

  /// dconf says on the bus when a setting under the app's path is written.
  @override
  late final Stream<void> allowedChanged =
      DBusSignalStream(
            _client,
            interface: 'ca.desrt.dconf.Writer',
            name: 'Notify',
            signature: DBusSignature('sass'),
          )
          .where(
            (signal) => touchesSettings(
              signal.values[0].asString(),
              signal.values[1].asStringArray(),
            ),
          )
          .map((_) {})
          .asBroadcastStream();

  @override
  late final Stream<(int, NoticeClosed)> closed =
      DBusRemoteObjectSignalStream(
            object: _server,
            interface: _interface,
            name: 'NotificationClosed',
            signature: DBusSignature('uu'),
          )
          .map(
            (signal) => (
              signal.values[0].asUint32(),
              NoticeClosed.from(signal.values[1].asUint32()),
            ),
          )
          .asBroadcastStream();
}

/// Where the live control can show on this computer: its own window placed
/// at the top edge or in the corner, a notification, or nowhere. Nowhere
/// means Kapy Notes neither asks about calls nor records one by itself,
/// since nothing would show that it does.
enum MeetingSurface { panel, notification, none }

/// The one switch: the control's window wherever [panel] says the desktop
/// lets it be placed, else a notification where the server has buttons and
/// keeps a notification up ([MeetingNotification.canShow]), else nowhere.
Future<MeetingSurface> meetingSurface({
  required Future<bool> Function() panel,
  DesktopNotifications? notifications,
}) async {
  if (await panel()) return MeetingSurface.panel;
  if (notifications != null &&
      await MeetingNotification.canShow(notifications)) {
    return MeetingSurface.notification;
  }
  return MeetingSurface.none;
}

/// The live control as a desktop notification, where the desktop won't let
/// Kapy Notes place a window of its own: GNOME on Wayland. The same faces
/// and words as the control (lib/ui/meeting_control.dart), as a notification
/// with buttons:
///
/// - the question, with Not now and Record, kept up with its buttons showing
///   until it's answered or its call ends, when it's taken back, as the
///   control's question is;
/// - while recording, one that stays up and never expires, with Off the
///   record or Resume, and Stop, and no clock: GNOME keeps titles in its
///   list, and a screen reader would read a changing one again each second. Dismissed, it comes straight
///   back. If it can't be shown, a recording that started by itself is
///   thrown away and one the person started is stopped and kept: nothing is
///   recorded without something on screen saying so;
/// - after the call, Writing, updated in place, then Notes are ready with
///   Open as its button, kept up with it showing until the control's own
///   time for it is up. Open brings the window forward with the note, with
///   the token the desktop handed over for it.
class MeetingNotification {
  MeetingNotification({
    required this.control,
    required this.notifications,
    required this.openNote,
    required this.shareNote,
    this.activate,
  }) {
    _actions = notifications.actions.listen(_onAction);
    _tokens = notifications.activationTokens.listen(_onToken);
    _closed = notifications.closed.listen(_onClosed);
    _server = notifications.serverChanged.listen(_onServer);
    _allowed = notifications.allowedChanged.listen(_onAllowed);
    control.addListener(_follow);
    _follow();
  }

  final MeetingControl control;
  final DesktopNotifications notifications;

  /// Brings the window forward with a note in it: Notes are ready's Open.
  final ValueChanged<String> openNote;

  /// Brings the window forward with a note in it and its Share open: Notes
  /// are ready's Share.
  final ValueChanged<String> shareNote;

  /// Lets the window that comes forward next do so, by the desktop's token
  /// (Wayland's xdg-activation).
  final Future<void> Function(String token)? activate;

  late final StreamSubscription<(int, String)> _actions;
  late final StreamSubscription<(int, String)> _tokens;
  late final StreamSubscription<void> _server;
  late final StreamSubscription<void> _allowed;

  /// When a recording's notice the person closed was shown again: closed
  /// again at once, with no button, the desktop won't keep it.
  DateTime? _cameBackAt;

  /// How soon a notice shown again may be closed before it counts as one
  /// the desktop won't keep.
  static const keptFor = Duration(seconds: 2);

  /// How soon a dismissal after the one before is the desktop's, not the
  /// person's: quicker than anyone sees the notice come back and dismisses
  /// it again.
  static const dismissedAtOnce = Duration(milliseconds: 300);

  /// The token handed over for each notice's button, until it's pressed.
  final _tokenFor = <int, String>{};

  /// Writing closed by the person: not shown again until it's gone.
  bool _writingClosed = false;
  late final StreamSubscription<(int, NoticeClosed)> _closed;

  /// What is on screen, and its number.
  DesktopNotice? _shown;
  int _id = 0;

  /// Notices a button was pressed on: some desktops close a notice then,
  /// which is no Not now.
  final _acted = <int>{};

  /// Notices showing one after another, in order.
  Future<void> _last = Future.value();
  bool _disposed = false;

  /// Whether this desktop's notifications can stand in for the control:
  /// buttons, and notifications kept until closed.
  static Future<bool> canShow(DesktopNotifications notifications) async {
    final capabilities = await notifications.capabilities();
    return capabilities.contains('actions') &&
        capabilities.contains('persistence') &&
        await notifications.allowed();
  }

  /// [body] with, under it, that a meeting can't be written down here in
  /// [language], when it can't: the control's own line for it.
  static String _withUnwritten(String body, String? language) => [
    if (body.isNotEmpty) body,
    if (language != null) unwrittenWords(language),
  ].join('\n');

  /// What [face] shows as a notification; null for nothing.
  DesktopNotice? noticeFor(ControlFace face) => switch (face) {
    ControlHidden() => null,
    ControlAsking(
      :final call,
      :final meeting,
      :final unwritten,
      :final recordedOnly,
    ) =>
      DesktopNotice(
        title: askingTitle(call.name, meeting),
        body: _withUnwritten(
          askingLines(
            meeting,
            unwritten: unwritten != null || recordedOnly,
          ).first,
          unwritten,
        ),
        actions: const [('not-now', 'Not now'), ('record', 'Record')],
        urgency: NoticeUrgency.critical,
      ),
    ControlStarted(
      byItself: true,
      :final meeting,
      :final line,
      :final unwritten,
    ) =>
      DesktopNotice(
        title: meeting?.title.trim().isNotEmpty ?? false
            ? 'Recording ${meeting!.title.trim()}'
            : 'Recording',
        body: _withUnwritten(
          line == null
              ? 'Started by itself: this meeting is set to record'
              : 'Started by itself: this meeting is set to record · '
                    'Line copied',
          unwritten,
        ),
        actions: const [
          ('dont-record', 'Don’t record'),
          ('off-the-record', 'Off the record'),
          ('stop', 'Stop'),
        ],
        urgency: NoticeUrgency.critical,
        resident: true,
      ),
    // A recording asks nothing: its banner goes after its few seconds, as
    // a normal one does, and leaves it in the list with Off the record and
    // Stop, never over the window's top (KAP-1092). What asks stays up.
    ControlStarted(:final line, :final unwritten) => DesktopNotice(
      title: 'Recording',
      body: _withUnwritten(line == null ? '' : 'Line copied', unwritten),
      actions: const [('off-the-record', 'Off the record'), ('stop', 'Stop')],
      resident: true,
    ),
    ControlStillThere(:final inCall, :final stopsAt) => DesktopNotice(
      title: stillThereTitle(inCall: inCall),
      body: stillThereLines(clockTime(stopsAt)).first,
      actions: const [('stop', 'Stop'), ('keep-recording', 'Keep recording')],
      urgency: NoticeUrgency.critical,
      resident: true,
    ),
    final ControlLive live => DesktopNotice(
      title: live.offTheRecord ? 'Off the record' : 'Recording',
      body: [
        if (live.offTheRecord) 'Nothing is recorded',
        if (live.lineCopied) 'Line copied',
        if (live.nothingHeard)
          nothingHeardYet
        else if (live.roomOnly)
          'Only your microphone is recorded'
        else if (live.callSilent)
          'Not hearing the call yet',
        if (live.unwritten case final language?) unwrittenWords(language),
      ].join('\n'),
      actions: live.offTheRecord
          ? const [('resume', 'Resume'), ('stop', 'Stop')]
          : const [('off-the-record', 'Off the record'), ('stop', 'Stop')],
      resident: true,
    ),
    ControlFailed(:final error, :final splitKept) => DesktopNotice(
      title: 'Couldn’t start recording',
      body: failureWords(error, splitKept: splitKept),
      transient: true,
    ),
    ControlDeleted(nothingHeard: true, :final onlyMicrophone) => DesktopNotice(
      title: nothingHeardWords(onlyMicrophone: onlyMicrophone).title,
      body: nothingHeardWords(onlyMicrophone: onlyMicrophone).sub,
      transient: true,
    ),
    ControlDeleted() => const DesktopNotice(
      title: 'Deleted',
      body: 'Nothing from this call is kept: no sound, no words, no notes.',
      transient: true,
    ),
    final ControlWriting writing => DesktopNotice(
      title: writingTitle(writing),
      body: [
        writing.title,
        if (writing.left case final left?) writingLeft(left),
      ].join(' · '),
    ),
    ControlReady(:final notes) => switch (readyWords(notes)) {
      (:final title, :final sub) => DesktopNotice(
        title: title,
        body: sub,
        actions: const [('share', 'Share'), ('open', 'Open')],
        urgency: NoticeUrgency.critical,
      ),
    },
  };

  void _follow() => _run(_update);

  Future<void> _update() async {
    if (_disposed) return;
    final face = control.face;
    if (face is! ControlWriting) _writingClosed = false;
    final notice = face is ControlWriting && _writingClosed
        ? null
        : noticeFor(face);
    if (notice == _shown) return;
    if (notice == null) {
      final id = _id;
      _shown = null;
      _id = 0;
      if (id != 0) await notifications.close(id);
      return;
    }
    // A new notice, as for a call or a recording that started by itself:
    // the desktop is asked afresh whether it shows this app's at all.
    if (_id == 0 && !await notifications.allowed()) {
      _shown = null;
      return _unseen(face);
    }
    // GNOME keeps a notification's banner as it first came: a critical one
    // replaced by one that asks nothing would stay over the window's top,
    // and one that asks wouldn't come forward. One whose urgency changes
    // comes as a new notification, in place of the one before.
    if (_id != 0 && _shown?.urgency != notice.urgency) {
      final before = _id;
      _id = 0;
      await notifications.close(before);
    }
    try {
      _id = await notifications.show(notice, replaces: _id);
      _shown = notice;
      _acted.clear();
    } catch (_) {
      _shown = null;
      _id = 0;
      await _unseen(face);
    }
  }

  /// The notification couldn't be shown, or was taken away and couldn't
  /// come back: nothing goes on unseen.
  Future<void> _unseen(ControlFace face) async {
    switch (face) {
      case ControlAsking():
        control.notNow();
      case ControlStarted(byItself: true):
        await control.dontRecord();
      case ControlStarted() || ControlLive() || ControlStillThere():
        await control.stop();
      case ControlFailed():
        control.dismiss();
      case ControlReady():
        control.closeReady();
      case ControlHidden() || ControlDeleted() || ControlWriting():
        break;
    }
  }

  /// The notification server restarted, or is gone: whatever shows now is
  /// shown again, and if that can't be done, nothing goes on unseen.
  void _onServer(void _) {
    _shown = null;
    _id = 0;
    _tokenFor.clear();
    _run(_update);
  }

  /// This app's notifications switched off while something shows: it's
  /// gone from the screen, so nothing goes on unseen.
  void _onAllowed(void _) => _run(() async {
    if (_disposed || await notifications.allowed()) return;
    final id = _id;
    _shown = null;
    _id = 0;
    if (id != 0) await notifications.close(id);
    await _unseen(control.face);
  });

  void _onToken((int, String) token) {
    final (id, value) = token;
    if (id == _id && _id != 0) _tokenFor[id] = value;
  }

  void _onAction((int, String) action) {
    final (id, key) = action;
    if (id != _id || _id == 0) return;
    _acted.add(id);
    final token = _tokenFor.remove(id);
    switch (key) {
      case 'not-now':
        control.notNow();
      case 'record':
        unawaited(_quietly(control.record));
      case 'dont-record':
        unawaited(control.dontRecord());
      case 'off-the-record':
        unawaited(control.offTheRecord());
      case 'resume':
        unawaited(control.resume());
      case 'keep-recording':
        control.keepRecording();
      case 'stop':
        unawaited(control.stop());
      case 'open':
        unawaited(_open(token, openNote));
      case 'share':
        unawaited(_open(token, shareNote));
    }
  }

  Future<void> _open(String? token, ValueChanged<String> then) async {
    if (control.face case ControlReady(:final notes)) {
      if (token != null) {
        try {
          await activate?.call(token);
        } catch (_) {}
      }
      control.closeReady();
      then(notes.noteId);
    }
  }

  /// Closed by the person or the desktop. A question closed is Not now; a
  /// recording's comes straight back, as does whatever shows now after a
  /// button closed it.
  void _onClosed((int, NoticeClosed) closed) {
    final (id, why) = closed;
    final acted = _acted.remove(id);
    if (id != _id || _id == 0 || why == NoticeClosed.closedByApp) return;
    final face = control.face;
    _shown = null;
    _id = 0;
    if (acted) return _run(_update);
    switch (face) {
      case ControlAsking():
        control.notNow();
      case ControlFailed():
        control.dismiss();
      case ControlStarted() || ControlLive() || ControlStillThere():
        final now = clock.now();
        final back = _cameBackAt;
        final within = why == NoticeClosed.dismissed
            ? dismissedAtOnce
            : keptFor;
        if (back != null && now.difference(back) < within) {
          _cameBackAt = null;
          _run(() => _unseen(face));
        } else {
          _cameBackAt = now;
          _run(_update);
        }
      case ControlReady():
        control.closeReady();
      case ControlWriting():
        _writingClosed = true;
      case ControlHidden() || ControlDeleted():
        break;
    }
  }

  /// A failure to start shows as its own face.
  static Future<void> _quietly(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {}
  }

  void _run(Future<void> Function() step) {
    _last = _last.then((_) => step()).catchError((Object _) {});
  }

  void dispose() {
    _disposed = true;
    control.removeListener(_follow);
    unawaited(_actions.cancel());
    unawaited(_tokens.cancel());
    unawaited(_server.cancel());
    unawaited(_allowed.cancel());
    unawaited(_closed.cancel());
    final id = _id;
    if (id != 0) unawaited(notifications.close(id));
  }
}
