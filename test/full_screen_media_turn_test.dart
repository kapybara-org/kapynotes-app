import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_image_view.dart';
import 'package:kapy_notes/ui/editor/note_video_view.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:material_ui/material_ui.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'support/ask_bar.dart';
import 'test_fonts.dart';
import 'video/fake_video_player.dart';

/// A full-screen photo or video opened from a note on a phone turns with the
/// phone (KAP-1049). Turned, the window is wider than kRegularWidth and the
/// regular layout is built: the viewer opens over the whole app, so it stays
/// open through that, and closing it comes back to the same note, at the
/// same place, upright. Back closes only the viewer, and a hidden note's
/// viewer closes as Hidden Notes lock.

class _Store extends LocalStore {
  _Store() : super(fileName: 'full-screen-media-turn-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

class _OpenGate implements HiddenNotesGate {
  @override
  Future<bool> ensureConfigured(BuildContext context) async => true;

  @override
  Future<bool> unlock(BuildContext context) async => true;

  @override
  Future<bool> isConfigured() async => true;

  @override
  Future<bool> usesPin() async => false;

  @override
  Future<bool> changePin(BuildContext context) async => false;
}

const _upright = Size(390, 844);
const _turned = Size(844, 390);

late Directory dir;
late BlobStore blobs;
late NoteImageRef photo;
late NoteVideoRef video;

final _photoViewer = find.byType(NoteImageViewer);
final _videoViewer = find.byType(NoteVideoViewer);
final _noteBack = find.byKey(const ValueKey('note-back'));

void main() {
  late _Store store;
  late NotesStore notes;
  late List<Object?> asked;

  setUpAll(() async {
    await loadTestFonts();
    dir = await Directory.systemTemp.createTemp('full-screen-media-turn');
    blobs = BlobStore(directory: dir);
    final image = img.Image(width: 800, height: 600, numChannels: 3);
    img.fill(image, color: img.ColorRgb8(240, 160, 40));
    final png = Uint8List.fromList(img.encodePng(image, level: 1));
    photo = NoteImageRef(
      offset: 0,
      hash: await blobs.put(png),
      key: Uint8List(32),
      mime: 'image/png',
      width: 800,
      height: 600,
      bytes: png.length,
    );
    final mp4 = Uint8List.fromList(List.generate(64, (i) => i));
    video = NoteVideoRef(
      offset: 0,
      hash: await blobs.put(mp4, extension: '.mp4'),
      key: Uint8List(32),
      mime: 'video/mp4',
      bytes: mp4.length,
      width: 1280,
      height: 720,
      durationMs: 65000,
    );
  });

  tearDownAll(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  setUp(() {
    VideoPlayerPlatform.instance = FakeVideoPlayer();
    store = _Store();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    notes = NotesStore(
      store,
      blobs: blobs,
      now: () => DateTime(2026, 12, 29, 9, 41),
    );
  });

  /// Lisbon trip: forty lines, then its photo and its video, so the note is
  /// scrolled to reach them.
  void seed({bool hidden = false}) {
    const mark = NoteAttachmentRef.placeholder;
    final lines = [for (var i = 1; i <= 40; i++) 'Day $i: walk'];
    final body =
        'Lisbon trip\n${lines.join('\n')}\n$mark\n$mark\nPack the charger';
    final at = body.indexOf(mark);
    notes.create(id: 'trip', body: body);
    notes.updateDocument('trip', body, const [], [
      photo.copyWith(offset: at),
      video.copyWith(offset: at + 2),
    ]);
    notes.create(id: 'other', body: 'Groceries\nOat milk');
    if (hidden) notes.hide('trip');
  }

  Future<void> window(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.display.size = size;
    await tester.pumpAndSettle();
  }

  Future<void> pump(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.android,
  }) async {
    AppPlatform.debugTargetPlatformOverride = platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.display.devicePixelRatio = 1;
    tester.view.physicalSize = _upright;
    tester.view.display.size = _upright;
    addTearDown(tester.view.reset);
    addTearDown(tester.view.display.reset);
    asked = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          asked.add(call.arguments);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await notes.load();
    final prefs = LayoutPrefs(store)..load();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        hiddenNotesGate: _OpenGate(),
      ),
    );
    await tester.pumpAndSettle();
    if (_noteBack.evaluate().isNotEmpty) {
      await tester.tap(_noteBack);
      await tester.pumpAndSettle();
    }
  }

  Future<void> openTrip(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(NoteRow, 'Lisbon trip'));
    await tester.pumpAndSettle();
    expect(find.byType(NoteEditor), findsOneWidget);
  }

  /// How far the note is scrolled, read under a viewer over it too.
  double scrolled(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(NoteEditor, skipOffstage: false),
              matching: find.byType(Scrollable, skipOffstage: false),
            )
            .first,
      )
      .position
      .pixels;

  /// The note's scroll offset, once [what] is scrolled into view.
  Future<double> scrollTo(WidgetTester tester, Finder what) async {
    await tester.scrollUntilVisible(
      what,
      300,
      scrollable: find
          .descendant(
            of: find.byType(NoteEditor),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    return scrolled(tester);
  }

  /// Settles the blob store's reads, which run outside the test's clock.
  Future<void> settleFiles(WidgetTester tester) async {
    for (var step = 0; step < 4; step++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
    }
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Scrolls the note to its photo or video and opens it full screen, and
  /// answers where the note stands under it.
  final openers = <String, (Future<double> Function(WidgetTester), Finder)>{
    'photo': (
      (tester) async {
        await scrollTo(tester, find.byType(NoteImageView));
        await settleFiles(tester);
        await tester.tap(find.byType(NoteImageView));
        await settleFiles(tester);
        // Where the note stands under the viewer: a tap on a photo selects it
        // first, which can scroll the note a little.
        return scrolled(tester);
      },
      _photoViewer,
    ),
    'video': (
      (tester) async {
        await scrollTo(tester, find.byType(NoteVideoView));
        await settleFiles(tester);
        await tester.tap(find.byKey(const ValueKey('video-play')));
        await settleFiles(tester);
        await tester.tap(find.byKey(const ValueKey('video-full-screen')));
        await settleFiles(tester);
        // Where the note stands under the viewer: a tap on a photo selects it
        // first, which can scroll the note a little.
        return scrolled(tester);
      },
      _videoViewer,
    ),
  };

  for (final MapEntry(key: what, value: (open, viewer)) in openers.entries) {
    testWidgets('a full-screen $what stays open as the phone turns, and '
        'closes back to the same note at the same place, upright', (
      tester,
    ) async {
      seed();
      await pump(tester);
      await openTrip(tester);
      final at = await open(tester);
      final page = tester.state(find.byType(NoteEditor, skipOffstage: false));
      expect(viewer, findsOneWidget);
      expect(asked.last, isEmpty, reason: 'the viewer lets the phone turn');

      await window(tester, _turned);
      expect(viewer, findsOneWidget, reason: 'turning keeps it open');
      expect(asked.last, isEmpty);
      expect(tester.takeException(), isNull);

      // Closed with the phone still on its side, as a person does: the app
      // stands upright again only after the viewer has gone.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await window(tester, _upright);
      expect(viewer, findsNothing);
      expect(
        _noteBack,
        findsOneWidget,
        reason: "the note's page is still open",
      );
      expect(find.textContaining('Lisbon trip'), findsWidgets);
      expect(
        tester.state(find.byType(NoteEditor)),
        same(page),
        reason: 'the same page: not built again for the turned window',
      );
      expect(scrolled(tester), at, reason: 'at the same place');
      expect(asked.last, ['DeviceOrientation.portraitUp']);
    });

    testWidgets('the note lets go of the keyboard as its $what opens full '
        'screen', (tester) async {
      seed();
      await pump(tester);
      await openTrip(tester);
      await tester.tapAt(
        tester.getTopLeft(find.byType(NoteEditor)) + const Offset(120, 260),
      );
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue, reason: 'typing');

      await open(tester);
      expect(viewer, findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(tester.testTextInput.hasAnyClients, isFalse);

      await window(tester, _turned);
      await window(tester, _upright);
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(viewer, findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('Back closes only the full-screen $what', (tester) async {
      seed();
      await pump(tester);
      await openTrip(tester);
      await open(tester);
      expect(viewer, findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(viewer, findsNothing);
      expect(_noteBack, findsOneWidget);
      expect(find.byType(NoteEditor), findsOneWidget);
    });

    testWidgets("a hidden note's full-screen $what stays open as the phone "
        'turns', (tester) async {
      seed(hidden: true);
      await pump(tester);
      await openPageFilters(tester);
      await tester.tap(find.byKey(const ValueKey('sidebar-notes-filter')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('notes-filter-hidden')));
      await tester.pumpAndSettle();
      await openTrip(tester);
      await open(tester);
      expect(viewer, findsOneWidget);

      await window(tester, _turned);
      expect(viewer, findsOneWidget, reason: 'turning keeps it open');
      await window(tester, _upright);
      expect(viewer, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(viewer, findsNothing);
      expect(find.byType(NoteEditor), findsOneWidget);
    });

    testWidgets("an iPhone's swipe in from the left edge leaves the "
        'full-screen $what and the note under it open', (tester) async {
      seed();
      await pump(tester, platform: TargetPlatform.iOS);
      await openTrip(tester);
      await open(tester);
      expect(viewer, findsOneWidget);

      // The viewers take no swipe of their own: the note's edge swipe, under
      // them, mustn't go back from the note either.
      await tester.dragFrom(const Offset(5, 400), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(viewer, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(viewer, findsNothing);
      expect(
        _noteBack,
        findsOneWidget,
        reason: "the note's page is still open",
      );
      expect(find.byType(NoteEditor), findsOneWidget);
    });

    testWidgets("a hidden note's full-screen $what closes as Hidden Notes "
        'lock, when the app goes to the background', (tester) async {
      seed(hidden: true);
      await pump(tester);
      await openPageFilters(tester);
      await tester.tap(find.byKey(const ValueKey('sidebar-notes-filter')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('notes-filter-hidden')));
      await tester.pumpAndSettle();
      await openTrip(tester);
      await open(tester);
      expect(viewer, findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(viewer, findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(viewer, findsNothing);
      expect(find.textContaining('Pack the charger'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  }

  /// The size the note page under the viewers is laid out at.
  Size pageSize(WidgetTester tester) => MediaQuery.sizeOf(
    tester.element(find.byType(NoteEditor, skipOffstage: false).first),
  );

  Future<void> closeViewer(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  }

  for (final (change, size) in [
    ('a foldable opened', const Size(841, 701)),
    ('a window made narrower', const Size(320, 844)),
  ]) {
    testWidgets('$change under a full-screen photo lays the app out at its '
        'new size at once, and once the photo closes', (tester) async {
      seed();
      await pump(tester);
      await openTrip(tester);
      await openers['photo']!.$1(tester);
      await window(tester, size);
      expect(_photoViewer, findsOneWidget);
      expect(pageSize(tester), size);

      await closeViewer(tester);
      expect(_photoViewer, findsNothing);
      expect(pageSize(tester), size);
      expect(tester.takeException(), isNull);
    });
  }
}
