import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';

/// The computer going to sleep and waking, for the Linux meeting recorder.
abstract class SleepWatch {
  /// True just before the computer sleeps, false once it has woken. Watching
  /// begins with the listener.
  Stream<bool> get sleeping;

  /// Holds sleep off, for a few seconds at most, until [release]: long
  /// enough to close the pieces being written. Does nothing where the
  /// system can't.
  Future<void> hold();

  /// Lets sleep go ahead.
  void release();
}

/// systemd-logind's PrepareForSleep, and a "delay" inhibitor, which logind
/// honours for its InhibitDelayMaxSec (5 s unless configured), held while a
/// recording is on the record.
///
/// [hears] says whether PrepareForSleep reaches the app: the snap hears it
/// only through login-session-observe. A hold that never hears the computer
/// going to sleep is never let go of in time and only makes sleep wait, so
/// without it there is no hold.
class LogindSleep implements SleepWatch {
  LogindSleep({DBusClient Function()? bus, Future<bool> Function()? hears})
    : _bus = bus ?? DBusClient.system,
      _hears = hears ?? _always;

  final DBusClient Function() _bus;
  final Future<bool> Function() _hears;
  static Future<bool> _always() async => true;
  DBusClient? _client;
  ResourceHandle? _held;
  bool _holding = false;

  DBusRemoteObject _manager() => DBusRemoteObject(
    _client ??= _bus(),
    name: 'org.freedesktop.login1',
    path: DBusObjectPath('/org/freedesktop/login1'),
  );

  @override
  Stream<bool> get sleeping {
    StreamSubscription<DBusSignal>? signals;
    late final StreamController<bool> out;
    out = StreamController<bool>(
      onListen: () {
        try {
          signals =
              DBusRemoteObjectSignalStream(
                object: _manager(),
                interface: 'org.freedesktop.login1.Manager',
                name: 'PrepareForSleep',
                signature: DBusSignature('b'),
              ).listen(
                (signal) => out.add(signal.values.first.asBoolean()),
                onError: (Object _) {},
              );
        } catch (_) {
          // No system bus: nothing to watch.
        }
      },
      onCancel: () => signals?.cancel(),
    );
    return out.stream;
  }

  @override
  Future<void> hold() async {
    if (_holding) return;
    _holding = true;
    if (!await _hears()) {
      _holding = false;
      return;
    }
    try {
      final reply = await _manager()
          .callMethod('org.freedesktop.login1.Manager', 'Inhibit', const [
            DBusString('sleep'),
            DBusString('Kapy Notes'),
            DBusString('Closing a meeting recording'),
            DBusString('delay'),
          ], replySignature: DBusSignature('h'));
      final fd = reply.values.first as DBusUnixFd;
      if (_holding) {
        _held = fd.handle;
      } else {
        _close(fd.handle);
      }
    } catch (_) {
      _holding = false;
    }
  }

  @override
  void release() {
    _holding = false;
    final held = _held;
    _held = null;
    if (held != null) _close(held);
  }

  static void _close(ResourceHandle handle) {
    try {
      handle.toFile().closeSync();
    } catch (_) {
      // Already closed.
    }
  }
}
