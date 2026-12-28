import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/startup_log.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(StartupLog.channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(StartupLog.channel, null);
      AppPlatform.debugTargetPlatformOverride = null;
    });
  });

  test('Windows marks each stage by name', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;

    StartupLog.mark('notes-loaded');
    await Future<void>.delayed(Duration.zero);

    expect(calls.single.method, 'mark');
    expect(calls.single.arguments, 'notes-loaded');
  });

  test('a Mac debug build marks each stage too, for the login launch '
      'probe', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;

    StartupLog.mark('desktop-ready');
    await Future<void>.delayed(Duration.zero);

    expect(calls.single.method, 'mark');
    expect(calls.single.arguments, 'desktop-ready');
  });

  test('Linux writes nothing', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    StartupLog.mark('main');
    await Future<void>.delayed(Duration.zero);

    expect(calls, isEmpty);
  });

  test('a runner that cannot log never stops start-up', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    messenger.setMockMethodCallHandler(StartupLog.channel, (call) async {
      throw PlatformException(code: 'broken');
    });

    StartupLog.mark('main');
    await Future<void>.delayed(Duration.zero);
  });
}
