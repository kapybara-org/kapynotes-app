import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/share_inbox.dart';

/// The inbox other apps' shares wait in: what a share's folder must hold to
/// be taken, that each is taken once, and what is left out of it.

late Directory root;

ShareInbox _inbox() => ShareInbox(root: () async => root);

/// A share's folder as the platform leaves it: [files] by name and type,
/// each with a few bytes, and its record written last unless [complete] is
/// false.
Directory _share(
  String id, {
  Map<String, String> files = const {},
  List<Map<String, Object?>>? listed,
  int over = 0,
  int unread = 0,
  List<String> tooBig = const [],
  String? words,
  String? into,
  Map<String, Object?> extra = const {},
  bool complete = true,
}) {
  final dir = Directory('${root.path}/$id')..createSync(recursive: true);
  var n = 0;
  final records = <Map<String, Object?>>[];
  for (final MapEntry(key: name, value: mime) in files.entries) {
    n++;
    File('${dir.path}/$name').writeAsBytesSync([n, n, n]);
    records.add({'file': name, 'mime': mime, 'bytes': 3});
  }
  if (complete) {
    File('${dir.path}/share.json').writeAsStringSync(
      jsonEncode({
        'version': 1,
        'files': listed ?? records,
        'over': over,
        'unread': unread,
        'tooBig': tooBig,
        'words': ?words,
        'into': ?into,
        ...extra,
      }),
    );
  }
  return dir;
}

List<String> _left() =>
    root
        .listSync()
        .map((entry) => entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty))
        .toList()
      ..sort();

void main() {
  setUp(() => root = Directory.systemTemp.createTempSync('share-inbox-'));
  tearDown(() => root.deleteSync(recursive: true));

  test('nothing waits in an empty or missing inbox', () async {
    expect(await _inbox().hasWaiting, isFalse);
    expect(await _inbox().take(), isNull);
    root.deleteSync(recursive: true);
    expect(await _inbox().take(), isNull);
    root.createSync();
  });

  test('a share is taken with its files, names and types, in order', () async {
    _share('a', files: {'IMG_1.jpg': 'image/jpeg', 'Clip.mp4': 'video/mp4'});
    _share('b', files: {'Memo.m4a': 'audio/mp4'});
    final inbox = _inbox();
    expect(await inbox.hasWaiting, isTrue);
    final batch = (await inbox.take())!;
    final files = batch.items.files;
    expect(files.map((file) => file.name), [
      'IMG_1.jpg',
      'Clip.mp4',
      'Memo.m4a',
    ]);
    expect(files.map((file) => file.mimeType), [
      'image/jpeg',
      'video/mp4',
      'audio/mp4',
    ]);
    expect(await File(files.first.path).readAsBytes(), [1, 1, 1]);
    expect(batch.items.over, 0);
    expect(batch.items.unread, 0);
    expect(batch.items.words, isNull);
  });

  test('each share is taken once, and let go of when done', () async {
    _share('a', files: {'IMG_1.jpg': 'image/jpeg'});
    final inbox = _inbox();
    final batch = (await inbox.take())!;
    expect(await inbox.hasWaiting, isFalse);
    expect(await inbox.take(), isNull);
    expect(_left(), ['.taking-a']);
    await batch.done();
    await batch.done();
    expect(_left(), isEmpty);
  });

  test('a share still being copied is not taken', () async {
    _share('a', files: {'IMG_1.jpg': 'image/jpeg'}, complete: false);
    Directory('${root.path}/.tmp-b').createSync();
    expect(await _inbox().take(), isNull);
    expect(_left(), ['.tmp-b', 'a']);
  });

  test('a share an earlier run took and never let go of waits again', () async {
    _share('a', files: {'IMG_1.jpg': 'image/jpeg'});
    final first = _inbox();
    expect(await first.take(), isNotNull);
    expect(await first.take(), isNull);
    final next = _inbox();
    final again = (await next.take())!;
    expect(again.items.files.single.name, 'IMG_1.jpg');
    await again.done();
    expect(_left(), isEmpty);
  });

  test('what was left behind and what was said add up across shares', () async {
    _share(
      'a',
      files: {'IMG_1.jpg': 'image/jpeg'},
      over: 3,
      tooBig: ['Long film.mov'],
      words: '  Make a note of this  ',
    );
    _share('b', unread: 1, words: 'and remind me Friday');
    final items = (await _inbox().take())!.items;
    expect(items.over, 3);
    expect(items.unread, 1);
    expect(items.tooBig, ['Long film.mov']);
    expect(items.words, 'Make a note of this\nand remind me Friday');
  });

  test('a share for a note and one for Kapy AI are taken one after the '
      'other, each as it goes', () async {
    _share('a', files: {'IMG_1.jpg': 'image/jpeg'}, into: 'note');
    _share('b', files: {'IMG_2.jpg': 'image/jpeg'}, into: 'kapyAi');
    _share('c', files: {'IMG_3.jpg': 'image/jpeg'}, into: 'note');
    _share('d', files: {'IMG_4.jpg': 'image/jpeg'});
    final inbox = _inbox();
    final first = (await inbox.take())!;
    expect(first.items.toNote, isTrue);
    expect(first.items.files.map((file) => file.name), [
      'IMG_1.jpg',
      'IMG_3.jpg',
    ]);
    final next = (await inbox.take())!;
    expect(next.items.toNote, isFalse);
    expect(next.items.files.map((file) => file.name), [
      'IMG_2.jpg',
      'IMG_4.jpg',
    ]);
    expect(await inbox.take(), isNull);
  });

  test(
    'a file named outside its folder, missing, or not media is left out',
    () async {
      final dir = _share(
        'a',
        files: {'IMG_1.jpg': 'image/jpeg'},
        complete: false,
      );
      File('${root.path}/secret.jpg').writeAsBytesSync([9]);
      File('${dir.path}/report.pdf').writeAsBytesSync([9]);
      File('${dir.path}/.hidden.jpg').writeAsBytesSync([9]);
      File('${dir.path}/share.json').writeAsStringSync(
        jsonEncode({
          'files': [
            {'file': 'IMG_1.jpg', 'mime': 'image/jpeg'},
            {
              'file': '../secret.jpg',
              'name': 'secret.jpg',
              'mime': 'image/jpeg',
            },
            {'file': 'sub/x.jpg', 'name': 'x.jpg', 'mime': 'image/jpeg'},
            {'file': '.hidden.jpg', 'name': 'h.jpg', 'mime': 'image/jpeg'},
            {
              'file': 'report.pdf',
              'name': 'report.pdf',
              'mime': 'application/pdf',
            },
            {'file': 'gone.jpg', 'name': 'gone.jpg', 'mime': 'image/jpeg'},
            {'file': 7, 'mime': 'image/jpeg'},
            'nonsense',
          ],
          'unread': 1,
        }),
      );
      final items = (await _inbox().take())!.items;
      expect(items.files.map((file) => file.name), ['IMG_1.jpg']);
      expect(items.unread, 7);
    },
  );

  test(
    'a record that can\'t be read is taken and cleared, with nothing in it',
    () async {
      final dir = Directory('${root.path}/a')..createSync();
      File('${dir.path}/share.json').writeAsStringSync('{not json');
      final batch = (await _inbox().take())!;
      expect(batch.items.isEmpty, isTrue);
      await batch.done();
      expect(_left(), isEmpty);
    },
  );

  test(
    'sweep clears copies given up on after a day and shares after a week',
    () async {
      _share('a', files: {'IMG_1.jpg': 'image/jpeg'});
      Directory('${root.path}/.tmp-b').createSync();
      Directory('${root.path}/.seen').createSync();
      final inbox = _inbox();
      await inbox.sweep(now: DateTime.now().add(const Duration(hours: 2)));
      expect(_left(), ['.seen', '.tmp-b', 'a']);
      await inbox.sweep(now: DateTime.now().add(const Duration(days: 2)));
      expect(_left(), ['.seen', 'a']);
      await inbox.sweep(now: DateTime.now().add(const Duration(days: 8)));
      expect(_left(), ['.seen']);
    },
  );

  test('sweep never clears a share this run is holding', () async {
    _share('a', files: {'IMG_1.jpg': 'image/jpeg'});
    final inbox = _inbox();
    final batch = (await inbox.take())!;
    await inbox.sweep(now: DateTime.now().add(const Duration(days: 30)));
    expect(_left(), ['.taking-a']);
    await batch.done();
  });

  test('the platform saying a share arrived is heard', () async {
    final inbox = _inbox();
    var heard = 0;
    inbox.arrivals.addListener(() => heard++);
    inbox.debugArrived();
    expect(heard, 1);
  });

  group('words shared as text or a link', () {
    test('are taken with their rich text, title and links', () async {
      _share(
        'a',
        files: {'IMG_1.jpg': 'image/jpeg'},
        extra: {
          'text': 'Trip\nTickets',
          'html': '<h2>Trip</h2><p>Tickets</p>',
          'subject': '  Holiday  ',
          'links': ['https://example.com/trip'],
        },
      );
      final batch = (await _inbox().take())!;
      final items = batch.items;
      expect(items.isEmpty, isFalse);
      expect(items.files.map((file) => file.name), ['IMG_1.jpg']);
      final text = items.texts.single;
      expect(text.text, 'Trip\nTickets');
      expect(text.html, '<h2>Trip</h2><p>Tickets</p>');
      expect(text.subject, 'Holiday');
      expect(text.links, ['https://example.com/trip']);
      expect(text.cut, isFalse);
      expect(items.unreadText, isFalse);
      await batch.done();
    });

    test('leave out a subject that only introduces them', () async {
      _share('a', extra: {'text': '"domain"', 'subject': 'Including link: '});
      final items = (await _inbox().take())!.items;
      expect(items.texts.single.text, '"domain"');
      expect(items.texts.single.subject, isNull);
    });

    test('with no files are a share of their own', () async {
      _share('a', extra: {'text': 'Call the plumber'});
      final items = (await _inbox().take())!.items;
      expect(items.files, isEmpty);
      expect(items.isEmpty, isFalse);
      expect(items.texts.single.text, 'Call the plumber');
    });

    test('keep only web addresses as links', () async {
      _share(
        'a',
        extra: {
          'links': [
            'https://example.com/a',
            'file:///private/var/mobile/secret.txt',
            'javascript:alert(1)',
            'http://',
            'https://example.com/with space',
            42,
          ],
        },
      );
      final items = (await _inbox().take())!.items;
      expect(items.texts.single.links, ['https://example.com/a']);
    });

    test(
      'that are only spaces, or only other addresses, are nothing',
      () async {
        _share(
          'a',
          extra: {
            'text': '  \n ',
            'links': ['mailto:a@b.c'],
          },
        );
        final items = (await _inbox().take())!.items;
        expect(items.texts, isEmpty);
        expect(items.isEmpty, isTrue);
      },
    );

    test('past the most a share keeps are cut, and say so', () async {
      _share(
        'a',
        extra: {
          'text': 'a' * (SharedText.maxChars + 10),
          'html': '<p>${'a' * (SharedText.maxChars * 4 + 1)}</p>',
        },
      );
      final text = (await _inbox().take())!.items.texts.single;
      expect(text.text!.length, SharedText.maxChars);
      expect(text.html, isNull);
      expect(text.cut, isTrue);
    });

    test('the platform cut already say so', () async {
      _share('a', extra: {'text': 'Start', 'cut': true});
      expect((await _inbox().take())!.items.texts.single.cut, isTrue);
    });

    test('that couldn\'t be read are said to be, with nothing else in the '
        'share', () async {
      _share('a', extra: {'textUnread': true});
      final items = (await _inbox().take())!.items;
      expect(items.unreadText, isTrue);
      expect(items.texts, isEmpty);
      expect(items.isEmpty, isTrue);
    });

    test('from two shares are taken together, in order', () async {
      _share('a', extra: {'text': 'First'});
      _share('b', extra: {'textUnread': true});
      _share(
        'c',
        extra: {
          'links': ['https://example.com'],
        },
      );
      final items = (await _inbox().take())!.items;
      expect(items.texts.map((text) => text.text ?? text.links.single), [
        'First',
        'https://example.com',
      ]);
      expect(items.unreadText, isTrue);
    });
  });
}
