import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/diagnostics/crash_box.dart';
import 'package:kapy_notes/diagnostics/crash_offer.dart';
import 'package:kapy_notes/diagnostics/crash_text.dart';
import 'package:kapy_notes/sync/contact.dart';
import 'package:kapy_notes/ui/contact_form.dart';
import 'package:material_ui/material_ui.dart';

const _phrase = 'unique-phrase-z9q';

CrashReport _report() {
  return crashFromError(
    kind: 'closed',
    error: FormatException('title $_phrase'),
    stack: StackTrace.fromString(
      '#0 bad (file:///home/$_phrase/notes.md:3:1)\n'
      '#1 keep (package:kapynotes/app.dart:9:1)',
    ),
    system: 'linux',
    version: '1.44.0',
    os: '6.8.0',
    id: '33333333-3333-4333-8333-333333333333',
  );
}

CrashBox _box() {
  final dir = Directory.systemTemp.createTempSync('crash-offer-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final box = CrashBox(
    directory: dir,
    system: 'linux',
    version: '1.44.0',
    os: '6.8.0',
  );
  box.add(_report());
  return box;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the card is once, and what is sent has no note text', (tester) async {
    final box = _box();
    final sent = <CrashReport>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: CrashOffer(
          held: () => false,
          box: box,
          onSend: (report) async {
            sent.add(report);
          },
          child: const Text('home'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Kapy Notes closed unexpectedly'), findsOneWidget);
    expect(find.textContaining(_phrase), findsNothing);
    final title = tester.getRect(find.text('Kapy Notes closed unexpectedly'));
    final write = tester.getRect(find.text('Let us write back'));
    final later = tester.getRect(find.text('Not now'));
    final see = tester.getRect(find.text('See what’s sent'));
    final send = tester.getRect(find.byKey(const ValueKey('crash-send')));
    final sw = tester.getRect(find.byKey(const ValueKey('compact-switch-indicator')));
    expect(write.left, closeTo(title.left, 0.5));
    expect(later.left, closeTo(title.left, 0.5));
    expect(see.right, closeTo(send.right, 0.5));
    expect(sw.right, closeTo(send.right, 0.5));

    await tester.tap(find.byKey(const ValueKey('crash-see')));
    await tester.pump();
    expect(find.text('What we’ll send'), findsOneWidget);
    expect(find.textContaining('app.dart'), findsOneWidget);
    expect(find.textContaining(_phrase), findsNothing);
    expect(find.textContaining('file:'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('crash-see')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('crash-later')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(box.pending, isEmpty);
    expect(find.text('Kapy Notes closed unexpectedly'), findsNothing);
    expect(sent, isEmpty);
  });

  testWidgets('a held card waits, then sends without the phrase', (tester) async {
    final box = _box();
    var held = true;
    final sent = <CrashReport>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: CrashOffer(
          held: () => held,
          box: box,
          onSend: (report) async {
            sent.add(report);
            await box.queue(report);
          },
          child: const Text('home'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Kapy Notes closed unexpectedly'), findsNothing);

    held = false;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Kapy Notes closed unexpectedly'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('crash-send')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(sent, hasLength(1));
    expect(crashBytes(sent.single), isNot(contains(_phrase)));
    expect(box.pending, isEmpty);
    expect(box.queued, hasLength(1));
  });

  testWidgets('a bug report can include the same details, and hide them', (
    tester,
  ) async {
    final lines = crashLines(_report())
      ..add('  note_editor.dart + 28')
      ..add('  note_editor.dart + 28');
    String? sentToken;
    var calls = 0;
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: ContactForm(
            asSheet: false,
            drafts: MemoryContactDrafts(),
            readVersion: () async => '1.44.0',
            send: (_) async => ContactOutcome.sent,
            bugDetails: () => lines,
            sendBugDetails: ({String? token}) async {
              calls += 1;
              sentToken = token;
            },
            person: const ContactPerson(
              email: 'ada@example.com',
              name: 'Ada',
              token: 'session-token',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Include what went wrong'), findsOneWidget);
    expect(find.textContaining(_phrase), findsNothing);

    await tester.tap(find.byKey(const ValueKey('bug-see')));
    await tester.pump();
    expect(find.textContaining('app.dart'), findsOneWidget);
    expect(find.textContaining(_phrase), findsNothing);

    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('contact-message')),
        matching: find.byType(TextField),
      ),
      'The list jumps.',
    );
    await tester.ensureVisible(find.text('Send'));
    await tester.pump();
    await tester.tap(find.text('Send'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls, 1);
    expect(sentToken, 'session-token');
  });
}
