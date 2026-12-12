import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/system_transparency.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('Reduce Transparency', () {
    testWidgets("reads iOS's setting once and follows each change after", (
      tester,
    ) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemTransparency.channel,
        (call) async => call.method == 'reduceTransparency' ? true : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          SystemTransparency.channel,
          null,
        ),
      );
      final transparency = SystemTransparency();
      addTearDown(transparency.dispose);
      await transparency.start();
      expect(transparency.value, isTrue);

      Future<void> changed(bool on) => messenger.handlePlatformMessage(
        SystemTransparency.channel.name,
        SystemTransparency.channel.codec.encodeMethodCall(
          MethodCall('changed', on),
        ),
        (_) {},
      );
      await changed(false);
      expect(transparency.value, isFalse);
      await changed(true);
      expect(transparency.value, isTrue);
    });

    testWidgets('is off where no platform answers', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemTransparency.channel,
        (call) async => throw MissingPluginException(),
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemTransparency.channel,
          null,
        ),
      );
      final transparency = SystemTransparency();
      addTearDown(transparency.dispose);
      await transparency.start();
      expect(transparency.value, isFalse);
    });

    testWidgets('rebuilds what reads it when it changes, and is off with '
        'no scope above', (tester) async {
      final transparency = SystemTransparency();
      addTearDown(transparency.dispose);
      final seen = <bool>[];
      final reader = Builder(
        builder: (context) {
          seen.add(SystemTransparency.reducedOf(context));
          return const SizedBox();
        },
      );
      await tester.pumpWidget(reader);
      expect(seen, [false]);

      await tester.pumpWidget(
        SystemTransparencyScope(notifier: transparency, child: reader),
      );
      transparency.value = true;
      await tester.pump();
      expect(seen, [false, false, true]);
    });
  });
}
