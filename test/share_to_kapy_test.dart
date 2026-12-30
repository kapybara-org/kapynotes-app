import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/quick_capture.dart';
import 'package:kapy_notes/core/share_inbox.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/instant_capture.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_attach.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'support/ask_bar.dart';
import 'test_fonts.dart';

/// Photos, videos and audio shared from another app, in the app: Kapy AI
/// opens on a new question with them, whatever was on screen, once nothing
/// the person must finish first is over the page.

class ShareTestStore extends LocalStore {
  ShareTestStore() : super(fileName: 'share-to-kapy-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

late ShareTestStore store;
late NotesStore notes;
late LayoutPrefs prefs;
late FakeKapyAi ai;
late Directory root;
late ShareInbox inbox;

const _windowMaterial = MethodChannel('kapynotes/window_material');

const _phone = Size(393, 852);

/// A share as the platform leaves it in the inbox.
void _share(
  String id,
  List<(String, String)> files, {
  int over = 0,
  int unread = 0,
  List<String> tooBig = const [],
  String? words,
  String? into,
  Map<String, Object?> text = const {},
}) {
  final dir = Directory('${root.path}/$id')..createSync(recursive: true);
  for (final (name, _) in files) {
    File('${dir.path}/$name').writeAsBytesSync([1, 2, 3]);
  }
  File('${dir.path}/share.json').writeAsStringSync(
    jsonEncode({
      'version': 1,
      'files': [
        for (final (name, mime) in files) {'file': name, 'mime': mime},
      ],
      'over': over,
      'unread': unread,
      'tooBig': tooBig,
      'words': ?words,
      'into': ?into,
      ...text,
    }),
  );
}

bool get _waiting => root.listSync().any(
  (entry) =>
      !entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty).startsWith('.'),
);

/// Lets the inbox's reads and deletes, which are real files, finish, and
/// with [until], goes on, for as long as a few seconds, until it holds.
Future<void> _settleUntil(WidgetTester tester, bool Function() until) async {
  for (var i = 0; i < 100 && !until(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  await _settle(tester);
}

/// Lets the inbox's reads and deletes, which are real files, finish.
Future<void> _settle(WidgetTester tester, {int rounds = 40}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

Future<void> _pump(
  WidgetTester tester, {
  Size size = _phone,
  TargetPlatform platform = TargetPlatform.android,
  bool firstRun = false,
  bool settle = true,
}) async {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  if (!firstRun) store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await notes.load();
  prefs.load();
  final shortcuts = ShortcutPrefs(store)..load();
  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store),
      prefs: prefs,
      shortcuts: shortcuts,
      kapyAi: ai,
    ),
  );
  if (settle) await tester.pumpAndSettle();
}

/// The inbox, holding the answer of the next look for a share until
/// [gate] completes: the look has listed the folder, and anything that
/// lands in it meanwhile isn't in its answer.
class _GatedInbox extends ShareInbox {
  _GatedInbox() : super(root: () async => root);

  Completer<void>? gate;

  /// How many times the inbox has been looked in.
  int looks = 0;

  @override
  Future<bool> get hasWaiting async {
    looks++;
    final waiting = await super.hasWaiting;
    final held = gate;
    if (held != null) {
      gate = null;
      await held.future;
    }
    return waiting;
  }
}

Iterable<String> get _attached =>
    ai.calls.where((call) => call.startsWith('attachFiles:'));

/// What Kapy AI makes of one shared photo.
const _photo = KapyAttachBatch(
  attached: [
    KapyAttachment(
      kind: KapyAttachmentKind.picture,
      hash: 'h1',
      name: 'IMG_1.jpg',
      mime: 'image/jpeg',
      bytes: 3,
    ),
  ],
);

Finder get _panel => find.byKey(const ValueKey('kapy-ai-panel'));

KapyAttachBatch _picture(String hash) => KapyAttachBatch(
  attached: [
    KapyAttachment(
      kind: KapyAttachmentKind.picture,
      hash: hash,
      name: '$hash.jpg',
      mime: 'image/jpeg',
      bytes: 3,
    ),
  ],
);

KapyAiPanelController _composer(WidgetTester tester) =>
    tester.widget<KapyAiPanel>(find.byType(KapyAiPanel)).controller;

String _typed(WidgetTester tester) => tester
    .widget<TextField>(find.byKey(const ValueKey('kapy-ai-field')))
    .controller!
    .text;

Finder _chip(String hash) => find.byKey(ValueKey('kapy-ai-attached-$hash'));

Future<void> _press(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pump();
  ai.set(answering: false);
  await tester.pumpAndSettle();
}

/// A share of one picture, which Kapy AI knows by [hash].
Future<void> _sharePicture(WidgetTester tester, String hash) async {
  ai.attachBatches.add(_picture(hash));
  _share(hash, [('$hash.jpg', 'image/jpeg')]);
  inbox.debugArrived();
  await _settle(tester);
}

/// Types [words] and attaches a picture known by [hash], sending neither.
Future<void> _leaveUnsent(
  WidgetTester tester,
  String words,
  String hash,
) async {
  await tester.enterText(find.byKey(const ValueKey('kapy-ai-field')), words);
  await _composer(tester).attachments.add(
    tester.element(find.byType(KapyAiPanel)),
    ai,
    (_) async => _picture(hash),
  );
  await tester.pumpAndSettle();
}

/// Kapy AI open beside the page on a computer.
Future<void> _openBesidePage(WidgetTester tester) async {
  notes.create(body: 'Groceries');
  await _pump(
    tester,
    size: const Size(1400, 900),
    platform: TargetPlatform.macOS,
  );
  await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
  await tester.pumpAndSettle();
}

/// Kapy AI that holds files being attached until [done] completes.
class _SlowAi extends FakeKapyAi {
  final done = Completer<void>();

  /// Whether files are being attached, held until [done].
  bool attaching = false;

  @override
  Future<KapyAttachBatch> attachFiles(
    List<XFile> files, {
    int room = KapyAttachment.perQuestion,
  }) async {
    attaching = true;
    await done.future;
    return super.attachFiles(files, room: room);
  }
}

/// Kapy AI that reads the words of each file of text it is handed, as
/// attaching one keeps its bytes, and hands back an attachment for each.
class _ReadingAi extends FakeKapyAi {
  /// The words of each text file handed over, by name.
  final Map<String, String> read = {};

  @override
  Future<KapyAttachBatch> attachFiles(
    List<XFile> files, {
    int room = KapyAttachment.perQuestion,
  }) async {
    await super.attachFiles(files, room: room);
    final attached = <KapyAttachment>[];
    for (final file in files) {
      final bytes = await file.readAsBytes();
      final text = file.mimeType == 'text/plain';
      if (text) read[file.name] = utf8.decode(bytes);
      attached.add(
        KapyAttachment(
          kind: text ? KapyAttachmentKind.file : KapyAttachmentKind.picture,
          hash: BlobStore.hashOf(bytes),
          name: file.name,
          mime: file.mimeType ?? 'image/jpeg',
          bytes: bytes.length,
        ),
      );
    }
    return KapyAttachBatch(attached: attached);
  }
}

void main() {
  setUpAll(loadTestFonts);

  late bool wasAvailable;
  setUp(() {
    wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
    store = ShareTestStore();
    notes = NotesStore(store, now: () => DateTime(2026, 12, 25, 16, 40));
    prefs = LayoutPrefs(store);
    ai = FakeKapyAi();
    root = Directory.systemTemp.createTempSync('share-to-kapy-');
    inbox = ShareInbox(root: () async => root);
    ShareInbox.debugInstance = inbox;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_windowMaterial, (call) async => false);
  });
  tearDown(() {
    kapyAiAvailable = wasAvailable;
    ShareInbox.debugInstance = null;
    ai.dispose();
    root.deleteSync(recursive: true);
  });

  testWidgets('a share waiting at launch opens a new question with it, '
      'on a phone', (tester) async {
    notes.create(body: 'Groceries');
    _share('a', [('IMG_1.jpg', 'image/jpeg'), ('IMG_2.jpg', 'image/jpeg')]);
    await _pump(tester);
    await _settle(tester);

    expect(
      ai.calls,
      containsAllInOrder(['newChat', 'attachFiles:IMG_1.jpg,IMG_2.jpg:8']),
    );
    expect(_panel, findsOneWidget);
    // About what was shared, not the note behind.
    expect(find.textContaining('This note'), findsNothing);
    expect(_waiting, isFalse);
    expect(root.listSync(), isEmpty);
  });

  testWidgets('a share opens Kapy AI with the caret in its field, which '
      'keeps it while the files are added', (tester) async {
    ai.dispose();
    final slow = ai = _SlowAi();
    notes.create(body: 'Groceries');
    _share('a', [('IMG_1.jpg', 'image/jpeg')]);
    await _pump(tester);
    for (var i = 0; i < 40 && _panel.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(_panel, findsOneWidget);
    final field = find.byKey(const ValueKey('kapy-ai-field'));
    FocusNode focusOf(Finder field) =>
        tester.widget<TextField>(field).focusNode!;
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(focusOf(field).hasFocus, isTrue, reason: 'frame $i');
    }

    slow.done.complete();
    await _settle(tester);
    expect(focusOf(field).hasFocus, isTrue);
  });

  group('a share that starts the app', () {
    final cover = find.byKey(const ValueKey('share-cover'));
    final list = find.text('Groceries').hitTestable();

    /// Each frame from the first until Kapy AI is up, checking that only a
    /// blank page, the cover, or Kapy AI is there, never a field with the
    /// caret, a note or the list. Returns where Kapy AI first stood.
    Future<Offset?> watchFrames(WidgetTester tester) async {
      for (var i = 0; i < 60; i++) {
        if (_panel.evaluate().isNotEmpty) return tester.getTopLeft(_panel);
        expect(
          find.byType(EditableText).hitTestable(),
          findsNothing,
          reason: 'frame $i',
        );
        expect(list, findsNothing, reason: 'frame $i');
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      return null;
    }

    testWidgets('goes from a plain page to Kapy AI, up at once, with no '
        'caret, note or list between', (tester) async {
      notes.create(body: 'Groceries');
      _share('a', [('IMG_1.jpg', 'image/jpeg')]);
      QuickCapture.startedWith(['share']);
      await _pump(tester, settle: false);
      expect(find.byKey(InstantCaptureApp.editorKey), findsNothing);

      final first = await watchFrames(tester);
      expect(first, isNotNull);
      expect(cover, findsNothing);
      await _settle(tester);
      expect(tester.getTopLeft(_panel), first);
      // With the caret in its field, for the keyboard.
      final field = find.byKey(const ValueKey('kapy-ai-field'));
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      expect(
        ai.calls,
        containsAllInOrder(['newChat', 'attachFiles:IMG_1.jpg:8']),
      );

      // Put away, it slides as ever, onto the list.
      await tester.tap(find.byTooltip('Close'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(_panel, findsOneWidget);
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(list, findsOneWidget);
    });

    testWidgets('still being copied as it starts, keeps the page covered '
        'until it arrives, then goes to Kapy AI', (tester) async {
      notes.create(body: 'Groceries');
      QuickCapture.startedWith(['share']);
      await _pump(tester, settle: false);
      // Android copies a big video on a thread of its own, which can end
      // after Dart's first look at the inbox.
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(list, findsNothing, reason: 'frame $i');
      }
      _share('a', [('IMG_1.jpg', 'image/jpeg')]);
      inbox.debugArrived();
      expect(await watchFrames(tester), isNotNull);
      await _settle(tester);
      expect(cover, findsNothing);
      expect(
        ai.calls,
        containsAllInOrder(['newChat', 'attachFiles:IMG_1.jpg:8']),
      );
    });

    testWidgets('on an iPhone, named by the app as it starts, goes from a '
        'plain page to Kapy AI with no caret, note or list between', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      notes.create(body: 'Groceries');
      _share('a', [('IMG_1.jpg', 'image/jpeg')]);
      QuickCapture.startedWith(
        const [],
        environment: {QuickCapture.launchVariable: 'share'},
      );
      await _pump(tester, settle: false, platform: TargetPlatform.iOS);
      expect(find.byKey(InstantCaptureApp.editorKey), findsNothing);
      expect(await watchFrames(tester), isNotNull);
      await _settle(tester);
      expect(cover, findsNothing);
      final field = find.byKey(const ValueKey('kapy-ai-field'));
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    });

    testWidgets('with nothing left to take, shows the page', (tester) async {
      notes.create(body: 'Groceries');
      QuickCapture.startedWith(['share']);
      await _pump(tester);
      await _settle(tester);
      expect(cover, findsNothing);
      expect(_panel, findsNothing);
      expect(list, findsOneWidget);
    });

    testWidgets('with Kapy AI switched off, the note picker comes up over '
        'the page', (tester) async {
      ai.enabled = false;
      ai.attachBatches.add(_photo);
      notes.create(body: 'Groceries');
      _share('a', [('IMG_1.jpg', 'image/jpeg')]);
      QuickCapture.startedWith(['share']);
      await _pump(tester);
      await _settle(tester);
      expect(cover, findsNothing);
      expect(_panel, findsNothing);
      expect(find.text('New note').hitTestable(), findsOneWidget);
    });

    testWidgets('chosen with Add to Notes, keeps the page covered while the '
        'files are read, until the note picker is up over it', (tester) async {
      ai.dispose();
      final slow = ai = _SlowAi();
      slow.attachBatches.add(_photo);
      notes.create(body: 'Groceries');
      _share('a', [('IMG_1.jpg', 'image/jpeg')], into: 'note');
      QuickCapture.startedWith(['share']);
      await _pump(tester, settle: false);
      for (var i = 0; i < 100 && !slow.attaching; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(list, findsNothing, reason: 'frame $i');
      }
      expect(slow.attaching, isTrue);
      // The files being read, with the page still under the cover.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(list, findsNothing, reason: 'reading, frame $i');
      }
      expect(cover, findsOneWidget);
      slow.done.complete();
      await _settle(tester);
      expect(cover, findsNothing);
      expect(_panel, findsNothing);
      expect(ai.calls, isNot(contains('newChat')));
      expect(find.text('New note').hitTestable(), findsOneWidget);
    });

    testWidgets('during the first run, the steps show', (tester) async {
      _share('a', [('IMG_1.jpg', 'image/jpeg')]);
      QuickCapture.startedWith(['share']);
      await _pump(tester, firstRun: true);
      await _settle(tester);
      expect(cover, findsNothing);
      expect(_panel, findsNothing);
      expect(_waiting, isTrue);
    });
  });

  testWidgets('on a small phone with large text and the keyboard up, the '
      'question, the options, the chip and the field all show above it', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.viewInsets = const FakeViewPadding(bottom: 290);
    ai.attachBatches.add(_photo);
    notes.create(body: 'Groceries');
    _share('a', [('IMG_1.jpg', 'image/jpeg')]);
    await _pump(tester, size: const Size(360, 640));
    await _settle(tester);
    expect(tester.takeException(), isNull);

    const keyboardTop = 640.0 - 290;
    final card = tester.getRect(
      find.byKey(const ValueKey('kapy-ai-composer-card')),
    );
    expect(card.bottom, lessThanOrEqualTo(keyboardTop));
    expect(find.text('What should I do with this?').hitTestable(), findsOne);
    expect(find.text('IMG_1.jpg').hitTestable(), findsOne);
    final row = find.byKey(const ValueKey('kapy-ai-quick-row'));
    expect(row, findsOne);
    expect(tester.getRect(row).bottom, lessThanOrEqualTo(card.top));

    // The last option is a swipe away, and one tap uses it.
    final last = find.byKey(const ValueKey('kapy-ai-quick-4'));
    await tester.dragUntilVisible(last, row, const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(last).right, lessThanOrEqualTo(360));
    await tester.tap(last);
    await tester.pump();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('kapy-ai-field')),
    );
    expect(field.controller!.text, startsWith('Remind me about this'));
    expect(field.focusNode!.hasFocus, isTrue);
  });

  testWidgets('a share that arrives while the app is open opens a new '
      'question, on a computer', (tester) async {
    notes.create(body: 'Groceries');
    await _pump(
      tester,
      size: const Size(1400, 900),
      platform: TargetPlatform.macOS,
    );
    await _settle(tester);
    expect(_attached, isEmpty);

    _share('a', [('Clip.mp4', 'video/mp4')]);
    inbox.debugArrived();
    await _settle(tester);
    expect(ai.calls, containsAllInOrder(['newChat', 'attachFiles:Clip.mp4:8']));
    expect(_panel, findsOneWidget);
    expect(root.listSync(), isEmpty);
  });

  testWidgets('a share is taken once, however many times the app comes back', (
    tester,
  ) async {
    notes.create(body: 'Groceries');
    _share('a', [('Memo.m4a', 'audio/mp4')]);
    await _pump(tester);
    await _settle(tester);
    for (var i = 0; i < 3; i++) {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      inbox.debugArrived();
      await _settle(tester);
    }
    expect(_attached, ['attachFiles:Memo.m4a:8']);
  });

  testWidgets('a share is taken when the app comes back', (tester) async {
    notes.create(body: 'Groceries');
    await _pump(tester);
    await _settle(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    _share('a', [('Memo.m4a', 'audio/mp4')]);
    // Word of it, as Android or the Share extension sends while the app
    // runs behind another, leaves it for the app's return.
    inbox.debugArrived();
    await _settle(tester);
    expect(_attached, isEmpty);
    expect(_waiting, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester);
    expect(_attached, ['attachFiles:Memo.m4a:8']);
  });

  testWidgets('the Share extension bringing the app back covers the page '
      'until Kapy AI is up over it, with no slide', (tester) async {
    final cover = find.byKey(const ValueKey('share-cover'));
    notes.create(body: 'Groceries');
    await _pump(tester);
    await _settle(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    _share('a', [('IMG_1.jpg', 'image/jpeg')]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    inbox.debugOpening();
    await tester.pump();
    expect(cover, findsOneWidget);
    expect(_panel, findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester);
    expect(_attached, ['attachFiles:IMG_1.jpg:8']);
    expect(_panel, findsOneWidget);
    expect(cover, findsNothing);
  });

  testWidgets('the cover goes after a while when the Share extension brought '
      'the app back and nothing came', (tester) async {
    final cover = find.byKey(const ValueKey('share-cover'));
    notes.create(body: 'Groceries');
    await _pump(tester);
    await _settle(tester);
    inbox.debugOpening();
    await tester.pump();
    expect(cover, findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(cover, findsNothing);
    expect(find.text('Groceries').hitTestable(), findsWidgets);
  });

  group('a share that lands, and says so, while the app looks for one', () {
    final cover = find.byKey(const ValueKey('share-cover'));

    testWidgets('is taken, with the app open', (tester) async {
      final gated = _GatedInbox();
      ShareInbox.debugInstance = gated;
      notes.create(body: 'Groceries');
      await _pump(tester);
      await _settle(tester);

      final gate = Completer<void>();
      gated.gate = gate;
      gated.debugArrived();
      await _settle(tester);
      // The look has found the inbox empty; the share lands, and its word
      // comes, before that look ends.
      _share('a', [('IMG_1.jpg', 'image/jpeg')]);
      gated.debugArrived();
      await _settle(tester);
      expect(_attached, isEmpty);

      gate.complete();
      await _settle(tester);
      expect(_attached, ['attachFiles:IMG_1.jpg:8']);
      expect(_panel, findsOneWidget);

      // The look that went round again has ended, and the next share's word
      // starts one of its own.
      final looks = gated.looks;
      await _settle(tester);
      expect(gated.looks, looks);
      _share('b', [('IMG_2.jpg', 'image/jpeg')]);
      gated.debugArrived();
      await _settle(tester);
      expect(_attached, ['attachFiles:IMG_1.jpg:8', 'attachFiles:IMG_2.jpg:8']);
      expect(gated.looks, greaterThan(looks));
    });

    testWidgets('is taken on a launch by share, with the page covered until '
        'Kapy AI is up', (tester) async {
      final gate = Completer<void>();
      final gated = _GatedInbox()..gate = gate;
      ShareInbox.debugInstance = gated;
      notes.create(body: 'Groceries');
      QuickCapture.startedWith(['share']);
      await _pump(tester, settle: false);
      // Collected, as a resume would, so no later test starts as a launch
      // by share.
      addTearDown(QuickCapture.launchIntent);
      await _settle(tester);
      expect(cover, findsOneWidget);

      _share('a', [('IMG_1.jpg', 'image/jpeg')]);
      gated.debugArrived();
      await _settle(tester);
      expect(_attached, isEmpty);
      expect(cover, findsOneWidget);

      gate.complete();
      await _settle(tester);
      expect(_attached, ['attachFiles:IMG_1.jpg:8']);
      expect(_panel, findsOneWidget);
      expect(cover, findsNothing);
    });
  });

  testWidgets('two shares waiting go on one question', (tester) async {
    notes.create(body: 'Groceries');
    _share('a', [('IMG_1.jpg', 'image/jpeg')]);
    _share('b', [('Memo.m4a', 'audio/mp4')]);
    await _pump(tester);
    await _settle(tester);
    expect(_attached, ['attachFiles:IMG_1.jpg,Memo.m4a:8']);
  });

  testWidgets('during the first run a share waits until the steps are done', (
    tester,
  ) async {
    _share('a', [('IMG_1.jpg', 'image/jpeg')]);
    await _pump(tester, firstRun: true);
    await _settle(tester);
    expect(_attached, isEmpty);
    expect(_waiting, isTrue);

    // The steps close as Skip or Done closes them.
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
      rootNavigator: true,
    ).pop();
    await tester.pump(const Duration(seconds: 2));
    await _settle(tester);
    expect(_attached, ['attachFiles:IMG_1.jpg:8']);
    expect(_waiting, isFalse);
  });

  testWidgets('Settings left open is closed for the question', (tester) async {
    notes.create(body: 'Groceries');
    await _pump(tester);
    final navigator = Navigator.of(
      tester.element(find.byType(Scaffold).first),
      rootNavigator: true,
    );
    unawaited(
      showModalBottomSheet<void>(
        context: navigator.context,
        builder: (_) => const SizedBox(height: 200, child: Text('Settings')),
      ),
    );
    await tester.pumpAndSettle();
    _share('a', [('IMG_1.jpg', 'image/jpeg')]);
    inbox.debugArrived();
    await _settle(tester);
    expect(find.text('Settings'), findsNothing);
    expect(_attached, ['attachFiles:IMG_1.jpg:8']);
  });

  testWidgets('Settings open on one of its pages is closed for the question', (
    tester,
  ) async {
    notes.create(body: 'Groceries');
    await _pump(tester);
    final back = find.byKey(const ValueKey('note-back'));
    if (back.evaluate().isNotEmpty) {
      await tester.tap(back);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const ValueKey('phone-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-section-kapyAi')));
    await tester.pumpAndSettle();
    expect(find.text('Answers come from'), findsOneWidget);

    _share('a', [('IMG_1.jpg', 'image/jpeg')]);
    inbox.debugArrived();
    await _settle(tester);
    expect(find.text('Answers come from'), findsNothing);
    expect(_attached, ['attachFiles:IMG_1.jpg:8']);
    expect(_panel, findsOneWidget);
  });

  testWidgets('a dialog with something typed in it keeps the share waiting '
      'until it closes', (tester) async {
    notes.create(body: 'Groceries');
    await _pump(tester);
    final navigator = Navigator.of(
      tester.element(find.byType(Scaffold).first),
      rootNavigator: true,
    );
    final field = TextEditingController(text: 'half a name');
    addTearDown(field.dispose);
    unawaited(
      showDialog<void>(
        context: navigator.context,
        builder: (_) =>
            Dialog(child: TextField(controller: field, autofocus: true)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField).last);
    await tester.pumpAndSettle();
    _share('a', [('IMG_1.jpg', 'image/jpeg')]);
    inbox.debugArrived();
    await _settle(tester);
    expect(find.byType(Dialog), findsOneWidget);
    expect(_attached, isEmpty);

    navigator.pop();
    await tester.pump(const Duration(seconds: 2));
    await _settle(tester);
    expect(_attached, ['attachFiles:IMG_1.jpg:8']);
  });

  testWidgets('with Kapy AI already open, the share goes on a new question '
      'there, without what was typed', (tester) async {
    notes.create(body: 'Groceries');
    await _pump(
      tester,
      size: const Size(1400, 900),
      platform: TargetPlatform.macOS,
    );
    await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('kapy-ai-field')),
      'Sort these',
    );
    await tester.pumpAndSettle();
    ai.calls.clear();

    _share('a', [('IMG_1.jpg', 'image/jpeg')]);
    inbox.debugArrived();
    await _settle(tester);
    expect(
      ai.calls,
      containsAllInOrder(['newChat', 'attachFiles:IMG_1.jpg:8']),
    );
    expect(find.text('Sort these'), findsNothing);
  });

  testWidgets('with Kapy AI\'s sheet up on a phone, the share takes a full '
      'sheet of its own, with the caret', (tester) async {
    notes.create(body: 'Groceries');
    await _pump(tester);
    // A phone's sheet rises from the ask bar's question (KAP-1000).
    ai.set(answering: false);
    final back = find.byKey(const ValueKey('note-back'));
    if (back.evaluate().isNotEmpty) {
      await tester.tap(back);
      await tester.pumpAndSettle();
    }
    await openAskBox(tester);
    await tester.enterText(askField, 'What do I need?');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('kapy-ai-field')),
      'Sort these',
    );
    await tester.pumpAndSettle();

    _share('a', [('IMG_1.jpg', 'image/jpeg')]);
    inbox.debugArrived();
    await _settle(tester);
    expect(find.byKey(const ValueKey('kapy-ai-sheet')), findsOneWidget);
    expect(find.text('Sort these'), findsNothing);
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('kapy-ai-field')),
    );
    expect(field.focusNode!.hasFocus, isTrue);
    expect(_attached, ['attachFiles:IMG_1.jpg:8']);

    // Closed, it leaves nothing of Kapy AI behind.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_panel, findsNothing);
  });

  testWidgets('what the person wrote as they shared waits in the field', (
    tester,
  ) async {
    notes.create(body: 'Groceries');
    _share('a', [('IMG_1.jpg', 'image/jpeg')], words: 'Make a to-do from this');
    await _pump(
      tester,
      size: const Size(1400, 900),
      platform: TargetPlatform.macOS,
    );
    await _settle(tester);
    expect(find.text('Make a to-do from this'), findsOneWidget);
    expect(ai.calls.where((call) => call.startsWith('ask')), isEmpty);
  });

  testWidgets('more than a question takes, too big or unreadable: the toast '
      'says what was left out', (tester) async {
    notes.create(body: 'Groceries');
    _share('a', [
      for (var i = 1; i <= 8; i++) ('IMG_$i.jpg', 'image/jpeg'),
    ], over: 4);
    await _pump(tester);
    await _settle(tester);
    expect(
      find.text('A question takes up to 8 files, so 4 were left out.'),
      findsOneWidget,
    );
  });

  testWidgets('the limit of files counts only what was just shared', (
    tester,
  ) async {
    notes.create(body: 'Groceries');
    ai.attachBatches.add(
      KapyAttachBatch(
        attached: [
          for (var i = 1; i <= 3; i++)
            KapyAttachment(
              kind: KapyAttachmentKind.picture,
              hash: 'h$i',
              name: 'IMG_$i.jpg',
              mime: 'image/jpeg',
              bytes: 3,
            ),
        ],
      ),
    );
    _share('a', [for (var i = 1; i <= 3; i++) ('IMG_$i.jpg', 'image/jpeg')]);
    await _pump(tester);
    await _settle(tester);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    _share('b', [for (var i = 4; i <= 11; i++) ('IMG_$i.jpg', 'image/jpeg')]);
    inbox.debugArrived();
    await _settle(tester);
    expect(_attached.last, endsWith(':8'));
    expect(find.textContaining('left out'), findsNothing);
  });

  testWidgets('a share with nothing that could be read only says so', (
    tester,
  ) async {
    notes.create(body: 'Groceries');
    _share('a', const [], unread: 2);
    await _pump(tester);
    await _settle(tester);
    expect(find.text('2 files couldn’t be read.'), findsOneWidget);
    expect(ai.calls, isNot(contains('newChat')));
    expect(_panel, findsNothing);
    expect(_waiting, isFalse);
  });

  testWidgets('a share with nothing in it says it couldn’t be added, and '
      'opens nothing (KAP-1049)', (tester) async {
    notes.create(body: 'Groceries');
    _share('a', const []);
    await _pump(tester);
    await _settle(tester);
    expect(find.text('Couldn’t add what you shared'), findsOneWidget);
    expect(ai.calls, isNot(contains('newChat')));
    expect(_panel, findsNothing);
    expect(_waiting, isFalse);
  });

  testWidgets('a file too big for any plan is named', (tester) async {
    notes.create(body: 'Groceries');
    _share(
      'a',
      [('IMG_1.jpg', 'image/jpeg')],
      tooBig: ['Long film.mov'],
      unread: 1,
    );
    await _pump(tester);
    await _settle(tester);
    expect(
      find.text(
        '“Long film.mov” is too big. Files can be up to 25 MB. '
        '1 file couldn’t be read.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('with Kapy AI switched off, a share goes into the note '
      'picked, and Kapy AI stays closed', (tester) async {
    ai.enabled = false;
    ai.calls.clear();
    ai.attachBatches.add(_photo);
    notes.create(body: 'Groceries');
    _share('a', [('IMG_1.jpg', 'image/jpeg')], over: 2);
    await _pump(tester);
    await _settle(tester);
    expect(ai.calls, isNot(contains('newChat')));
    expect(_attached, ['attachFiles:IMG_1.jpg:1']);
    expect(_panel, findsNothing);
    expect(find.text('New note'), findsOneWidget);

    final before = notes.notes.length;
    await tester.tap(find.text('New note'));
    await _settle(tester);
    expect(notes.notes.length, before + 1);
    expect(root.listSync(), isEmpty);
  });

  testWidgets('Add to Notes in the Share extension puts a share into the '
      'note picked, with Kapy AI on and closed', (tester) async {
    ai.calls.clear();
    ai.attachBatches.add(_photo);
    notes.create(body: 'Groceries');
    _share('a', [('IMG_1.jpg', 'image/jpeg')], over: 2, into: 'note');
    await _pump(tester);
    await _settle(tester);
    expect(ai.calls, isNot(contains('newChat')));
    expect(_attached, ['attachFiles:IMG_1.jpg:1']);
    expect(_panel, findsNothing);
    expect(find.textContaining('can be shared at once'), findsOneWidget);
    expect(find.text('New note'), findsOneWidget);

    final before = notes.notes.length;
    await tester.tap(find.text('New note'));
    await _settle(tester);
    expect(notes.notes.length, before + 1);
    expect(root.listSync(), isEmpty);
  });

  testWidgets('with Kapy AI switched off, words written with a share go '
      'into the note picked, above the files', (tester) async {
    ai.enabled = false;
    ai.attachBatches.add(_photo);
    final weekend = notes.create(body: 'Weekend');
    notes.create(body: 'Groceries');
    _share('a', [('IMG_1.jpg', 'image/jpeg')], words: 'Where was this taken');
    await _pump(tester);
    await _settle(tester);
    await tester.tap(find.text('Weekend').hitTestable().last);
    await _settle(tester);
    // On a later day than the note's, a day's line comes first.
    final lines = notes.byId(weekend.id)!.body.split('\n');
    expect(lines.first, 'Weekend');
    expect(lines, contains('Where was this taken'));
    expect(notes.byId(weekend.id)!.attachments, hasLength(1));
    expect(root.listSync(), isEmpty);
  });

  testWidgets('with Kapy AI switched off, words go into a new note too', (
    tester,
  ) async {
    ai.enabled = false;
    ai.attachBatches.add(_photo);
    notes.create(body: 'Groceries');
    _share('a', [('IMG_1.jpg', 'image/jpeg')], words: 'Where was this taken');
    await _pump(tester);
    await _settle(tester);
    final before = notes.notes.map((note) => note.id).toSet();
    await tester.tap(find.text('New note'));
    await _settle(tester);
    final made = notes.notes.singleWhere((note) => !before.contains(note.id));
    expect(made.body, startsWith('Photo\nWhere was this taken'));
  });

  testWidgets('words with no file that could be read are copied, and the '
      'toast says so', (tester) async {
    ai.enabled = false;
    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    notes.create(body: 'Groceries');
    _share('a', const [], unread: 1, words: 'Where was this taken');
    await _pump(tester);
    await _settle(tester);
    expect(copied, 'Where was this taken');
    expect(
      find.text('1 file couldn’t be read. What you wrote is copied.'),
      findsOneWidget,
    );
    expect(root.listSync(), isEmpty);
  });

  testWidgets('words with no file that could be read open Kapy AI with '
      'them in its field', (tester) async {
    notes.create(body: 'Groceries');
    _share('a', const [], unread: 1, words: 'Where was this taken');
    await _pump(tester);
    await _settle(tester);
    expect(_panel, findsOneWidget);
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('kapy-ai-field')),
    );
    expect(field.controller!.text, 'Where was this taken');
    expect(find.text('1 file couldn’t be read.'), findsOneWidget);
    expect(root.listSync(), isEmpty);
  });

  testWidgets('on an iPhone, the Share extension is told whether Kapy AI is '
      'on', (tester) async {
    final mark = File('${root.path}/${ShareInbox.kapyAiOffMark}');
    await _pump(tester, platform: TargetPlatform.iOS);
    await _settle(tester);
    expect(mark.existsSync(), isFalse);

    ai.enabled = false;
    await _settle(tester);
    expect(mark.existsSync(), isTrue);

    ai.enabled = true;
    await _settle(tester);
    expect(mark.existsSync(), isFalse);
  });

  testWidgets('with Kapy AI switched off, closing the picker adds nothing', (
    tester,
  ) async {
    ai.enabled = false;
    ai.attachBatches.add(_photo);
    notes.create(body: 'Groceries');
    _share('a', [('IMG_1.jpg', 'image/jpeg')]);
    await _pump(tester);
    await _settle(tester);
    final before = notes.notes.length;
    Navigator.of(
      tester.element(find.text('New note')),
      rootNavigator: true,
    ).pop();
    await _settle(tester);
    expect(notes.notes.length, before);
    expect(root.listSync(), isEmpty);
  });

  testWidgets('a build without Kapy AI lets shares go', (tester) async {
    kapyAiAvailable = false;
    notes.create(body: 'Groceries');
    _share('a', [('IMG_1.jpg', 'image/jpeg')]);
    await _pump(tester);
    await _settle(tester);
    expect(_attached, isEmpty);
    expect(root.listSync(), isEmpty);
  });

  group('what was unsent before a share', () {
    /// A question asked from the bar while Kapy answers, with `unsent` left
    /// in the sheet's field over the chat `Trip`, or over a new question
    /// without [inChat].
    Future<void> leaveInSheet(WidgetTester tester, {bool inChat = true}) async {
      final at = DateTime(2026, 12, 20);
      final trip = KapyChat(
        id: 'trip',
        title: 'Trip',
        createdAt: at,
        updatedAt: at,
        model: ai.model,
      );
      ai.chatList = [trip];
      notes.create(body: 'Groceries');
      await _pump(tester);
      final back = find.byKey(const ValueKey('note-back'));
      if (back.evaluate().isNotEmpty) {
        await tester.tap(back);
        await tester.pumpAndSettle();
      }
      await openAskBox(tester);
      await tester.enterText(askField, 'Plan the trip');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      ai.set(answering: false, current: inChat ? trip : null);
      await tester.pumpAndSettle();
      await _leaveUnsent(tester, 'And the hotel?', 'old');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      ai.set(answering: true);
      await openAskBox(tester);
    }

    testWidgets('stays out of what the ask box holds while Kapy answers, '
        'which keeps its words and files together', (tester) async {
      addTearDown(() => debugKapyAttachPicker = null);
      await leaveInSheet(tester);
      debugKapyAttachPicker = (context, source) async => [XFile('/tmp/a')];
      ai.attachBatches.add(_picture('box'));
      await tester.tap(find.byKey(const ValueKey('kapy-ai-attach')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Photos'));
      await tester.pumpAndSettle();
      await tester.enterText(askField, 'And trains?');
      await tester.tap(find.byKey(const ValueKey('kapy-ask-send')));
      await tester.pumpAndSettle();

      expect(_typed(tester), 'And trains?');
      expect(_chip('box'), findsOneWidget);
      expect(_chip('old'), findsNothing);
      expect(ai.letGoOf, isEmpty);

      ai.set(answering: false);
      await tester.pumpAndSettle();
      await _press(tester, 'kapy-ai-send');
      expect(ai.askedAttached.last.map((file) => file.hash), ['box']);

      // The older one is back on going back to its chat.
      ai.newChat();
      await tester.pumpAndSettle();
      ai.openChat('trip');
      await tester.pumpAndSettle();
      expect(_typed(tester), 'And the hotel?');
      expect(_chip('old'), findsOneWidget);
    });

    testWidgets('in a new question stays out of words the ask box holds', (
      tester,
    ) async {
      await leaveInSheet(tester, inChat: false);
      await tester.enterText(askField, 'And trains?');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();

      expect(_typed(tester), 'And trains?');
      expect(_chip('old'), findsNothing);

      ai.set(answering: false);
      await tester.pumpAndSettle();
      await _press(tester, 'kapy-ai-send');
      await _press(tester, 'kapy-ai-new-chat');
      expect(_typed(tester), 'And the hotel?');
      expect(_chip('old'), findsOneWidget);
    });

    testWidgets('on a phone, a photo shared and closed unsent is not sent '
        'with the next one', (tester) async {
      notes.create(body: 'Groceries');
      await _pump(tester);
      await _sharePicture(tester, 'old');
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      await _sharePicture(tester, 'new');
      expect(_chip('new'), findsOneWidget);
      expect(_chip('old'), findsNothing);

      await _press(tester, 'kapy-ai-send');
      expect(ai.askedAttached.single.map((file) => file.hash), ['new']);
      expect(_chip('old'), findsNothing);

      // The next new question has it again.
      await _press(tester, 'kapy-ai-new-chat');
      expect(_chip('old'), findsOneWidget);
      expect(ai.letGoOf, isEmpty);
    });

    testWidgets('in a chat stays with that chat', (tester) async {
      final at = DateTime(2026, 12, 20);
      ai.chatList = [
        KapyChat(
          id: 'trip',
          title: 'Trip',
          createdAt: at,
          updatedAt: at,
          model: ai.model,
        ),
      ];
      await _openBesidePage(tester);
      ai.openChat('trip');
      await tester.pumpAndSettle();
      await _leaveUnsent(tester, 'And the hotel?', 'map');

      await _sharePicture(tester, 'new');
      expect(_typed(tester), isEmpty);
      expect(_chip('new'), findsOneWidget);
      expect(_chip('map'), findsNothing);

      ai.openChat('trip');
      await tester.pumpAndSettle();
      expect(_typed(tester), 'And the hotel?');
      expect(_chip('map'), findsOneWidget);
      expect(_chip('new'), findsNothing);

      // What was shared, not sent either, waits in the new question.
      _composer(tester).composer.clear();
      _composer(tester).attachments.take();
      await _press(tester, 'kapy-ai-new-chat');
      expect(_chip('new'), findsOneWidget);
    });

    testWidgets('in a new question comes back only once what was shared is '
        'cleared', (tester) async {
      await _openBesidePage(tester);
      await _leaveUnsent(tester, 'Sort these', 'old');

      await _sharePicture(tester, 'new');
      expect(_typed(tester), isEmpty);
      expect(_chip('old'), findsNothing);

      // New chat by hand keeps what is unsent, as ever.
      await _press(tester, 'kapy-ai-new-chat');
      expect(_chip('new'), findsOneWidget);
      expect(_chip('old'), findsNothing);

      await _press(tester, 'kapy-ai-attached-new-remove');
      expect(_chip('old'), findsNothing);
      await _press(tester, 'kapy-ai-new-chat');
      expect(_typed(tester), 'Sort these');
      expect(_chip('old'), findsOneWidget);
    });

    testWidgets('is there again as Kapy AI is next opened on a new question', (
      tester,
    ) async {
      await _openBesidePage(tester);
      await _leaveUnsent(tester, 'Sort these', 'old');
      await _sharePicture(tester, 'new');
      expect(_chip('old'), findsNothing);
      await _press(tester, 'kapy-ai-attached-new-remove');

      await _press(tester, 'page-kapy-ai');
      expect(_panel, findsNothing);
      await _press(tester, 'page-kapy-ai');
      expect(_typed(tester), 'Sort these');
      expect(_chip('old'), findsOneWidget);
    });

    testWidgets('stays away from a share none of whose files could be added', (
      tester,
    ) async {
      notes.create(body: 'Groceries');
      await _pump(tester);
      await _sharePicture(tester, 'old');
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      _share('b', [('Clip.mp4', 'video/mp4')]);
      inbox.debugArrived();
      await _settle(tester);
      expect(_panel, findsOneWidget);
      expect(_chip('old'), findsNothing);
    });

    testWidgets('keeps what it picked, and files still being added', (
      tester,
    ) async {
      await _openBesidePage(tester);
      final context = tester.element(find.byType(KapyAiPanel));
      final controller = KapyAiPanelController();
      addTearDown(controller.dispose);
      const pick = KapyMention(
        kind: KapyMentionKind.note,
        id: 'n1',
        label: 'Groceries',
      );
      final done = Completer<KapyAttachBatch>();
      controller
        ..turnTo('trip')
        ..mention(pick);
      final adding = controller.attachments.add(
        context,
        ai,
        (_) => done.future,
      );

      controller.setUnsentAside();
      done.complete(_picture('late'));
      await adding;
      expect(controller.attachments.files, isEmpty);
      expect(controller.mentions, isEmpty);

      controller.turnTo('trip');
      expect(controller.attachments.files.single.hash, 'late');
      expect(controller.mentions, [pick]);
    });
  });

  group('text and links', () {
    late _ReadingAi reading;
    setUp(() {
      ai.dispose();
      ai = reading = _ReadingAi();
    });

    testWidgets('a text shared opens a new question with its words as a '
        'file named by them, and nothing is asked', (tester) async {
      notes.create(body: 'Groceries');
      _share('a', const [], text: {'text': 'Call the plumber\nTuesday at 9'});
      await _pump(tester);
      await _settleUntil(tester, () => root.listSync().isEmpty);

      expect(_panel, findsOneWidget);
      expect(_attached, ['attachFiles:Call the plumber.txt:8']);
      expect(reading.read, {
        'Call the plumber.txt': 'Call the plumber\nTuesday at 9',
      });
      expect(ai.calls.where((call) => call.startsWith('ask')), isEmpty);
      expect(root.listSync(), isEmpty);
    });

    testWidgets('Add to a note in Kapy AI puts shared words into the note '
        'as words, not as a file', (tester) async {
      final weekend = notes.create(body: 'Weekend');
      notes.create(body: 'Groceries');
      _share(
        'a',
        const [],
        text: {'text': 'https://example.com/bread', 'subject': 'Best bread'},
      );
      await _pump(tester);
      await _settleUntil(tester, () => root.listSync().isEmpty);
      expect(_attached, ['attachFiles:Best bread.txt:8']);

      await tester.tap(find.text('Add to a note'));
      await _settle(tester);
      await tester.tap(find.text('Weekend').hitTestable().last);
      await _settle(tester);

      final note = notes.byId(weekend.id)!;
      expect(
        note.body.split('\n').last,
        '[Best bread](https://example.com/bread)',
      );
      expect(note.attachments, isEmpty);
      expect(ai.calls.where((call) => call.startsWith('noteMedia')), isEmpty);
    });

    testWidgets('with Kapy AI switched off, a link goes into the note picked '
        'as one line named by its title, with Undo', (tester) async {
      ai.enabled = false;
      final weekend = notes.create(body: 'Weekend');
      notes.create(body: 'Groceries');
      _share(
        'a',
        const [],
        text: {'text': 'https://example.com/bread', 'subject': 'Best bread'},
      );
      await _pump(tester);
      await _settleUntil(tester, () => root.listSync().isEmpty);
      expect(_attached, isEmpty);
      expect(_panel, findsNothing);
      expect(find.text('New note'), findsOneWidget);

      final before = notes.byId(weekend.id)!.body;
      await tester.tap(find.text('Weekend').hitTestable().last);
      await _settle(tester);
      final after = notes.byId(weekend.id)!.body;
      expect(after, startsWith('Weekend'));
      expect(after.split('\n').last, '[Best bread](https://example.com/bread)');
      expect(find.text('Added to “Weekend”'), findsOneWidget);
      expect(root.listSync(), isEmpty);

      await tester.tap(find.text('Undo'));
      await _settle(tester);
      expect(notes.byId(weekend.id)!.body, before);
    });

    testWidgets('with Kapy AI switched off, a link in a note without '
        'markdown is its title, then its address', (tester) async {
      ai.enabled = false;
      prefs.load();
      prefs.markdownEnabled = false;
      final weekend = notes.create(body: 'Weekend');
      _share(
        'a',
        const [],
        text: {'text': 'https://example.com/bread', 'subject': 'Best bread'},
      );
      await _pump(tester);
      await _settleUntil(tester, () => root.listSync().isEmpty);
      await tester.tap(find.text('Weekend').hitTestable().last);
      await _settle(tester);
      expect(
        notes.byId(weekend.id)!.body.split('\n').last,
        'Best bread – https://example.com/bread',
      );
    });

    testWidgets('Add to Notes puts rich text with a photo into the note '
        'picked: the words, kept as a paste keeps them, then the photo', (
      tester,
    ) async {
      final weekend = notes.create(body: 'Weekend');
      notes.create(body: 'Groceries');
      _share(
        'a',
        [('IMG_1.jpg', 'image/jpeg')],
        into: 'note',
        text: {
          'text': 'Packing\nTowels\nSun cream',
          'html': '<h3>Packing</h3><ul><li>Towels</li><li>Sun cream</li></ul>',
        },
      );
      await _pump(tester);
      await _settleUntil(tester, () => root.listSync().isEmpty);
      expect(_panel, findsNothing);
      expect(_attached, ['attachFiles:IMG_1.jpg:1']);
      await tester.tap(find.text('Weekend').hitTestable().last);
      await _settle(tester);

      final note = notes.byId(weekend.id)!;
      final words = note.body.indexOf('### Packing\n');
      expect(words, greaterThan(0));
      expect(note.body.indexOf('- Towels\n- Sun cream'), greaterThan(words));
      expect(note.attachments, hasLength(1));
      expect(note.attachments.single.offset, greaterThan(words));
      expect(root.listSync(), isEmpty);
    });

    testWidgets('New note from shared text is named by its first line', (
      tester,
    ) async {
      ai.enabled = false;
      notes.create(body: 'Groceries');
      _share('a', const [], text: {'text': 'Call the plumber\nTuesday'});
      await _pump(tester);
      await _settleUntil(tester, () => root.listSync().isEmpty);
      final before = notes.notes.map((note) => note.id).toSet();
      await tester.tap(find.text('New note'));
      await _settle(tester);
      final made = notes.notes.singleWhere((note) => !before.contains(note.id));
      expect(made.body, 'Call the plumber\nTuesday');
      expect(made.name, 'Call the plumber');
      expect(find.text('Added to a new note'), findsOneWidget);
    });

    testWidgets('a hidden note is never offered for a share', (tester) async {
      ai.enabled = false;
      notes.create(body: 'Secret plans', hidden: true);
      notes.create(body: 'Groceries');
      _share('a', const [], text: {'text': 'Words'});
      await _pump(tester);
      await _settleUntil(tester, () => root.listSync().isEmpty);
      expect(find.text('New note'), findsOneWidget);
      expect(find.text('Secret plans'), findsNothing);
    });

    testWidgets('a share whose words couldn’t be read says so, and opens '
        'nothing', (tester) async {
      notes.create(body: 'Groceries');
      _share('a', const [], text: {'textUnread': true});
      await _pump(tester);
      await _settleUntil(tester, () => root.listSync().isEmpty);
      expect(find.text('Couldn’t add what you shared'), findsOneWidget);
      expect(_panel, findsNothing);
      expect(ai.calls, isNot(contains('newChat')));
      expect(_waiting, isFalse);
    });

    testWidgets('words that couldn’t be read beside a photo are named', (
      tester,
    ) async {
      notes.create(body: 'Groceries');
      _share('a', [('IMG_1.jpg', 'image/jpeg')], text: {'textUnread': true});
      await _pump(tester);
      await _settleUntil(tester, () => root.listSync().isEmpty);
      expect(_attached, ['attachFiles:IMG_1.jpg:8']);
      expect(find.text('The text couldn’t be read.'), findsOneWidget);
    });

    testWidgets('a text too long for a share says only its start was kept', (
      tester,
    ) async {
      ai.enabled = false;
      notes.create(body: 'Groceries');
      _share('a', const [], text: {'text': 'The start', 'cut': true});
      await _pump(tester);
      await _settleUntil(tester, () => root.listSync().isEmpty);
      expect(
        find.text('The text was too long, so only its start was kept.'),
        findsOneWidget,
      );
      expect(find.text('New note'), findsOneWidget);
    });
  });
}
