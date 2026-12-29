import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/meetings/linux_sleep.dart';
import 'package:kapy_notes/ui/meeting_notification.dart';

/// A notification server on a bus of the test's own: what it was sent, as
/// GNOME Shell would receive it.
class _Server extends DBusObject {
  _Server() : super(DBusObjectPath('/org/freedesktop/Notifications'));
  final notified = <List<DBusValue>>[];
  final closed = <int>[];

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    switch (call.name) {
      case 'GetCapabilities':
        return DBusMethodSuccessResponse([
          DBusArray.string(['actions', 'persistence', 'body-markup']),
        ]);
      case 'Notify':
        notified.add(call.values);
        return DBusMethodSuccessResponse([DBusUint32(notified.length)]);
      case 'CloseNotification':
        closed.add(call.values.first.asUint32());
        return DBusMethodSuccessResponse();
    }
    return DBusMethodErrorResponse.unknownMethod();
  }
}

/// logind on a bus of the test's own.
class _Logind extends DBusObject {
  _Logind() : super(DBusObjectPath('/org/freedesktop/login1'));
  final inhibits = <List<String>>[];

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.name != 'Inhibit') return DBusMethodErrorResponse.unknownMethod();
    inhibits.add([for (final v in call.values) v.asString()]);
    return DBusMethodSuccessResponse([
      DBusUnixFd(ResourceHandle.fromFile(File('/dev/null').openSync())),
    ]);
  }
}

void main() {
  late DBusServer bus;
  late DBusAddress address;
  late Directory dir;
  final clients = <DBusClient>[];

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('kapy-bus');
    bus = DBusServer();
    address = await bus.listenAddress(DBusAddress.unix(dir: dir));
  });

  tearDown(() async {
    for (final client in clients) {
      await client.close();
    }
    clients.clear();
    await bus.close();
    dir.deleteSync(recursive: true);
  });

  DBusClient client() {
    final c = DBusClient(address);
    clients.add(c);
    return c;
  }

  test('notifications reach the server as the spec has them, and its '
      'buttons and closing come back', () async {
    final service = client();
    await service.requestName('org.freedesktop.Notifications');
    final server = _Server();
    await service.registerObject(server);

    final notifications = DbusNotifications(client: client());
    expect(await notifications.capabilities(), {
      'actions',
      'persistence',
      'body-markup',
    });
    final actions = <(int, String)>[];
    final closings = <(int, NoticeClosed)>[];
    final tokens = <(int, String)>[];
    var serverChanges = 0;
    notifications.actions.listen(actions.add);
    notifications.serverChanged.listen((_) => serverChanges++);
    notifications.activationTokens.listen(tokens.add);
    notifications.closed.listen(closings.add);
    // Let the match rules reach the bus.
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final id = await notifications.show(
      const DesktopNotice(
        title: 'Recording, 0:12',
        body: 'Q&A <with> Priya',
        actions: [('off-the-record', 'Off the record'), ('stop', 'Stop')],
        urgency: NoticeUrgency.critical,
        resident: true,
      ),
      replaces: 7,
    );
    expect(id, 1);
    final sent = server.notified.single;
    expect(sent[0].asString(), 'Kapy Notes');
    expect(sent[1].asUint32(), 7);
    expect(sent[3].asString(), 'Recording, 0:12');
    expect(sent[4].asString(), 'Q&amp;A &lt;with&gt; Priya');
    expect(sent[5].asStringArray(), [
      'off-the-record',
      'Off the record',
      'stop',
      'Stop',
    ]);
    final hints = sent[6].asStringVariantDict();
    expect(hints['urgency'], const DBusByte(2));
    expect(hints['resident'], const DBusBoolean(true));
    expect(hints['desktop-entry'], const DBusString('com.kapybara.kapynotes'));
    expect(sent[7].asInt32(), 0, reason: 'never expires');

    await service.emitSignal(
      path: DBusObjectPath('/org/freedesktop/Notifications'),
      interface: 'org.freedesktop.Notifications',
      name: 'ActivationToken',
      values: [DBusUint32(id), const DBusString('token-1')],
    );
    await service.emitSignal(
      path: DBusObjectPath('/org/freedesktop/Notifications'),
      interface: 'org.freedesktop.Notifications',
      name: 'ActionInvoked',
      values: [DBusUint32(id), const DBusString('stop')],
    );
    await service.emitSignal(
      path: DBusObjectPath('/org/freedesktop/Notifications'),
      interface: 'org.freedesktop.Notifications',
      name: 'NotificationClosed',
      values: [DBusUint32(id), DBusUint32(2)],
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(tokens, [(1, 'token-1')]);
    expect(actions, [(1, 'stop')]);
    expect(closings, [(1, NoticeClosed.dismissed)]);

    await notifications.show(
      const DesktopNotice(title: 'Deleted', transient: true),
    );
    final transient = server.notified.last;
    expect(
      transient[6].asStringVariantDict()['transient'],
      const DBusBoolean(true),
    );
    expect(transient[7].asInt32(), -1);
    await notifications.close(1);
    expect(server.closed, [1]);

    expect(serverChanges, 0);
    await service.releaseName('org.freedesktop.Notifications');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(serverChanges, 1, reason: 'the server went away');
  });

  test('no notification server: no capabilities, and showing throws', () async {
    final notifications = DbusNotifications(client: client());
    expect(await notifications.capabilities(), isEmpty);
    expect(
      notifications.show(const DesktopNotice(title: 'x')),
      throwsA(anything),
    );
  });

  test('a dconf write reaches the switch for Kapy Notes’ notifications when '
      'it is under the app’s folder, or a folder above it is reset', () {
    const app =
        '/org/gnome/desktop/notifications/application/com-kapybara-kapynotes/';
    bool touches(String prefix, List<String> changes) =>
        DbusNotifications.touchesSettings(prefix, changes);
    expect(touches(app, ['enable']), isTrue);
    expect(touches('${app}enable', ['']), isTrue);
    expect(
      touches('/org/gnome/desktop/notifications/', ['application/']),
      isTrue,
    );
    expect(
      touches('/org/gnome/desktop/notifications/application/', ['']),
      isTrue,
    );
    expect(touches('/org/gnome/', ['']), isTrue);
    expect(
      touches('/org/gnome/desktop/notifications/application/', [
        'org-gnome-nautilus/enable',
      ]),
      isFalse,
    );
    expect(
      touches('/org/gnome/desktop/notifications/', ['show-banners']),
      isFalse,
    );
    expect(touches('/org/gnome/desktop/notifications', ['']), isFalse);
  });

  test('logind: sleep is held off with a delay lock, and PrepareForSleep '
      'comes through', () async {
    final service = client();
    await service.requestName('org.freedesktop.login1');
    final logind = _Logind();
    await service.registerObject(logind);

    final sleep = LogindSleep(bus: client);
    final heard = <bool>[];
    final watching = sleep.sleeping.listen(heard.add);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await sleep.hold();
    expect(logind.inhibits.single, [
      'sleep',
      'Kapy Notes',
      'Closing a meeting recording',
      'delay',
    ]);
    await sleep.hold();
    expect(logind.inhibits, hasLength(1), reason: 'held once');
    for (final going in [true, false]) {
      await logind.emitSignal(
        'org.freedesktop.login1.Manager',
        'PrepareForSleep',
        [DBusBoolean(going)],
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(heard, [true, false]);
    sleep.release();
    await sleep.hold();
    expect(logind.inhibits, hasLength(2));
    sleep.release();
    await watching.cancel();
  });

  test('logind: no hold where PrepareForSleep can\'t be heard', () async {
    final service = client();
    await service.requestName('org.freedesktop.login1');
    final logind = _Logind();
    await service.registerObject(logind);

    var hears = false;
    final sleep = LogindSleep(bus: client, hears: () async => hears);
    await sleep.hold();
    expect(logind.inhibits, isEmpty);
    sleep.release();
    hears = true;
    await sleep.hold();
    expect(logind.inhibits, hasLength(1));
    sleep.release();
  });

  test('logind missing: holding does nothing and nothing throws', () async {
    final sleep = LogindSleep(bus: client);
    final watching = sleep.sleeping.listen((_) {});
    await sleep.hold();
    sleep.release();
    await watching.cancel();
  });
}
