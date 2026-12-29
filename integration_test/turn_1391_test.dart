// One-off for 1.39.1 (KAPY-303), never merged: a real turn of an iPhone and
// an iPad simulator, which the Phones run can't do. The host turns the
// simulator with AXe 2.3.0's `rotate` through test_driver/turn_1391_driver.dart
// and reads the simulator's own orientation with `axe displays`.
//
// On an iPhone the app stays upright when turned, and a photo or video opened
// full screen from inside a note turns while it is open, which it can only do
// if the simulator really is on its side; closing it comes back to the same
// note at the same place, upright. On an iPad the app turns with the
// simulator.
//
// The photo and video are integration_test/share_fixtures/beach.jpg and
// walk.mp4 (ffmpeg's test sources), held here so the app reads them from its
// own blob store.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/deep_links.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_image_view.dart';
import 'package:kapy_notes/ui/editor/note_video_view.dart';
import 'package:kapy_notes/ui/notebook_tree.dart' show NotebookTree;
import 'package:kapy_notes/ui/phone_upright.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:material_ui/material_ui.dart';

import '../test/support/store_updates.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';
import 'sharing_support.dart' show pumpUntil;

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'turn-1391-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  offlineBinding();

  testWidgets('a turned iPhone keeps the app upright but for a full-screen '
      'photo or video opened from a note, and a turned iPad turns the app', (
    tester,
  ) async {
    expect(hostReadsScreens, isTrue, reason: 'run with KAPYNOTES_DEVICE_SHOTS');
    final view = tester.view;
    bool sideways() => view.physicalSize.width > view.physicalSize.height;
    final phone = uprightDisplay(
      view.display.size / view.display.devicePixelRatio,
    );
    final tag = phone ? 'iphone' : 'ipad';
    void say(String line) => debugPrint('TURN $tag: $line');

    Future<void> settle() async {
      for (var pass = 0; pass < 20; pass++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
    }

    final photoBytes = base64Decode(_beach);
    final videoBytes = base64Decode(_walk);
    final photo = NoteImageRef(
      offset: 0,
      hash: BlobStore.hashOf(photoBytes),
      key: Uint8List(32),
      mime: 'image/jpeg',
      width: 640,
      height: 480,
      bytes: photoBytes.length,
    );
    final video = NoteVideoRef(
      offset: 0,
      hash: BlobStore.hashOf(videoBytes),
      key: Uint8List(32),
      mime: 'video/mp4',
      bytes: videoBytes.length,
      width: 320,
      height: 240,
      durationMs: 2000,
    );
    late BlobStore blobs;
    await tester.runAsync(() async {
      blobs = BlobStore(
        directory: await Directory.systemTemp.createTemp('turn-1391'),
      );
      await blobs.put(photoBytes);
      await blobs.put(videoBytes, extension: video.extension);
    });

    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store, blobs: blobs);
    final prefs = LayoutPrefs(store)..load();
    final folders = FolderStore(store);
    await folders.load();
    folders.create('Trips');
    final links = DeepLinks.platform();
    addTearDown(links.dispose);
    await notes.load();
    // Lisbon trip: a dozen lines, then its photo and its video, so the note
    // is scrolled to reach them.
    const mark = NoteAttachmentRef.placeholder;
    final lines = [for (var i = 1; i <= 12; i++) 'Day $i: walk'];
    final body =
        'Lisbon trip\n${lines.join('\n')}\n$mark\n$mark\nPack the charger';
    final at = body.indexOf(mark);
    notes.create(body: 'Groceries\nOat milk, lemons');
    notes.create(id: 'trip', body: body);
    notes.updateDocument('trip', body, const [], [
      photo.copyWith(offset: at),
      video.copyWith(offset: at + 2),
    ]);

    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        storeUpdates: quietStoreUpdates(store),
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        folders: folders,
        deepLinks: links,
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await PhoneUpright.instance.start();
    await settle();

    final noteBack = find.byKey(const ValueKey('note-back'));
    if (noteBack.evaluate().isNotEmpty) {
      await tester.tap(noteBack);
      await settle();
    }
    await tester.tap(find.widgetWithText(NoteRow, 'Lisbon trip'));
    await settle();
    expect(find.byType(NoteEditor), findsOneWidget, reason: 'the note opens');

    final noteScroll = find
        .descendant(
          of: find.byType(NoteEditor, skipOffstage: false),
          matching: find.byType(Scrollable, skipOffstage: false),
        )
        .first;
    double scrolled() =>
        tester.state<ScrollableState>(noteScroll).position.pixels;

    say('display ${view.display.size}, view ${view.physicalSize}');
    expect(sideways(), isFalse, reason: 'the simulator starts upright');
    expect(await deviceAction('expect-portrait:$tag-1-start'), isNull);
    await screenshot('$tag-1-note-upright', device: true);

    // Each scrolls the note to its photo or video and opens it full screen
    // from there, and answers where the note stands under it.
    Future<double> openPhoto() async {
      await tester.scrollUntilVisible(
        find.byType(NoteImageView),
        200,
        scrollable: noteScroll,
      );
      await settle();
      await tester.tap(find.byType(NoteImageView));
      await settle();
      return scrolled();
    }

    Future<double> openVideo() async {
      await tester.scrollUntilVisible(
        find.byType(NoteVideoView),
        200,
        scrollable: noteScroll,
      );
      await settle();
      await tester.tap(find.byKey(const ValueKey('video-play')));
      for (var pass = 0; pass < 5; pass++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
      await tester.tap(find.byKey(const ValueKey('video-full-screen')));
      await settle();
      return scrolled();
    }

    final viewers = {
      'photo': (openPhoto, find.byType(NoteImageViewer)),
      'video': (openVideo, find.byType(NoteVideoViewer)),
    };

    if (phone) {
      // The app doesn't take the side, so AXe may answer rotationUnconfirmed:
      // the simulator is on its side, its screen isn't.
      final turned = await deviceAction('rotate:left');
      say('rotate left answered ${turned ?? 'turned'}');
      await settle();
      expect(sideways(), isFalse, reason: 'the iPhone keeps the app upright');
      expect(tester.takeException(), isNull);
      expect(await deviceAction('displays:$tag-2-turned'), isNull);
      await screenshot('$tag-2-turned-note-upright', device: true);

      for (final MapEntry(key: what, value: (open, viewer))
          in viewers.entries) {
        final under = await open();
        await pumpUntil(tester, sideways);
        if (!sideways()) {
          say('$what open, still upright: the simulator is turned once more');
          final again = await deviceAction('rotate:left');
          say('rotate left with $what open answered ${again ?? 'turned'}');
          await pumpUntil(tester, sideways);
        }
        await settle();
        say('$what open: view ${view.physicalSize}');
        expect(sideways(), isTrue, reason: 'a full-screen $what turns');
        expect(viewer, findsOneWidget, reason: 'turning keeps the $what open');
        expect(await deviceAction('expect-landscape:$tag-$what-open'), isNull);
        await screenshot('$tag-3-$what-turned', device: true);

        await tester.binding.handlePopRoute();
        await pumpUntil(tester, () => !sideways());
        await settle();
        say('$what closed: view ${view.physicalSize}');
        expect(viewer, findsNothing);
        expect(sideways(), isFalse, reason: 'closing the $what stands it up');
        expect(noteBack, findsOneWidget, reason: "the note's page is open");
        expect(find.byType(NoteEditor), findsOneWidget);
        expect(scrolled(), under, reason: 'back at the same place');
        expect(await deviceAction('displays:$tag-$what-closed'), isNull);
        await screenshot('$tag-4-$what-closed-note-upright', device: true);
      }
      expect(tester.takeException(), isNull);
      say(
        'rotate right answered ${await deviceAction('rotate:right') ?? 'turned'}',
      );
    } else {
      expect(
        await deviceAction('rotate:left'),
        isNull,
        reason: 'an iPad turns',
      );
      await pumpUntil(tester, sideways);
      await settle();
      say('turned: view ${view.physicalSize}');
      expect(sideways(), isTrue, reason: 'the iPad turns the app');
      expect(await deviceAction('expect-landscape:$tag-2-turned'), isNull);
      await screenshot('$tag-2-turned-note', device: true);

      for (final MapEntry(key: what, value: (open, viewer))
          in viewers.entries) {
        final under = await open();
        expect(viewer, findsOneWidget);
        expect(sideways(), isTrue);
        await screenshot('$tag-3-$what', device: true);
        await tester.binding.handlePopRoute();
        await settle();
        expect(viewer, findsNothing);
        expect(
          sideways(),
          isTrue,
          reason: 'closing the $what leaves an iPad turned',
        );
        expect(find.byType(NoteEditor), findsOneWidget);
        expect(scrolled(), under, reason: 'back at the same place');
      }

      expect(await deviceAction('rotate:right'), isNull);
      await pumpUntil(tester, () => !sideways());
      await settle();
      expect(sideways(), isFalse, reason: 'the iPad turns back');
      expect(await deviceAction('expect-portrait:$tag-4-back'), isNull);
      await screenshot('$tag-4-back-upright', device: true);
      expect(tester.takeException(), isNull);
    }

    // kapynotes://notebooks (KAP-1064), with the note open under it: an
    // iPhone slides the notebook sidebar in over the note, as ☰ does, and an
    // iPad opens Notebooks beside the page, as the rail's Notebooks does. The
    // same link again within five seconds does nothing more, and
    // kapynotes://calendar does nothing at all.
    final panel = find.byKey(const ValueKey('sidebar-panel'));
    bool notebooksShown() => phone
        ? panel.evaluate().isNotEmpty
        : prefs.foldersShown && find.byType(NotebookTree).evaluate().isNotEmpty;
    Future<void> link(String to) async {
      expect(await deviceAction('openurl:$to'), isNull);
      await settle();
      await settle();
      say(
        'kapynotes://$to: notebooks ${notebooksShown() ? 'shown' : 'not shown'}',
      );
    }

    expect(find.byType(NoteEditor), findsOneWidget);
    expect(notebooksShown(), isFalse);
    await link('notebooks');
    expect(notebooksShown(), isTrue, reason: 'kapynotes://notebooks');
    expect(find.byType(NoteEditor, skipOffstage: false), findsOneWidget);
    if (phone) expect(noteBack, findsOneWidget, reason: 'the note under it');
    await screenshot('$tag-5-notebooks-link', device: true);

    await link('notebooks');
    expect(notebooksShown(), isTrue, reason: 'the same link again');
    if (phone) expect(noteBack, findsOneWidget);

    if (phone) {
      await tester.binding.handlePopRoute();
      await settle();
      expect(notebooksShown(), isFalse, reason: 'Back closes the sidebar');
      expect(noteBack, findsOneWidget, reason: 'and the note is still open');
      expect(find.byType(NoteEditor), findsOneWidget);
    }
    await screenshot('$tag-6-notebooks-closed', device: true);

    final shownBefore = notebooksShown();
    await link('calendar');
    expect(notebooksShown(), shownBefore, reason: 'kapynotes://calendar');
    expect(find.byType(NoteEditor), findsOneWidget);
    if (phone) expect(noteBack, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

const _beach =
    '/9j/4AAQSkZJRgABAgAAAQABAAD//gAPTGF2YzYxLjMuMTAwAP/bAEMACAwMDgwOEBAQEBAQ'
    'ExITFBQUExMTExQUFBUVFRkZGRUVFRQUFRUYGBkZGxwbGhoZGhwcHh4eJCQiIioqKzMzPv/E'
    'AL0AAQEAAgMBAQAAAAAAAAAAAAAGBQQHAgMIAQEBAAIDAQEBAAAAAAAAAAAAAAUGBwQIAwIB'
    'EAACAQEFBQUFBgUDAwQDAQAAAQIREjEFIQNBUYIEEzTCQ7JhkSIycRShQsEjgTOx0VJi8BWi'
    'BtLxo5JU4VPTJMODEQACAQIDAgkHCwQCAQQDAQAAAQIRAxIEITEFM7FBYYFREyIGs3JxFIM1'
    'MmJ0kVIH0aE0srRz8CNCFYJDU9LB4ZKiVCST/8AAEQgB4AKAAwEiAAIRAAMRAP/aAAwDAQAC'
    'EQMRAD8A4uk+Z1Neeno52Y2n8CUYqKblKUqKKW9uh3s4h1On96x1K/lWOnStvqft2P7rVK5X'
    'mV0HGX1+jZ6k5/TTjo1cXqx0pWpxi99nYve3IzFvT+g+j6f537v0lp2+n1+r07V9vp/d/cpn'
    'ZI7eO9Lubu1lCscfdjJ48EbiUnJNtd2Oz4UtPiLqoXMvcuxjfuKkp/DKUU8EmlGirry7X6CK'
    '1tXnOXko6jstxUllCSlGV0oyjWMk96bGjq85zEnHTdpqLk8oRUYxvlKUqRilvbSM3zUrEcP0'
    'o2eX1dOepOxN16C1dVS0+pJp3LN2s0r0OVduOIaUrOvq6k9OdmEqddaWq5alhpK9Vas50uRo'
    '9ouzxdnCvo5MeHFTZSne+Lp5T59Yv46esX//APSX1a021rXTYYyziHU6f3rHUr+VY6dK9Tqf'
    't2P7rVK5XmvravOcvJR1HZbipLKElKMrpRlGsZJ702i1rp/6f9H0/wA3936S07fT+o6vTtX2'
    'uns/cpnQwHNysRw7ShZ5fV056k7E5VWgtXVUtPqSadyo3aVUviR5272OVHbh8UlsWqUW1Pa+'
    '69mxr5TPSV6+lVZi9sT4Se1v4eTVdD5jE6OrznMScdN2mouTyhFRjG+UpSpGKW9tI2LOIdTp'
    '/esdSv5Vjp0r1Op+3Y/utUrleb3KStxxHSnZ5jV1J6c7EJUWutLVctTpySV6q1ZVWvhRnben'
    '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'
    'gXezdyufttRlavwai5R7s9usccHsemySrVFRuWc3kLico3cvNOSjLvQrTSWCa2rXbFtUZmYc'
    '9JRSlG099aV/SyZbT1YatbLrS/Jq/wCZJnYjM14YyWaTdquWm23WNZQdWnrbboktcKg4JVJ3'
    'KeI85l2ldpmIJJUlSM1RPZNLVvSrmpN0PmoHO3NYRyPM6stXV0bU5Uq7eoq0SSyjNK5bjjzm'
    '/wDjnM6NnoS+orW1lDTs0pT4tR1rnddQz5Y3lYvaNu2/lbK8tJbNOelScy298tfom3alRfHT'
    'DWmtJbNPlYakYDY19DU5bUlpasbM40qqp0qk1mm1czXJdNNJp1T2NE6mpJNNNPVNbGutAAH6'
    'foAAAAAAAAAKbCPG4O8TJTYR43B3jUzPAy6ONFg3J7xse08lIpgAV8y+AAAAAAAAAAAAAAAZ'
    'PD+1afF5GW5EYf2rT4vIy3IXN8IvNXGzmz7Qfe1j5nb8teAANAxOAAAAAAAAAAAAAAAcMAAx'
    'Sd/gAAAAAAAAAAAAAAApcJ8bg7xNFLhPjcHeNXM8FLo40UXxl7gzvsP3FopQAQByeAAAAAAA'
    'AAAAAAAAZPD+1afF5GXJDYf2rT4vIy5ITOcIvNXGzJ/hz8nc/nl+iAABHFwAAAAAAAAAB4am'
    'jDVpbVaXZtX/ACZ7g9bdydqSnbnKElslFuMlVU0a12HnctwuxcLkIzi9sZJSi6Ouqem0xMuR'
    'i5NxlZW6lafraMXPSnpUtKlbs07vkVQLhkfE+dyrSu0zMEkqSpGaomtLiVW3pic1NuhU854c'
    'yeYTdquXm23WNZQdWtsG9EtaKDilUi5GpI4U0MX57ltKOlpa1mEa0jY03SrbecoN3veXHLf8'
    'j5bWt9eP09KWc56lqta/DpqlMr76nSdzdt+zqkri+TtpXSsduvNWhQb26MzY1SV2OvwVxUrp'
    'WO3X5OKhUSIrmcD0NSz0X0KVtZS1LVaU+KeVM/aVulr6fM6cdXSlahKtHRqtHR5NJ3o6SPO1'
    'cuWZPC3B7GvR1p9XOeNi7dy8nhlKD2Nc60pKL0051ocX62D81CbjCPUiqUnWEa5f0udVR5E+'
    'cyyMRzHLaPMWepG1ZrTOSpWlbmtxPWs9LZcVedbfo2cRZrG85bLsU+eOj6VsdeahxiCs1cJg'
    '5twnYjlSNlyplvcq+pOauhqaFOpGzWtM07vk2S0L0LnwvXqej/r0E5azFu78Mtep6P8A+eip'
    'rAA9zaAAABTYR43B3iZKbCPG4O8amZ4GXRxosG5PeNj2nkpFMACvmXwAAAAAAAAAAAAAADJ4'
    'f2rT4vIy3IjD+1afF5GW5C5vhF5q42c2faD72sfM7flrwABoGJwAAAAAAAAAAAAAADhgAGKT'
    'v8AAAAAAAAAAAAAAAFLhPjcHeJopcJ8bg7xq5ngpdHGii+MvcGd9h+4tFKACAOTwAAAAAAAA'
    'AAAAAADJ4f2rT4vIy5IbD+1afF5GXJCZzhF5q42ZP8Ofk7n88v0QAAI4uAAAAAAAAAAAAAAA'
    'B8dAA7/KuCq5fHNfTtdZdetLOcdOzStfhhnXL2EqDxuWoXVScVLjXoe1Hhds27ypcgpdXWvQ'
    '1qug5F08Y5WcFKcunJ1rCk5Uz/qUKOqzMpI4mNvR5nW5e105WbVK5RdaXXp7yOnkY7bbpzPZ'
    '9O3jIi5uyO21Jrmlquh7VTnqchyNSRPQxaaglOFuW2VpRrnuUaehmIa+nr16crVKVyav+aRq'
    'uzO38S061qv69JpPL3LXxR061qv/AI6aGlq8tpTk5SjVvbWX8zB6nKTjSy7e+5U9rKaRqSNu'
    '3clHlrzM3rV6ceWq6nqiVlFxdHkzqUMjGT0lsy+38Tfjcrt0JSF3FtVDRKbCPG4O8Tri0UWE'
    'eNwd488zwMujjRaNya7wse08lIpgAV8zAAAAAAAAAAAAAAAAZPD+1afF5GW5EYf2rT4vIy3I'
    'XN8IvNXGzmz7Qfe1j5nb8teAANAxOAAAAAAAAAAAAAAAcMAAxSd/gAAAAAAAAAAAAAAApcJ8'
    'bg7xNFLhPjcHeNXM8FLo40UXxl7gzvsP3FopQAQByeAAAAAAAAAAAAAAAZPD+1afF5GXJDYf'
    '2rT4vIy5ITOcIvNXGzJ/hz8nc/nl+iAABHFwAAAAAAAAAAAAAAAPjoAHf5VwAAAAAAAADahz'
    'OrCKjGVEtlI/yMjHm4SraVjde6+xGEB5StxlyU50eErUJclH1rRmftKSqs0a0jEmwtV7c/s/'
    'A+Ozps1PPssOx1O8ho8xq6Frpys2qVyTu+ae883JM8T0omqNV5mbdmc7UlKEpQktkotprk0a'
    '1KTTxOSilOFt7ZWkq57lEz+lr6etWxK1Slcmr/mkQKPZGlcy0JbO6+bZ9H3ULllN95q1RXGr'
    '0aJd7SWi+ulrzuSk2cgAj9PmdbTioxlRK5Uj+KM5p87CVbasbr5V9iI+dicflej7i45feuXv'
    '0TbtSovjphrTWktmnPhqZQHSMlNKUXVM7mqTaakk0009U1saAAB+gAAAAAGTw/tWnxeRluRG'
    'H9q0+LyMtyFzfCLzVxs5s+0H3tY+Z2/LXgADQMTgAAAAAAAAAAAAAAHDAAMUnf4AAAAAAAAA'
    'AAAAAAKXCfG4O8TRS4T43B3jVzPBS6ONFF8Ze4M77D9xaKUAEAcngAAAAAAAAAAAAAAGTw/t'
    'WnxeRlyQ2H9q0+LyMuSEznCLzVxsyf4c/J3P55fogAARxcAAAAAAAAAAAAAAAD46AB3+VcAA'
    'AAAAAAAAAAAAAGdw7l9LX6nUjas2aZtX2tzW4wRTYR43B3jWzDatSabT02elE5ueELmfsxnG'
    'M4vHWMkmnS3J6p6bTYnhkXJuE7C2Rst0y3uRhdTQ1NGluNmtaZp3fJsuARMMzOO3vLn2/T99'
    'S/5jcmVu1dtOzKrfd1jq/qN6cyi4pEKj2RUz5bR1JOUo1bvdZfgzEz5KcaWHb33Rp7WbUb8J'
    'fJ9P3kFd3VmLGqSuxr/hXFSulY7debFQ0UZXT5qara972KnsRjXFwlZkqNHdH7JRlt1Pmxcu'
    '2JPC5QexrnXWnppz7DPR5iDWbo92b/A2ycRswnKFzpU05WlyFks5+T0uRT546P6NmvQZoGjH'
    'XdM1X1/xG4pKVxrOLRMQvQubHr1PR/16DsAD5PcyeH9q0+LyMtyIw/tWnxeRluQub4ReauNn'
    'Nn2g+9rHzO35a8AAaBicAAAAAAAAAAAAAAA4YABik7/AAAAAAAAAAAAAAABS4T43B3iaKXCf'
    'G4O8auZ4KXRxoovjL3BnfYfuLRSgAgDk8AAAAAAAAAAAAAAAyeH9q0+LyMuSGw/tWnxeRlyQ'
    'mc4ReauNmT/Dn5O5/PL9EAACOLgAAAAAAAAAAAAAAAfHQAO/yrgAAAAAAAAAAAAAAApsI8bg'
    '7xMlNhHjcHeNTM8DLo40WDcnvGx7TyUimABXzL4AAANCfKwdLPu+119rN8H0pOOx0PG5Zt3l'
    'ScVLjXoe1dBh3y808lVb8l+J5Izp0lCM71Wh7K6+UjZ5CK1tya5par6dunSYpHsjYegq5Onp'
    '/jPFxcbz6xJnl2M7e1ada1X9ek9lJo91KprI9UeTRv25PrMzh/atPi8jLg40RnNLE9WFeour'
    'WlLo09kc6kTmbMptSXIqU6TFvi/w1nd737ebyjt3JQsq1Ky2oTdLkmpQlLuP43VScaKOjbdC'
    'vBh9PEuXlFOcrEtsaSlTPeo0MwRLi47VQwPnN35zd88Gay92w25RWODUZuDpLBL4ZpVWsG1q'
    'tdQAD5IwAAAAAAAAAAAA4YABik7/AAAAAAAAAAAAAAAAAUuE+Nwd4milwnxuDvGrmeCl0caK'
    'L4y9wZ32H7i0UoAIA5PAAAAAAAAAAAAAAAMnh/atPi8jLkhsP7Vp8XkZckJnOEXmrjZk/wAO'
    'fk7n88v0QAAI4uAAAAAAAAAAAAAAAB8dAA7/ACrgAAAAAAAAAAAAAAApsI8bg7xMlNhHjcHe'
    'NTM8DLo40WDcnvGx7TyUimABXzL4AAAAAAAAAAAB1spnWzQ9AftT4wrqPxBmUw/tWnxeRmb1'
    'sM0p06b6VK1vlX2yyoad29GEsMuVVr9JTt4+JclujPwymbVy3GdmN2N5JzgqyuJxnGPfXwKj'
    'ipVctUkqkcbGjzGry9enKzapXJO669PeZDUw3mIyahG3HZKsY1y3OVTCmnNqWyjJ2xmt275s'
    'yjbuZbO2moSnb7lxJS70O1tSq4uqqlOKaa2VRQ6eLzjBKenblnWVpRrnuUKFJo8zpcxa6crV'
    'mlcpK+69LcccHQjpaFN3n4F3XnU5ZdSyN1tyxW6ztNykm62ZSoklVRVuVtKuxpUOVAcc6fPc'
    'xowUIalIqtFZi73XbFspdHF9GdrqrpUpT4p133QyoePaR5dPSYl3n4I3tu9OduEc7bTeuXxO'
    '6o4kouVlrFWVa0t9pho6umpQg8dLVhrQU4OsXWjo1c6baO89j1MdzhO1OUJxlCcG4yjJOMoy'
    'To4yT1TT0aewAAHmAAAcMAAxSd/gAAAAAAAAAAAAAAApcJ8bg7xNFLhPjcHeNXM8FLo40UXx'
    'l7gzvsP3FopQAQByeAAAAAAAAAAAAAAAZPD+1afF5GXJDYf2rT4vIy5ITOcIvNXGzJ/hz8nc'
    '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'
    '1zeTeWbyq81vp6B81/a1xem33c6ZewhPVcz3u5tqq4obPp09GzrqUVbq3nW5WxrNSTl2tnVa'
    'Uprpy6fDqlKtDHA3/pqUrJZrKibb9Pnmr9+R+Ll63N+nu5Oi31pT/HQnPWrO3Hp10lT6aF8/'
    '2+RpXttPrYLmHq0lgo9jrTZR9RvKSzdMq0tNxrR7LqUpSu6v6neitUTV7qrNax3JVburSmx0'
    'SMatdL7m1XSayWzL+J3+qf8ASs785Z/b7CEllL1Xhg1p1xpzaOT5+oo1zc+dq+zsyjVNaztO'
    'NaKndlcns72iw6tek74f2rT4vIy3JPk9FQ14StN5yXwNV9151Ki16H3mszalNUk/h+rJbG+t'
    'GNvHGZtZvedmdluUVlIRbcZQ1V29VUmovlPM/T0sn5ZILsLvUvpWvpMa1R6AAmDzAAAAAAAA'
    'AAAAOGAAYpO/wAAAAAAAAAAAAAAAUuE+Nwd4milwnxuDvGrmeCl0caKL4y9wZ32H7i0UoAIA'
    '5PAAAAAAAAAAAAAAAMnh/atPi8jLkhsP7Vp8XkZckJnOEXmrjZk/w5+Tufzy/RAAAji4AAAA'
    'AAAAAAAAAAAHx0ADv8q4AAAAAAAAAAAByRHU0+lBuKUlqxVItO1Kc061tSlqpuNHk6uG1xPG'
    'Wm7b1ZRc305VtOq1Fp+7GS046VVpycrVFJRyq1SlZ6eKOdmkJ6bjH4o6squVEk5VTTSSuSTr'
    'mpI6f6klqTnHSsWmvdhNxjdSSl7tZWnmqvJlIju7MKrwNYsVVji9rXdTx6fWrrs1VaFaWUvK'
    'rw0rXTEuV7K4ukwJTYR43B3j908IepJxU5rNqLlpxg5tK5Rnqxl9nzoZzDcMnpPUrNUkouuT'
    'ySzyjJu90u2ZExmd45Ts5rtVWidKSrt6qbebaXHdW8cpYz1qdy6oxipt6S2dnLkSq3zLUqHV'
    'tt/FRVW2qXyyimk3Sp+S2JJKjdm51yuzblWiv2mPfM1b92+VVndfvTV/oHzH9MVHOt73/wCf'
    'aUxZO8qd1aLTVUWnp6OUn47lzycP7SWGNEscMEe4lqsetNUqqWlV1M0QZB8q0out6upndXbR'
    'Zbczt9JttfZ+uedLttaVyJj1zL/+RfRLrp1dZdHvvdyp/wD0LWv+NzkeGvw7Kpquw3I2HknR'
    'ZJNZ+8qP3V/H5qp+OqrqL3m83tjkqKt117VK7rjHfUO6nuu+Nfx/Q9HzNaUhSn90v/j9CI9U'
    'vJ/C2ntrKL000bqnV0WyqVNCmvc+dhPS1KcZ/FWdqXc0qpyc4TcpOMK0bisNUY8GR+lok5Sa'
    'q6fDt/8AV+nzyPP6fbaVKVrS+u7aTKzdh7J//jKnRpq+Yu0d8ZCdXG9VLl7O7RutKJ4KN8yq'
    'zKZNWll96Sb2UddiqqZVae2h0syUoxSVcrTonStKZ35NZJt1vMctej+Bbf8AG1S7/Mz1fNJ2'
    'fy17vr61yyovXIg3lL8XpDEtdrjpo6bZa0/9yhS3PvC3KkLOOLUlSUrTUFR4a1vLFR102Vaf'
    'IY0G++WpRW1XaqNUpvbPyXL2b3L1927KufvE4s3YdO/t2aS1/Avsd8ZCVEr2sk3FYLlWlVVS'
    'wVaqtvLyGb5dNaqSTjHOqpTOj9LlX+D3maRMcpq9TX040/qzq391utPX2FXZ9f8APaVW9l7s'
    'ZrFBVpWvd1dXr8T/AKZzV4oy13K523C9FRm7EZPZ3v7lxYm1KdW6bW68lDuDzteh+2j27e39'
    'b8H+GhRqM7gA2D8AAAAAAAAAAAAOGAAYpO/wAAAAAAAAAAAAAAAUuE+Nwd4milwnxuDvGrme'
    'Cl0caKL4y9wZ32H7i0UoAIA5PAAAAAAAAAAAAAAAMnh/atPi8jLkhsP7Vp8XkZckJnOEXmrj'
    'Zk/w5+Tufzy/RAAAji4AAAAAAAAAAAAAAAHx0ADv8q4AAAAAAAAAAAABQrDE7X5kvdon+Wvi'
    'lGsY56lVauVaOrSpWtPXSwjqyiuvZTTbrpTqlsabpptXVdtJVvdCMe8MrFNu5s1fcm+SvJHq'
    'NJ5uwlXHs+TLqr1FI5cvSfUUJp9OUqpNStJWZ6dFG1JZqdYqqzyTo9vlVCEptWtN0hXTrGVl'
    'L3VGMX71E1X+l2nZk1m4+OL2X+ynWzaVY0dHVv8Abvk0m26+9nuplsN5xaj1vy6ft/ezr71X'
    'as2nVUom3TZlkVOe78xCE24Sp3dMcGmu6nSLdE/Sti0PPdeRzEs3bircpVr3cVt1WDWim8Gy'
    'r16tDIg31ys2m3kvln86X5n7LlXHa3fsSrTcrVd249vXMvWnaRr0/dt5jOf+53djwes26uv1'
    'qVSq1WlK01pWpuUSuUr7OT+LN/DsX60VK0od3nY92qae9JVeTWbvyqnSnojQ+pp9zdm3XLdS'
    'iX2fbmdY8xR1cU3W9OmVKUpRrYthDeqX3rhdVs7yq3Sm3FouevRQpL3RvB1l2Uqxrh/uxxNu'
    'Djo+10SrWuKtf8aaGiDffLU+89n3djdK35fr7an4+WpfJLLc71elsb9hNet2H/nt+TL7i7rf'
    'GQlSl6tdncua6Vf+HItvUbvuyeSae52VTZc3Vum7ZsO+bUlJ3/1K01TKTWSUb7s9pp/VKlLG'
    '2qdVVe2LzrtPNa8aJPTVPR/99qX8CF9VvvbbapSmsG+huVOrQpH+qz8kq5eUVBrB37M5pLXu'
    'uVzDtUVRqm2r5TRBvR5e0l71G9lNu5VaVfnQPlqJNzVHn+n60Vf8TJr1uzWmPX0S+4vH+3yO'
    'LB23erSmC5Xl2dzXY9V1MyHvUbonk78nuvVPtV69nVtJSzontbVpt0zySdFtSXoab5qr+HLd'
    'X0fp6to/fqkm6QdMsrVbnX+m77fUhFlL6/6+p6SiqarTbSqXMURboz0aP1ZV7rSVy1GiUo9y'
    'uNrEknqo0etXU7Yf2rT4vIy3JHlNKxr6ck637KX6be9716lVa9D1zWYtOaeL/HqfW+Yx146v'
    '281vOxO08UfVIKtJR17a9ySSZ5n6eln1Pyz6kD2Fz6v4r7zGdUegAJg8wAAAAAAAAAAADhgA'
    'GKTv8AAAAAAAAAAAAAAAFLhPjcHeJopcJ8bg7xq5ngpdHGii+MvcGd9h+4tFKACAOTwAAAam'
    'v939fwNs1Nf7v6/gSu7fzdr/AJfokTe6Pz1n/n5OQ0Pvfp+Jtmpofe/T8TbG8vzd3/j+iI3v'
    '+evf8PJxAAIohAAADJ4f2rT4vIy5IbD+1afF5GXJCZzhF5q42ZP8Ofk7n88v0QAAI4uAAAAA'
    'AAAAAAAAAAB8dAA7/KuAAAAAAAAAAAAXehFqjTc5Taill09SEm8nKbTsPNvKKnmksme0VZ1F'
    'OcMqwna92EoSmox6n5q0ouTcX8UYuNVKNrMn3ia+7o2aNSj79bpOUU7UX7qyrGNmrTd7Gpi2'
    'pOFhRpHP73xVVFbajG1Z2LKOSTToUx5LNSk32aWLR1lFNR/4vX+q6aFceWvt1wJV0dWqpdD/'
    'AK5dCeKbCPG4O8fn+lRalTWdq24Qi9NQ6jVnKL1NSKr72a2Ud5mMO5KGlLUj1c5UpWFMouaU'
    'n7zVJXqjfqS9/P5aVqaU231YLldHXZh2c5c9z53Lwz1qTk6RVxukLjdFanrRRb/AsM4zdtZx'
    'Va5Uuy3baqlPkeTUVSXupqzt27FTKkaVf2mnLmVL7n+9/wCVrn+iOsuYTu00s631/TZl6eyh'
    'SI5S9pWDWiTo40ouSmPl102ImrW5893MVmcG4KMsM7Sgox/wwq89JVlok4xb0NEGRXK50tq+'
    'laZf5fk92VTouWfu1dLSqsvRveqUpnUm/W7H1/wlxU5nXqLwt8ZB1/vrRVo4XE6Ub2OFXTC6'
    '02UdTfT+7JSSllFVcaOrr87651+Z1l70XNONfvSTq6NO/LNO5J3UNJ8xX7n27c6bNzp+h0ev'
    'aWcavLOrWe/Kir86kQspdrXA1rrrFrn0cqUa28rerqU6G582pY+xcay1SnbktXR0g7ijSSSc'
    'quspayUqtGoDIPlbNmrk1Lao1/GuTPz6aqrGUpb/AHNlK78/5u8lvXLDVcenXhlTpdKLpLgt'
    '87vaUlerF6Yuzu4a1ao5YKJ1VKNrXQycvdlX4lWu29Z1yyVFTOTW+48XnYo9sq0qs6/Ou6l2'
    'w0vqfh925Uvvyor06La1t2n4uZazsKuW+6jVKXXXZEKsnfivhq0vrR1dHFcunXoUeG5c/bin'
    '2blJQ5Z2tZYZwVVipFJNTbT6tK6LRBvvlnHOr2XKss/Sv4n6+WStPqLLZTP2V9m8m/W7H161'
    '6lJ8S5y8/wC5yGlL9auipC49XTqg+tGY5ainCl1JZbqt5LN7f0Zmv0JfkpqXMRiotVtbdll3'
    '5ZlbZ9Sq5jLXFN1T1WL/AArq29dXxnN3ivLXMpvCMblazsq53sOKkrlz4nGUk3Wq2ncHWp1t'
    'eh7u9bW2X4P7ih0PQAHufgAAAAAAAAAAABwwADFJ3+AAAAAAAAAAAAAAAClwnxuDvE0UuE+N'
    'wd41czwUujjRRfGXuDO+w/cWilABAHJ4AAAAAAAAAAAAAABk8P7Vp8XkZckNh/atPi8jLkhM'
    '5wi81cbMn+HPydz+eX6IAAEcXAAAAAAAAAAAAAAAA+OgAd/lXAAAAAAAAAAAAAKCOGWqV1Jx'
    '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';

const _walk =
    'AAAAIGZ0eXBpc29tAAACAGlzb21pc28yYXZjMW1wNDEAAAAIZnJlZQAAOBttZGF0AAACrQYF'
    '//+p3EXpvebZSLeWLNgg2SPu73gyNjQgLSBjb3JlIDE2NCByMzE5MSA0NjEzYWMzIC0gSC4y'
    'NjQvTVBFRy00IEFWQyBjb2RlYyAtIENvcHlsZWZ0IDIwMDMtMjAyNCAtIGh0dHA6Ly93d3cu'
    'dmlkZW9sYW4ub3JnL3gyNjQuaHRtbCAtIG9wdGlvbnM6IGNhYmFjPTEgcmVmPTEgZGVibG9j'
    'az0xOjA6MCBhbmFseXNlPTB4MzoweDExMyBtZT1oZXggc3VibWU9MiBwc3k9MSBwc3lfcmQ9'
    'MS4wMDowLjAwIG1peGVkX3JlZj0wIG1lX3JhbmdlPTE2IGNocm9tYV9tZT0xIHRyZWxsaXM9'
    'MCA4eDhkY3Q9MSBjcW09MCBkZWFkem9uZT0yMSwxMSBmYXN0X3Bza2lwPTEgY2hyb21hX3Fw'
    'X29mZnNldD0wIHRocmVhZHM9NyBsb29rYWhlYWRfdGhyZWFkcz0xIHNsaWNlZF90aHJlYWRz'
    'PTAgbnI9MCBkZWNpbWF0ZT0xIGludGVybGFjZWQ9MCBibHVyYXlfY29tcGF0PTAgY29uc3Ry'
    'YWluZWRfaW50cmE9MCBiZnJhbWVzPTMgYl9weXJhbWlkPTIgYl9hZGFwdD0xIGJfYmlhcz0w'
    'IGRpcmVjdD0xIHdlaWdodGI9MSBvcGVuX2dvcD0wIHdlaWdodHA9MSBrZXlpbnQ9MjUwIGtl'
    'eWludF9taW49MTUgc2NlbmVjdXQ9NDAgaW50cmFfcmVmcmVzaD0wIHJjX2xvb2thaGVhZD0x'
    'MCByYz1jcmYgbWJ0cmVlPTEgY3JmPTM1LjAgcWNvbXA9MC42MCBxcG1pbj0wIHFwbWF4PTY5'
    'IHFwc3RlcD00IGlwX3JhdGlvPTEuNDAgYXE9MToxLjAwAIAAAAdoZYiEAD//lAGxdq+ZXwH/'
    'vFRp1p4AcQ//ny9RVkcU0u6WHH3zNszTZoIjS3NRg/poRcpIONmWowbWSwqQZUVIwUu6nnen'
    'OnotPb79/ytM4Rv7wvIzzG4aKQkXAYCLyUR9KwUBecML48OomhdG/aVGGD/HjVP7H4hzDQJd'
    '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'
    'AB61AAAf6gAAIlYAACOGAAAltAAAJvcAACgDAAApTwAAK78AACzkAAAuJwAAL1AAADE4AAAy'
    'cQAAM4sAADTZAAAEaXRyYWsAAABcdGtoZAAAAAMAAAAAAAAAAAAAAAIAAAAAAAAH0AAAAAAA'
    'AAAAAAAAAQEAAAAAAQAAAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAAAAAAEAAAAAAAAAAAAAA'
    'AAAAACRlZHRzAAAAHGVsc3QAAAAAAAAAAQAAB9AAAAQAAAEAAAAAA+FtZGlhAAAAIG1kaGQA'
    'AAAAAAAAAAAAAAAAAKxEAAFciFXEAAAAAAAtaGRscgAAAAAAAAAAc291bgAAAAAAAAAAAAAA'
    'AFNvdW5kSGFuZGxlcgAAAAOMbWluZgAAABBzbWhkAAAAAAAAAAAAAAAkZGluZgAAABxkcmVm'
    'AAAAAAAAAAEAAAAMdXJsIAAAAAEAAANQc3RibAAAAH5zdHNkAAAAAAAAAAEAAABubXA0YQAA'
    'AAAAAAABAAAAAAAAAAAAAQAQAAAAAKxEAAAAAAA2ZXNkcwAAAAADgICAJQACAASAgIAXQBUA'
    'AAAAAH6LAAB+iwWAgIAFEghW5QAGgICAAQIAAAAUYnRydAAAAAAAAH6LAAB+iwAAACBzdHRz'
    'AAAAAAAAAAIAAABXAAAEAAAAAAEAAACIAAAAfHN0c2MAAAAAAAAACQAAAAEAAAABAAAAAQAA'
    'AAIAAAADAAAAAQAAAAkAAAACAAAAAQAAAAoAAAADAAAAAQAAABEAAAACAAAAAQAAABIAAAAD'
    'AAAAAQAAABkAAAACAAAAAQAAABoAAAADAAAAAQAAAB0AAAAJAAAAAQAAAXRzdHN6AAAAAAAA'
    'AAAAAABYAAAAlwAAAKEAAAA9AAAARgAAAE0AAABFAAAATgAAAGsAAABSAAAAWAAAAF4AAABr'
    'AAAAVAAAAF4AAAByAAAAVgAAAE4AAABsAAAAUAAAAFoAAABXAAAAYwAAAHYAAABXAAAAXAAA'
    'AFcAAABPAAAAYgAAAGIAAABnAAAAWgAAAFsAAAB8AAAATQAAAFMAAABZAAAAUAAAAHEAAABk'
    'AAAAVwAAAFkAAABYAAAAVgAAAHEAAABVAAAAVQAAAGIAAABWAAAAbwAAAGkAAABJAAAAWgAA'
    'AFYAAABiAAAAbwAAAG4AAABRAAAAYAAAAFEAAABVAAAAXwAAAFYAAAB0AAAAXwAAAF4AAABb'
    'AAAAYgAAAFwAAABxAAAAVwAAAFoAAABgAAAAWAAAAF4AAABYAAAAVwAAAGcAAABaAAAAegAA'
    'AFkAAABaAAAAZQAAAFoAAABWAAAAWgAAAEEAAACGAAAABQAAAIRzdGNvAAAAAAAAAB0AAAu4'
    'AAAMYgAADZMAAA6AAAARXgAAEqAAABPWAAAU8AAAFy8AABgJAAAaQAAAG3gAAB28AAAexQAA'
    'IU4AACJqAAAk/QAAJckAACcKAAAoEAAAKr0AACvaAAAs9gAALjcAADBwAAAxXwAAMn4AADOe'
    'AAA1VQAAABpzZ3BkAQAAAHJvbGwAAAACAAAAAf//AAAAHHNiZ3AAAAAAcm9sbAAAAAEAAABY'
    'AAAAAQAAAGF1ZHRhAAAAWW1ldGEAAAAAAAAAIWhkbHIAAAAAAAAAAG1kaXJhcHBsAAAAAAAA'
    'AAAAAAAALGlsc3QAAAAkqXRvbwAAABxkYXRhAAAAAQAAAABMYXZmNjEuMS4xMDA=';
