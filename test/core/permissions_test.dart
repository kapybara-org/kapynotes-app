import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/core/platform.dart';

const _channel = MethodChannel('kapynotes/permissions');

/// Runs the channel's `read` through [handler], counting each call.
class _Runner {
  _Runner(Future<Object?> Function() handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          expect(call.method, 'read');
          calls++;
          return handler();
        });
  }

  int calls = 0;
}

_Runner _answer(Object? reply) => _Runner(() async => reply);

void _on(TargetPlatform platform) {
  AppPlatform.debugTargetPlatformOverride = platform;
}

const _everything = {
  'microphone': 'allowed',
  'speechRecognition': 'denied',
  'camera': 'notAsked',
  'reminders': 'restricted',
  'calendars': 'denied',
  'appleNotes': 'allowed',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  group('read', () {
    test('the Mac has all six, with the channel\'s words as states', () async {
      _on(TargetPlatform.macOS);
      _answer(_everything);
      expect(await const Permissions().read(), {
        AppPermission.microphone: PermissionState.allowed,
        AppPermission.speechRecognition: PermissionState.denied,
        AppPermission.camera: PermissionState.notAsked,
        AppPermission.reminders: PermissionState.restricted,
        AppPermission.calendars: PermissionState.denied,
        AppPermission.appleNotes: PermissionState.allowed,
      });
    });

    test(
      'an iPhone has all but Apple Notes, whatever the runner says',
      () async {
        _on(TargetPlatform.iOS);
        _answer(_everything);
        expect((await const Permissions().read()).keys, [
          AppPermission.microphone,
          AppPermission.speechRecognition,
          AppPermission.camera,
          AppPermission.reminders,
          AppPermission.calendars,
        ]);
      },
    );

    test('Android has the microphone, camera and calendars', () async {
      _on(TargetPlatform.android);
      _answer(_everything);
      expect(await const Permissions().read(), {
        AppPermission.microphone: PermissionState.allowed,
        AppPermission.camera: PermissionState.notAsked,
        AppPermission.calendars: PermissionState.denied,
      });
    });

    test('Windows and Linux make no call and list nothing', () async {
      for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
        _on(platform);
        final runner = _answer(_everything);
        expect(await const Permissions().read(), isEmpty);
        expect(runner.calls, 0, reason: '$platform asked the runner');
      }
    });

    test('a permission the runner left out or garbled is left out', () async {
      _on(TargetPlatform.macOS);
      _answer({'microphone': 'allowed', 'camera': 'maybe', 'reminders': 3});
      expect(await const Permissions().read(), {
        AppPermission.microphone: PermissionState.allowed,
      });
    });

    test(
      'a runner that fails, or isn\'t there, leaves the list empty',
      () async {
        _on(TargetPlatform.macOS);
        _Runner(() async => throw PlatformException(code: 'failed'));
        expect(await const Permissions().read(), isEmpty);

        _answer(null);
        expect(await const Permissions().read(), isEmpty);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(_channel, null);
        expect(await const Permissions().read(), isEmpty);
      },
    );
  });

  group('openSettings', () {
    test('the Mac opens the matching Privacy pane', () async {
      _on(TargetPlatform.macOS);
      final opened = <Uri>[];
      final permissions = Permissions(
        launcher: (uri) async {
          opened.add(uri);
          return true;
        },
      );
      for (final permission in AppPermission.values) {
        expect(await permissions.openSettings(permission), isTrue);
      }
      const base = 'x-apple.systempreferences:com.apple.preference.security?';
      expect(opened.map((uri) => uri.toString()), [
        '${base}Privacy_Microphone',
        '${base}Privacy_SpeechRecognition',
        '${base}Privacy_Camera',
        '${base}Privacy_Reminders',
        '${base}Privacy_Calendars',
        '${base}Privacy_Automation',
      ]);
    });

    test('a pane that will not open answers false', () async {
      _on(TargetPlatform.macOS);
      expect(
        await Permissions(
          launcher: (_) async => false,
        ).openSettings(AppPermission.camera),
        isFalse,
      );
      expect(
        await Permissions(
          launcher: (_) async => throw PlatformException(code: 'nope'),
        ).openSettings(AppPermission.camera),
        isFalse,
      );
    });

    test(
      'a phone opens the app\'s own page, and only for its permissions',
      () async {
        var opened = 0;
        for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
          _on(platform);
          final permissions = Permissions(
            launcher: (_) async => fail('a phone opened a link'),
            appSettings: () async => opened++,
          );
          expect(
            await permissions.openSettings(AppPermission.microphone),
            isTrue,
          );
          expect(
            await permissions.openSettings(AppPermission.calendars),
            isTrue,
          );
          expect(
            await permissions.openSettings(AppPermission.appleNotes),
            isFalse,
          );
        }
        expect(opened, 4);
      },
    );

    test('Windows and Linux open nothing', () async {
      for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
        _on(platform);
        final permissions = Permissions(
          launcher: (_) async => fail('opened a link'),
          appSettings: () async => fail('opened settings'),
        );
        expect(
          await permissions.openSettings(AppPermission.microphone),
          isFalse,
        );
      }
    });
  });
}
