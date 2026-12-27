import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/audio/dictation.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ask_bar.dart';
import 'package:material_ui/material_ui.dart';

import 'audio/dictation_test.dart' show FakeMicrophone, FakeTranscriber;
import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// The ask box on a 375 point phone with Apple Intelligence chosen and a
/// question typed (KAP-1010): at the usual text size the name sits whole
/// beside the attach, mic and Send buttons, and at 2× it takes a line of its
/// own. Light and dark.
void main() {
  setUpAll(loadTestFonts);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  for (final dark in [false, true]) {
    final shade = dark ? 'dark' : 'light';
    for (final (name, scale) in [('usual', 1.0), ('large', 2.0)]) {
      testWidgets('the ask box at 375, $name text, $shade', (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        const size = Size(375, 812);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final dictation = DictationController(
          recorder: FakeMicrophone.new,
          device: FakeTranscriber('device'),
        );
        addTearDown(dictation.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? KapyTheme.dark() : KapyTheme.light(),
            debugShowCheckedModeBanner: false,
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(scale),
                padding: const EdgeInsets.only(top: 47, bottom: 34),
              ),
              child: Scaffold(
                body: KapyAskBox(
                  kapyAi: FakeKapyAi(pro: true),
                  dictation: dictation,
                  words: 'What is on my list today?',
                  matches: (_, _, _, _) => const SizedBox.shrink(),
                  onDone: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/kapy_ask_box_apple_${name}_$shade.png'),
        );
      });
    }
  }
}
