import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/core/keyring.dart';
import 'package:kapy_notes/core/linux_desktop.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/sync/key_store.dart';

import 'ai_fakes.dart';

/// A keystore with no keyring behind it, as libsecret is on a Linux
/// session without one: every read is one too many.
class _NoKeyring implements SecureStore {
  final asked = <String>[];

  @override
  Future<String?> read(String key) async {
    asked.add('read $key');
    throw StateError('no keyring');
  }

  @override
  Future<void> write(String key, String value) async {
    asked.add('write $key');
    throw StateError('no keyring');
  }

  @override
  Future<void> delete(String key) async {
    asked.add('delete $key');
    throw StateError('no keyring');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Kapy AI reads no keystore entry before the launch has looked for a '
      'keyring, however early something asks about its models', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    KeyringStatus.debugReset();
    addTearDown(KeyringStatus.debugReset);
    final order = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(LinuxDesktop.channel, (call) async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      order.add(call.method);
      return call.method == 'hasKeyring' ? false : null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(LinuxDesktop.channel, null),
    );
    final keystore = _NoKeyring();
    final store = MemoryStore();
    final ai = KapyAiController(
      store: store,
      notes: await notesWith([], store: store),
      device: FakeDeviceModel(),
      token: () => null,
      client: MockClient((_) async => http.Response('{}', 404)),
      secrets: ForgivingSecureStore(keystore, status: KeyringStatus.instance),
      environment: const {},
    );
    addTearDown(ai.dispose);

    // What the bar above a page reads while it is first built.
    ai.device;
    await ai.ready();

    expect(order, ['hasKeyring']);
    expect(KeyringStatus.instance.available, isFalse);
    expect(
      keystore.asked,
      isEmpty,
      reason: 'with no keyring, libsecret ends the app on a read',
    );
  });
}
