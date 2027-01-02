import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/diagnostics/crash_box.dart';
import 'package:kapy_notes/diagnostics/crash_offer.dart';
import 'package:kapy_notes/diagnostics/crash_text.dart';
import 'package:kapy_notes/sync/contact.dart';
import 'package:kapy_notes/ui/contact_form.dart';
import 'package:kapy_notes/ui/touch_sheet.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

const _ada = ContactPerson(
  email: 'ada@example.com',
  name: 'Ada',
  token: 'session-token',
);

CrashReport _report(String system, String os) {
  return crashFromError(
    kind: 'closed',
    error: StateError('closed'),
    stack: StackTrace.fromString(
      '#0 open (package:kapy_notes/app.dart:120:4)\n'
      '#1 frame (package:kapy_notes/note_editor.dart:40:1)',
    ),
    system: system,
    version: '1.44.0',
    os: os,
    build: 'a1b2c3d4e5f67890',
    id: '33333333-3333-4333-8333-333333333333',
  ).copyWith(
    quiet: const [
      CrashQuiet(
        type: 'FormatException',
        code: 'unknown',
        count: 2,
        frames: [CrashFrame(module: 'note_editor.dart', offset: '28')],
      ),
    ],
  );
}

CrashBox _box(CrashReport report) {
  final dir = Directory.systemTemp.createTempSync('crash-shot-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final box = CrashBox(
    directory: dir,
    system: report.system,
    version: report.version,
    os: report.os,
  );
  box.add(report);
  box.quiet.addAll(report.quiet);
  return box;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (Platform.environment['CRASH_SHOTS'] != '1') return;
    await loadTestFonts();
  });

  testWidgets('writes the crash pictures', (tester) async {
    final dir = Directory(
      '${Platform.environment['HOME']}/.capy/work/KAP-1133/shots',
    );
    dir.createSync(recursive: true);
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    addTearDown(tester.view.reset);

    Future<void> shot(String name) async {
      await tester.pump(const Duration(milliseconds: 300));
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('crash-shot')),
      );
      final image = await tester.runAsync(
        () => boundary.toImage(pixelRatio: 2),
      );
      final bytes = await tester.runAsync(
        () => image!.toByteData(format: ui.ImageByteFormat.png),
      );
      File('${dir.path}/$name.png').writeAsBytesSync(
        bytes!.buffer.asUint8List(),
      );
    }

    Future<void> card({
      required String name,
      required bool phone,
      required bool dark,
      required bool details,
    }) async {
      final system = phone ? 'iphone' : 'mac';
      final os = phone ? '18.2' : '15.2';
      AppPlatform.debugTargetPlatformOverride = phone
          ? TargetPlatform.iOS
          : TargetPlatform.macOS;
      tester.view.physicalSize = phone
          ? const Size(390, 844)
          : const Size(1100, 760);
      tester.view.devicePixelRatio = 1;
      final report = _report(system, os);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('crash-shot'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dark ? KapyTheme.dark() : KapyTheme.light(),
            home: CrashOffer(
              held: () => false,
              box: _box(report),
              onSend: (_) async {},
              child: const _NotesBehind(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Kapy Notes closed unexpectedly'), findsOneWidget);
      if (details) {
        await tester.tap(find.byKey(const ValueKey('crash-see')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('What we’ll send'), findsOneWidget);
      }
      await shot(name);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }

    Future<void> bug({
      required String name,
      required bool phone,
      required bool dark,
    }) async {
      AppPlatform.debugTargetPlatformOverride = phone
          ? TargetPlatform.iOS
          : TargetPlatform.macOS;
      tester.view.physicalSize = phone
          ? const Size(390, 844)
          : const Size(1100, 760);
      tester.view.devicePixelRatio = 1;
      final lines = crashLines(
        _report(phone ? 'iphone' : 'mac', phone ? '18.2' : '15.2'),
      );
      var opened = false;
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('crash-shot'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dark ? KapyTheme.dark() : KapyTheme.light(),
            home: Builder(
              builder: (context) {
                if (!opened) {
                  opened = true;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    showSheetOrDialog<void>(
                      context,
                      builder: (asSheet) => ContactForm(
                        asSheet: asSheet,
                        person: _ada,
                        drafts: MemoryContactDrafts(),
                        readVersion: () async => '1.44.0',
                        send: (_) async => ContactOutcome.sent,
                        bugDetails: () => lines,
                        sendBugDetails: ({String? token}) async {},
                      ),
                    );
                  });
                }
                return const _NotesBehind();
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Include what went wrong'), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('contact-message')),
          matching: find.byType(TextField),
        ),
        'The list jumps when I open a note.',
      );
      await tester.pump();
      await shot(name);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }

    await card(name: 'card-phone-light', phone: true, dark: false, details: false);
    await card(name: 'card-phone-dark', phone: true, dark: true, details: false);
    await card(name: 'card-computer-light', phone: false, dark: false, details: false);
    await card(name: 'card-computer-dark', phone: false, dark: true, details: false);
    await card(name: 'sent-phone-light', phone: true, dark: false, details: true);
    await card(name: 'sent-phone-dark', phone: true, dark: true, details: true);
    await card(name: 'sent-computer-light', phone: false, dark: false, details: true);
    await card(name: 'sent-computer-dark', phone: false, dark: true, details: true);
    await bug(name: 'bug-phone-light', phone: true, dark: false);
    await bug(name: 'bug-phone-dark', phone: true, dark: true);
    await bug(name: 'bug-computer-light', phone: false, dark: false);
    await bug(name: 'bug-computer-dark', phone: false, dark: true);
  }, skip: Platform.environment['CRASH_SHOTS'] != '1');
}

class _NotesBehind extends StatelessWidget {
  const _NotesBehind();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.fromLTRB(28, 40, 28, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Notes', style: TextRole.title.style(palette)),
            const SizedBox(height: 22),
            for (final title in const ['Today', 'Shopping', 'Ideas'])
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Text(
                  title,
                  style: chromeStyle(
                    size: 17,
                    line: 22,
                    weight: AppWeight.regular,
                    color: palette.textPrimary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
