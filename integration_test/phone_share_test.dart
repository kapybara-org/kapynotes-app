// Sharing photos, videos, audio, text and links from another app to Kapy
// Notes on an Android emulator or an iPhone simulator: the whole app over notes kept in
// memory, and a Kapy AI that reads what it's handed and answers nothing.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_share_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false --dart-define=KAPYNOTES_DEVICE_SHOTS=1
//
// The run's host shares integration_test/share_fixtures as another app
// does (test_driver's `share:` action): on Android through Android's own
// SEND and SEND_MULTIPLE intents with a read grant for each file, on an
// iPhone by leaving them in the App Group as the Share extension does. One
// photo before Kapy Notes' home has opened, then with it open several
// photos, a video while another app is in front, an audio file, and all
// three kinds at once. Each time Kapy AI opens on a new question with the
// files in its composer, as copies the app reads in full. Then text (on
// Android as SEND of text/plain, as Chrome shares; on an iPhone as the
// Share extension leaves it): a note's words, a link with its page's
// title, which Add to a note puts in a note as one line, and words with a
// photo.
//
// On Android, an app that skips the share sheet and sends Kapy Notes one of
// its own private files gets nothing copied. A share that starts the app
// from nothing, and waits through the first run, is checked on the release
// build by tool/ci/android_release_check.sh. On an iPhone the last shares
// go through the share sheet itself, from Photos, to the Share extension,
// whose Ask Kapy and Add to Notes open Kapy Notes themselves: Ask Kapy is
// recorded as share-photo-iphone. A page from Safari goes the same way,
// light and dark.
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/share_inbox.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:material_ui/material_ui.dart';

import '../test/fake_kapy_ai.dart';
import '../test/support/store_updates.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-share-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// A file handed to Kapy AI: its name, type, how much of it was read, and
/// for text, its words.
typedef _Handed = ({String name, String? mime, int bytes, String? words});

/// Kapy AI as the composer meets it, reading every file it is handed to
/// the end, as attaching one does, so a copy cut short or gone shows.
class _ReadingAi extends FakeKapyAi {
  _ReadingAi() : super(pro: true);

  final List<List<_Handed>> handed = [];

  @override
  Future<KapyAttachBatch> attachFiles(
    List<XFile> files, {
    int room = KapyAttachment.perQuestion,
  }) async {
    final read = <_Handed>[];
    for (final file in files) {
      final bytes = await file.readAsBytes();
      read.add((
        name: file.name,
        mime: file.mimeType,
        bytes: bytes.length,
        words: file.mimeType == 'text/plain' ? utf8.decode(bytes) : null,
      ));
      // Kept, as Kapy AI keeps what it attaches, for the chip to show it.
      final kept = File(
        '${Directory.systemTemp.createTempSync('kept-').path}/${file.name}',
      );
      await kept.writeAsBytes(bytes);
      attachmentFiles[file.name] = kept;
    }
    handed.add(read);
    return KapyAttachBatch(
      attached: [
        for (final file in read)
          KapyAttachment(
            kind: switch (file.mime?.split('/').first) {
              'image' => KapyAttachmentKind.picture,
              'video' => KapyAttachmentKind.video,
              'text' => KapyAttachmentKind.file,
              _ => KapyAttachmentKind.audio,
            },
            // As Kapy AI addresses what it keeps: by its bytes.
            hash: file.words == null
                ? file.name
                : BlobStore.hashOf(utf8.encode(file.words!)),
            name: file.name,
            mime: file.mime ?? '',
            bytes: file.bytes,
          ),
      ],
    );
  }
}

void main() {
  offlineBinding();

  testWidgets('photos, videos and audio shared from another app open Kapy AI '
      'with them', (tester) async {
    expect(hostReadsScreens, isTrue, reason: 'the host shares the files');
    kapyAiAvailable = true;
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    await notes.load();
    notes.create(body: 'Weekend\nPack for the beach');
    final prefs = LayoutPrefs(store)..load();
    final ai = _ReadingAi();

    // One photo, shared before Kapy Notes' home has opened.
    expect(await deviceAction('share:beach.jpg'), isNull);
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        storeUpdates: quietStoreUpdates(store),
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        kapyAi: ai,
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));

    /// Waits for Kapy AI to be handed the files of share number [before].
    Future<List<_Handed>> handed(List<String> names, int before) async {
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (ai.handed.length == before && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(ai.handed.length, before + 1, reason: 'Kapy AI was handed $names');
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('kapy-ai-panel')), findsOneWidget);
      return ai.handed.last;
    }

    /// Shares [names] from "another app", and waits for Kapy AI to be
    /// handed them.
    Future<List<_Handed>> share(List<String> names) async {
      final before = ai.handed.length;
      final error = await deviceAction('share:${names.join(',')}');
      expect(error, isNull, reason: 'sharing $names');
      return handed(names, before);
    }

    /// Shares the words the host calls [what] from "another app", as text
    /// and a title, with any files named after a +, and waits for Kapy AI
    /// to be handed them.
    Future<List<_Handed>> shareText(String what) async {
      final before = ai.handed.length;
      final error = await deviceAction('share-text:$what');
      expect(error, isNull, reason: 'sharing $what');
      return handed([what], before);
    }

    /// The files in Kapy AI's composer, by name.
    List<String> composer() => [
      for (final chip in tester.widgetList(
        find.byWidgetPredicate(
          (widget) => switch (widget.key) {
            ValueKey<String>(:final value) =>
              value.startsWith('kapy-ai-attached-') &&
                  !value.endsWith('-remove') &&
                  !value.endsWith('-picture'),
            _ => false,
          },
        ),
      ))
        (chip.key! as ValueKey<String>).value.substring(17),
    ];

    /// Takes the files off the question, as a person would, and closes
    /// Kapy AI's sheet, for the next share to open it again. A file left on
    /// the question stays there through a new one, as typed words do.
    Future<void> close() async {
      for (final name in composer()) {
        await tester.tap(find.byKey(ValueKey('kapy-ai-attached-$name-remove')));
        await tester.pumpAndSettle(const Duration(milliseconds: 300));
      }
      expect(composer(), isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('kapy-ai-panel')), findsNothing);
    }

    void expectRead(List<_Handed> got, Map<String, String> want) {
      expect([for (final file in got) file.name], want.keys.toList());
      expect(composer(), want.keys.toList());
      for (final file in got) {
        // The kind, as the sharing app's own type gives it: Android 16's
        // media store calls an .m4a audio/mpeg, where Android 15's says
        // audio/mp4.
        expect(
          file.mime?.split('/').first,
          want[file.name]!.split('/').first,
          reason: '${file.name} as ${file.mime}',
        );
        expect(file.bytes, greaterThan(1000), reason: '${file.name} in full');
      }
    }

    expectRead(await handed(['beach.jpg'], 0), {'beach.jpg': 'image/jpeg'});
    await screenshot('share-one-photo', device: true);
    await close();

    // Several photos, as SEND_MULTIPLE.
    expectRead(await share(['beach.jpg', 'market.jpg']), {
      'beach.jpg': 'image/jpeg',
      'market.jpg': 'image/jpeg',
    });
    await close();

    // A video, shared while another app is in front. On Android the share
    // brings Kapy Notes back; on an iPhone it waits for the app to be opened.
    expect(await deviceAction('other-app'), isNull);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (Platform.isIOS) {
      expect(await deviceAction('share:walk.mp4'), isNull);
      expect(await deviceAction('back'), isNull);
      expectRead(await handed(['walk.mp4'], 2), {'walk.mp4': 'video/mp4'});
    } else {
      expectRead(await share(['walk.mp4']), {'walk.mp4': 'video/mp4'});
    }
    await screenshot('share-video-from-another-app', device: true);
    await close();

    // An audio file.
    expectRead(await share(['memo.m4a']), {'memo.m4a': 'audio/mp4'});
    await close();

    // Photos, a video and audio at once.
    expectRead(await share(['market.jpg', 'walk.mp4', 'memo.m4a']), {
      'market.jpg': 'image/jpeg',
      'walk.mp4': 'video/mp4',
      'memo.m4a': 'audio/mp4',
    });
    await screenshot('share-mixed', device: true);
    await close();

    // Every share was taken once.
    expect(ai.handed, hasLength(5));

    // Text, as a chat or a note shares it: Kapy AI gets its words as a file
    // named by its first line, its list, emoji and right-to-left words whole.
    final note = await shareText('note');
    expect(note, hasLength(1));
    expect(note.single.name, 'Trip to Lisbon 🇵🇹.txt');
    expect(note.single.words, contains('- [ ] Pack sun cream ☀️'));
    expect(note.single.words, contains('رحلة سعيدة إلى لشبونة'));
    await screenshot('share-text', device: true);
    await close();

    // A link, with the page's title as its subject, as Chrome shares one;
    // Add to a note puts it in the note as one line named by that title.
    final link = await shareText('link');
    expect(link.single.name, 'Best bread.txt');
    expect(link.single.words, '[Best bread](https://example.com/bread)');
    await tester.tap(find.text('Add to a note'));
    await tester.pumpAndSettle(const Duration(milliseconds: 500));
    await tester.tap(find.text('Weekend').hitTestable().last);
    await tester.pumpAndSettle(const Duration(milliseconds: 500));
    final weekend = notes.notes.firstWhere((each) => each.title == 'Weekend');
    expect(
      weekend.body.split('\n').last,
      '[Best bread](https://example.com/bread)',
    );
    expect(weekend.attachments, isEmpty);
    await screenshot('share-link-added', device: true);
    await close();

    // Text with a photo, as one share.
    final both = await shareText('note+beach.jpg');
    expect(
      [for (final file in both) file.name],
      ['Trip to Lisbon 🇵🇹.txt', 'beach.jpg'],
    );
    await close();
    expect(ai.handed, hasLength(8));

    if (Platform.isIOS) {
      // The share sheet itself, from Photos, and Ask Kapy in Kapy Notes' own
      // sheet, which opens Kapy Notes on Kapy AI with the photo and the
      // keyboard up.
      // ignore: avoid_print
      print('phone_share: Photos, Share, Kapy Notes, Ask Kapy');
      expect(await deviceAction('record:share-photo-iphone'), isNull);
      // The film is kept whatever the checks find.
      late final List<_Handed> got;
      String? stopped;
      try {
        expect(
          await deviceAction(
            'share-sheet:beach.jpg|ask',
            timeout: const Duration(minutes: 4),
          ),
          isNull,
        );
        got = await handed(['a photo from Photos'], 8);
        for (var i = 0; i < 50 && tester.view.viewInsets.bottom == 0; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.pump(const Duration(seconds: 1));
        await screenshot('share-sheet-question-iphone', device: true);
      } finally {
        stopped = await deviceAction('record-stop');
      }
      expect(stopped, isNull);
      expect(got, hasLength(1));
      expect(got.single.mime, startsWith('image/'));
      expect(got.single.bytes, greaterThan(1000));
      expect(tester.view.viewInsets.bottom, greaterThan(0));

      final close = find.byTooltip('Close');
      Future<void> closeKapyAi() async {
        if (close.evaluate().isEmpty) return;
        await tester.tap(close.first);
        await tester.pumpAndSettle();
      }

      final picker = find.text('New note');
      Future<void> waitForPicker(String shot) async {
        final until = DateTime.now().add(const Duration(seconds: 30));
        while (picker.evaluate().isEmpty && DateTime.now().isBefore(until)) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(picker, findsWidgets);
        await tester.pumpAndSettle();
        await screenshot(shot, device: true);
      }

      // Add to Notes, with Kapy AI on, and the phone dark: the photo goes
      // into the note picked, kept on the device as the composer keeps what
      // it attaches, with Kapy AI left closed.
      // ignore: avoid_print
      print('phone_share: Add to Notes, dark');
      await closeKapyAi();
      expect(await deviceAction('dark'), isNull);
      try {
        expect(
          await deviceAction(
            'share-sheet:market.jpg|note|dark',
            timeout: const Duration(minutes: 4),
          ),
          isNull,
        );
        await waitForPicker('share-add-to-notes-picker-iphone');
      } finally {
        await deviceAction('light');
      }
      expect(ai.handed, hasLength(9 + 1));
      expect(ai.handed.last.single.mime, startsWith('image/'));
      expect(find.byKey(const ValueKey('kapy-ai-panel')), findsNothing);
      final notesBefore = notes.notes.length;
      await tester.tap(picker.hitTestable().first);
      await tester.pumpAndSettle();
      expect(notes.notes, hasLength(notesBefore + 1));

      // The sheet at the largest text size, only looked at.
      // ignore: avoid_print
      print('phone_share: the sheet at the largest text size');
      expect(
        await deviceAction(
          'share-sheet:beach.jpg|look|largest',
          timeout: const Duration(minutes: 4),
        ),
        isNull,
      );
      await tester.pumpAndSettle();
      expect(ai.handed, hasLength(10));

      // A web page from Safari, through the share sheet: the sheet shows the
      // page's address, and Ask Kapy hands Kapy AI the link as words.
      // ignore: avoid_print
      print('phone_share: Safari, Share, Kapy Notes, Ask Kapy');
      expect(
        await deviceAction(
          'share-sheet-safari:ask',
          timeout: const Duration(minutes: 4),
        ),
        isNull,
      );
      final page = await handed(['a page from Safari'], 10);
      expect(page.single.mime, 'text/plain');
      expect(page.single.words, contains('https://example.com'));
      await screenshot('share-sheet-link-question-iphone', device: true);
      await closeKapyAi();

      // Add to Notes, dark: New note holds the link, named by the page's
      // title where Safari gave one, else its address.
      // ignore: avoid_print
      print('phone_share: Safari, Add to Notes, dark');
      expect(await deviceAction('dark'), isNull);
      try {
        expect(
          await deviceAction(
            'share-sheet-safari:note|dark',
            timeout: const Duration(minutes: 4),
          ),
          isNull,
        );
        await waitForPicker('share-link-add-to-notes-picker-iphone');
      } finally {
        await deviceAction('light');
      }
      expect(ai.handed, hasLength(11));
      final pagesBefore = notes.notes.length;
      await tester.tap(picker.hitTestable().first);
      await tester.pumpAndSettle();
      expect(notes.notes, hasLength(pagesBefore + 1));
      expect(notes.notes.first.body, contains('https://example.com'));
      expect(notes.notes.first.attachments, isEmpty);

      // With Kapy AI switched off, the sheet offers only Add to Notes, and
      // two photos shared together go into the note picked.
      // ignore: avoid_print
      print('phone_share: with Kapy AI switched off');
      ai.enabled = false;
      final mark = File(
        '${await ShareInbox.instance.debugRoot()}/${ShareInbox.kapyAiOffMark}',
      );
      for (var i = 0; i < 50 && !mark.existsSync(); i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(mark.existsSync(), isTrue, reason: 'the extension is told');
      expect(
        await deviceAction(
          'share-sheet:beach.jpg,market.jpg|note|off',
          timeout: const Duration(minutes: 4),
        ),
        isNull,
      );
      await waitForPicker('share-kapy-ai-off-picker-iphone');
      expect(ai.handed, hasLength(11 + 1));
      expect(ai.handed.last, hasLength(2));
      expect(find.byKey(const ValueKey('kapy-ai-panel')), findsNothing);
      return;
    }

    // An app that skips the share sheet and names one of Kapy Notes' own
    // files, straight to its exported activity: nothing is copied, and the
    // toast says a file couldn't be read.
    expect(await deviceAction('forged-share'), isNull);
    final refused = find.text('1 file couldn’t be read.');
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (refused.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(refused, findsOneWidget);
    expect(ai.handed, hasLength(8));
    expect(find.byKey(const ValueKey('kapy-ai-panel')), findsNothing);
  });
}
