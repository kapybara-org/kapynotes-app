import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/system_share.dart';

void answerWith(Future<Object?> Function(MethodCall) handler) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemShare.channel, handler);
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemShare.channel, null),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  test('text goes over with its subject and the button it came from', () async {
    late MethodCall seen;
    answerWith((call) async {
      seen = call;
      return true;
    });

    final outcome = await SystemShare.shareText(
      'Buy milk',
      subject: 'Shopping',
      from: const Rect.fromLTWH(10, 20, 30, 40),
    );

    expect(outcome, SystemShareOutcome.shared);
    expect(seen.method, 'text');
    final arguments = seen.arguments as Map;
    expect(arguments['text'], 'Buy milk');
    expect(arguments['subject'], 'Shopping');
    expect(arguments['from'], {'x': 10, 'y': 20, 'width': 30, 'height': 40});
  });

  test('a file goes over with its type and name', () async {
    late MethodCall seen;
    answerWith((call) async {
      seen = call;
      return true;
    });

    final outcome = await SystemShare.shareFile(
      '/tmp/export/Picture.png',
      mimeType: 'image/png',
      suggestedName: 'Picture.png',
    );

    expect(outcome, SystemShareOutcome.shared);
    expect(seen.method, 'file');
    final arguments = seen.arguments as Map;
    expect(arguments['path'], '/tmp/export/Picture.png');
    expect(arguments['mimeType'], 'image/png');
    expect(arguments['suggestedName'], 'Picture.png');
    expect(arguments['from'], isNull);
  });

  test('false back means the sheet closed with nothing picked', () async {
    answerWith((call) async => false);
    expect(await SystemShare.shareText('a'), SystemShareOutcome.cancelled);
  });

  test('nothing back is a cancel too', () async {
    answerWith((call) async => null);
    expect(
      await SystemShare.shareFile('/tmp/a.md', mimeType: 'text/markdown'),
      SystemShareOutcome.cancelled,
    );
  });

  test('a platform that tried and could not is a failure', () async {
    answerWith((call) async => throw PlatformException(code: 'missing'));
    expect(
      await SystemShare.shareFile('/tmp/a.md', mimeType: 'text/markdown'),
      SystemShareOutcome.failed,
    );
  });

  test('no handler at all is unsupported, not a failure', () async {
    expect(await SystemShare.shareText('a'), SystemShareOutcome.unsupported);
  });

  test('offered on the phones, the Mac and Windows, not on Linux', () {
    final offered = {
      for (final platform in [
        TargetPlatform.iOS,
        TargetPlatform.android,
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ])
        platform: () {
          AppPlatform.debugTargetPlatformOverride = platform;
          return SystemShare.isOffered;
        }(),
    };
    expect(offered, {
      TargetPlatform.iOS: true,
      TargetPlatform.android: true,
      TargetPlatform.macOS: true,
      TargetPlatform.windows: true,
      TargetPlatform.linux: false,
    });
  });
}
