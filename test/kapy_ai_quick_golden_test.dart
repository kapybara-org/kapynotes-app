import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_attach.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ask_bar.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_quick.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// The composer with a photo attached and nothing typed, its quick options
/// over it (KAP-980), on a phone, a tablet and a computer, light and dark;
/// and Add to a note's picker, as a computer's dialog and a phone's sheet.

final _now = DateTime(2026, 12, 25, 16, 40);

final _photo = KapyAttachment(
  kind: KapyAttachmentKind.picture,
  hash: 'a' * 64,
  name: 'IMG_2041.jpg',
  mime: 'image/jpeg',
  bytes: 10,
);

FakeKapyAi _ai() => FakeKapyAi(
  pro: true,
  usage: CloudUsage(remaining: 412, limit: 500, resetsAt: DateTime(2026, 12)),
)..set(model: KapyModel.cloud);

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

/// The photo's own picture, so its chip shows it: a sunset, drawn.
Future<File> _photoFile() async {
  final recorder = ui.PictureRecorder();
  const side = 64.0;
  Canvas(recorder)
    ..drawRect(
      const Rect.fromLTWH(0, 0, side, side),
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, const Offset(0, side), [
          const Color(0xFF5B7FBF),
          const Color(0xFFF2A65A),
        ]),
    )
    ..drawCircle(
      const Offset(side / 2, side * 0.7),
      side / 5,
      Paint()..color = const Color(0xFFFFE08A),
    )
    ..drawRect(
      const Rect.fromLTWH(0, side * 0.75, side, side / 4),
      Paint()..color = const Color(0xFF2F5D50),
    );
  final image = await recorder.endRecording().toImage(64, 64);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  final dir = await Directory.systemTemp.createTemp('kapy_quick_golden');
  return File('${dir.path}/IMG_2041.png')
    ..writeAsBytesSync(png!.buffer.asUint8List());
}

Future<void> _attachPhoto(WidgetTester tester, FakeKapyAi ai) async {
  final file = await tester.runAsync(_photoFile);
  addTearDown(() => file!.parent.deleteSync(recursive: true));
  ai.attachmentFiles[_photo.hash] = file!;
  final context = tester.element(find.byType(Scaffold).first);
  final pixels = (18 * MediaQuery.devicePixelRatioOf(context)).ceil();
  await tester.runAsync(
    () => precacheImage(
      ResizeImage.resizeIfNeeded(pixels, null, FileImage(file)),
      context,
    ),
  );
  debugKapyAttachPicker = (context, source) async => [
    XFile('/tmp/IMG_2041.jpg'),
  ];
  ai.attachBatches.add(KapyAttachBatch(attached: [_photo]));
  final attach = find.byKey(const ValueKey('kapy-ai-attach'));
  await tester.tap(
    attach.evaluate().isEmpty
        ? find.byKey(const ValueKey('kapy-ai-add'))
        : attach,
  );
  await tester.pumpAndSettle();
  if (find.text('Photos').evaluate().isNotEmpty) {
    await tester.tap(find.text('Photos'));
    await tester.pumpAndSettle();
  }
}

Note _note(String id, String title, DateTime at) =>
    Note(id: id, body: '$title\nwords', createdAt: at, updatedAt: at);

final _today = [
  _note('t1', 'Standup', DateTime(2026, 12, 25, 9, 30)),
  _note('t2', 'Groceries', DateTime(2026, 12, 25, 15, 5)),
];
final _latest = [
  _note('o1', 'Reading list', DateTime(2026, 12, 24, 20)),
  _note('o2', 'Trip to Goa', DateTime(2026, 12, 20, 9)),
  _note('o3', 'Flat lease', DateTime(2026, 12, 12, 9)),
];

KapyNoteSource get _source =>
    (today: _today, latest: _latest, search: (query) => const [], now: _now);

void main() {
  setUpAll(loadTestFonts);
  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    debugKapyAttachPicker = null;
  });

  for (final dark in [false, true]) {
    final shade = dark ? 'dark' : 'light';
    ThemeData theme() => dark ? KapyTheme.dark() : KapyTheme.light();

    for (final (device, platform, size) in [
      ('computer', TargetPlatform.macOS, const Size(420, 560)),
      ('tablet', TargetPlatform.iOS, const Size(420, 640)),
    ]) {
      testWidgets('the panel on a $device, $shade', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final ai = _ai();
        final controller = KapyAiPanelController()..open();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme(),
            debugShowCheckedModeBanner: false,
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(
                  size: device == 'tablet' ? const Size(1024, 768) : size,
                ),
                child: Builder(
                  builder: (context) => ColoredBox(
                    color: context.palette.sidebarBackground,
                    child: Center(
                      child: SizedBox(
                        width: 380,
                        height: size.height - 40,
                        child: KapyAiPanel(
                          kapyAi: ai,
                          controller: controller,
                          noteOf: (id) => (title: 'Note', archived: false),
                          onOpenNote: (_) {},
                          onManageAccounts: () {},
                          onClose: () {},
                          onFilesToNote:
                              (context, files, {required newNote}) async =>
                                  null,
                          now: () => _now,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await _attachPhoto(tester, ai);
        await _settle(tester);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/kapy_ai_quick_${device}_$shade.png'),
        );
      });
    }

    testWidgets('the ask box on a phone, $shade', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      const size = Size(393, 852);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ai = _ai();
      await tester.pumpWidget(
        MaterialApp(
          theme: theme(),
          debugShowCheckedModeBanner: false,
          home: MediaQuery(
            data: const MediaQueryData(
              size: size,
              padding: EdgeInsets.only(top: 62, bottom: 34),
            ),
            child: Scaffold(
              extendBody: true,
              body: KapyAskBox(
                kapyAi: ai,
                matches: (_, _, _, _) => const SizedBox.shrink(),
                onDone: (_) {},
                onFilesToNote: (context, files, {required newNote}) async =>
                    null,
              ),
              bottomNavigationBar: const SizedBox(height: 86),
            ),
          ),
        ),
      );
      await _attachPhoto(tester, ai);
      await _settle(tester);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/kapy_ai_quick_phone_$shade.png'),
      );
    });

    for (final (device, platform, size) in [
      ('computer', TargetPlatform.macOS, const Size(560, 560)),
      ('phone', TargetPlatform.iOS, const Size(393, 852)),
    ]) {
      testWidgets("Add to a note's picker on a $device, $shade", (
        tester,
      ) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme(),
            debugShowCheckedModeBanner: false,
            home: const Scaffold(),
          ),
        );
        showKapyNotePicker(
          tester.element(find.byType(Scaffold)),
          source: _source,
        );
        await tester.pumpAndSettle();
        await _settle(tester);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            'goldens/kapy_ai_quick_picker_${device}_$shade.png',
          ),
        );
      });
    }
  }
}
