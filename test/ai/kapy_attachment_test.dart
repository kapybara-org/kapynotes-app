import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_store.dart';
import 'package:kapy_notes/ai/kapy_attachment.dart';
import 'package:kapy_notes/ai/kapy_chat_records.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/video/video_ingest.dart';

import 'ai_fakes.dart';

final _hash = 'a' * 64;
final _thumb = 'b' * 64;

KapyAttachment _file(
  String name, {
  KapyAttachmentKind kind = KapyAttachmentKind.file,
  String? hash,
}) => KapyAttachment(
  kind: kind,
  hash: hash ?? _hash,
  name: name,
  mime: 'application/pdf',
  bytes: 1200,
);

Uint8List _png(int width, int height) => img.encodePng(
  img.Image(width: width, height: height)..clear(img.ColorRgb8(20, 120, 200)),
);

Uint8List _wav(int seconds) {
  const rate = 8000;
  final data = rate * seconds;
  final bytes = ByteData(44 + data);
  void tag(int at, String value) {
    for (var i = 0; i < 4; i++) {
      bytes.setUint8(at + i, value.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  bytes.setUint32(4, 36 + data, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little);
  bytes.setUint16(22, 1, Endian.little);
  bytes.setUint32(24, rate, Endian.little);
  bytes.setUint32(28, rate, Endian.little);
  bytes.setUint16(32, 1, Endian.little);
  bytes.setUint16(34, 8, Endian.little);
  tag(36, 'data');
  bytes.setUint32(40, data, Endian.little);
  return bytes.buffer.asUint8List();
}

void main() {
  group('the description', () {
    test('goes through JSON and back as it was', () {
      final picture = KapyAttachment(
        kind: KapyAttachmentKind.picture,
        hash: _hash,
        name: 'Receipt.jpg',
        mime: 'image/jpeg',
        bytes: 48000,
        width: 1200,
        height: 1600,
        thumbHash: _thumb,
      );
      final video = KapyAttachment(
        kind: KapyAttachmentKind.video,
        hash: _thumb,
        name: 'Site visit.mov',
        mime: 'video/quicktime',
        bytes: 9000000,
        width: 1920,
        height: 1080,
        durationMs: 64000,
      );
      for (final file in [picture, video, _file('Lease.pdf')]) {
        expect(
          KapyAttachment.fromJson(jsonDecode(jsonEncode(file.toJson()))),
          file,
        );
      }
    });

    test('from another device is read as untrusted', () {
      final good = _file('x.pdf').toJson();
      expect(KapyAttachment.fromJson({...good, 'h': '../../etc'}), isNull);
      expect(KapyAttachment.fromJson({...good, 'k': 'program'}), isNull);
      expect(KapyAttachment.fromJson({...good, 'b': -1}), isNull);
      expect(KapyAttachment.fromJson({...good, 'n': ''}), isNull);
      expect(
        KapyAttachment.fromJson({...good, 't': 'nope'})!.thumbHash,
        isNull,
      );
      final named = KapyAttachment.fromJson({
        ...good,
        'n': '../../invoice\u202Efdp.exe',
      })!;
      expect(named.name, 'invoicefdp.exe');
      final long = KapyAttachment.fromJson({...good, 'n': '${'a' * 300}.pdf'})!;
      expect(long.name.length, KapyAttachment.nameMax);
      expect(long.name, endsWith('.pdf'));
      expect(
        KapyAttachment.listOf([for (var i = 0; i < 12; i++) good, 'junk']),
        hasLength(KapyAttachment.perQuestion),
      );
    });

    test('becomes the note attachment the editor would make', () {
      final key = Uint8List(32);
      final picture = KapyAttachment(
        kind: KapyAttachmentKind.picture,
        hash: _hash,
        name: 'Card.jpg',
        mime: 'image/jpeg',
        bytes: 1000,
        width: 800,
        height: 600,
        thumbHash: _thumb,
      ).toNoteRef(key: key, offset: 3);
      expect(picture, isA<NoteImageRef>());
      picture as NoteImageRef;
      expect(
        (picture.offset, picture.hash, picture.width, picture.thumbHash),
        (3, _hash, 800, _thumb),
      );
      final video = KapyAttachment(
        kind: KapyAttachmentKind.video,
        hash: _hash,
        name: 'Clip.mp4',
        mime: 'video/mp4',
        bytes: 1000,
        width: 640,
        height: 360,
        durationMs: 4000,
      ).toNoteRef(key: key);
      expect((video as NoteVideoRef).durationMs, 4000);
      final audio = _file(
        'Call.m4a',
        kind: KapyAttachmentKind.audio,
      ).toNoteRef(key: key);
      expect((audio as NoteFileRef).name, 'Call.m4a');
      expect(_file('Lease.pdf').toNoteRef(key: key), isA<NoteFileRef>());
    });

    test('says what kind each file is', () {
      expect(
        kapyAttachmentKindOf('IMG_1.HEIC', null),
        KapyAttachmentKind.picture,
      );
      expect(kapyAttachmentKindOf('a.mov', null), KapyAttachmentKind.video);
      expect(kapyAttachmentKindOf('a.webm', null), KapyAttachmentKind.file);
      expect(kapyAttachmentKindOf('a.mp3', null), KapyAttachmentKind.audio);
      expect(
        kapyAttachmentKindOf('voice', 'audio/ogg'),
        KapyAttachmentKind.audio,
      );
      expect(kapyAttachmentKindOf('a.docx', null), KapyAttachmentKind.file);
      expect(kapyAttachmentKindOf('a.zip', null), KapyAttachmentKind.file);
    });

    test('a WAV says how long it plays', () {
      expect(wavDurationMs(_wav(3)), 3000);
      expect(wavDurationMs(Uint8List.fromList(utf8.encode('not a wav'))), null);
    });
  });

  group('the record', () {
    KapyMessage asked(List<KapyAttachment> attached, {String text = 'Q'}) =>
        KapyMessage(
          id: 'm1',
          role: KapyRole.user,
          text: text,
          at: testNow,
          attached: attached,
        );

    test('carries a question\'s files, and the local store keeps them', () {
      final message = asked([_file('Lease.pdf'), _file('Call.m4a')]);
      final parts = chatMessageParts('c1', message);
      final back = chatMessageOf([
        for (final part in parts)
          ChatMessagePart.fromPayload(
            jsonDecode(jsonEncode(part.toPayload())),
          )!,
      ])!;
      expect(back.attached, message.attached);

      final store = KapyAiStore(MemoryStore());
      store.writeChats([
        KapyChat(
          id: 'c1',
          title: 'Lease',
          createdAt: testNow,
          updatedAt: testNow,
          model: KapyModel.cloud,
          messages: [message],
        ),
      ], const {});
      expect(
        store.readChats().single.messages.single.attached,
        message.attached,
      );
    });

    test('a question with many long names still fits its part', () {
      final files = [
        for (var i = 0; i < KapyAttachment.perQuestion; i++)
          _file(
            '${'b' * (KapyAttachment.nameMax - 6)}$i.pdf',
            hash: '$i'.padLeft(64, 'c'),
          ),
      ];
      final message = KapyMessage(
        id: 'm1',
        role: KapyRole.user,
        text: 'What changed between these? ' * 200,
        at: testNow,
        attached: files,
        mentions: [
          for (var i = 0; i < 6; i++)
            KapyMention(
              kind: KapyMentionKind.folder,
              id: 'folder-$i',
              label: 'Clients and projects for the second half $i',
            ),
        ],
      );
      final parts = chatMessageParts('c1', message);
      for (final part in parts) {
        expect(
          utf8.encode(jsonEncode(part.toPayload())).length,
          lessThanOrEqualTo(chatPayloadMax),
        );
      }
      final back = chatMessageOf(parts)!;
      expect(back.attached, hasLength(KapyAttachment.perQuestion));
      expect(back.attached.first.name, matches(RegExp(r'^b+…b+0\.pdf$')));
      expect(back.attached.first.name.length, lessThanOrEqualTo(40));
      expect(back.attached.first.hash, files.first.hash);
      expect(back.text, message.text);
    });

    test('names that fit are kept whole', () {
      final files = [
        for (var i = 0; i < KapyAttachment.perQuestion; i++)
          _file(
            '${'b' * (KapyAttachment.nameMax - 6)}$i.pdf',
            hash: '$i'.padLeft(64, 'c'),
          ),
      ];
      final back = chatMessageOf(chatMessageParts('c1', asked(files)))!;
      expect(back.attached, files);
    });

    test('an old record without files reads as before', () {
      final parts = chatMessageParts('c1', asked(const []));
      expect(parts.single.toPayload().containsKey('attached'), isFalse);
    });
  });

  group('the store', () {
    late Directory temp;
    late KapyAttachmentStore store;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('kapy-attach-');
      store = KapyAttachmentStore(
        blobs: BlobStore(
          directory: Directory('${temp.path}/ai-attachments'),
          sweepGrace: Duration.zero,
        ),
        videoMetadata: (file) async =>
            const VideoMetadata(width: 640, height: 360, durationMs: 4000),
      );
    });

    tearDown(() => temp.delete(recursive: true));

    Future<XFile> write(String name, List<int> bytes) async {
      final file = File('${temp.path}/$name');
      await file.writeAsBytes(bytes);
      return XFile(file.path, name: name);
    }

    testWidgets('keeps each kind as a note would, and says what it refused', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await Directory('${temp.path}/Folder').create();
        final batch = await store.addFiles([
          await write('Card.png', _png(300, 200)),
          await write('Clip.mp4', List.filled(64, 1)),
          await write('Call.wav', _wav(2)),
          await write('Lease.txt', utf8.encode('Rent is due on the 5th')),
          await write('Empty.txt', const []),
          XFile('${temp.path}/Folder', name: 'Folder'),
        ], maxBytes: 25 * 1024 * 1024);
        expect(
          [for (final file in batch.attached) file.kind],
          [
            KapyAttachmentKind.picture,
            KapyAttachmentKind.video,
            KapyAttachmentKind.audio,
            KapyAttachmentKind.file,
          ],
        );
        final [card, clip, call, lease] = batch.attached;
        expect((card.width, card.height), (300, 200));
        expect((clip.durationMs, clip.mime), (4000, 'video/mp4'));
        expect((call.durationMs, call.mime), (2000, 'audio/wav'));
        expect(lease.name, 'Lease.txt');
        expect(
          await (await store.fileFor(lease))!.readAsString(),
          'Rent is due on the 5th',
        );
        expect(
          batch.refused,
          '“Empty.txt” is empty. “Folder” is a folder. '
          'Zip it to attach it.',
        );
      });
    });

    testWidgets('refuses what a note couldn\'t hold, and past the room', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final big = await store.addFiles([
          await write('Big.pdf', List.filled(4096, 7)),
        ], maxBytes: 1024);
        expect(big.attached, isEmpty);
        expect(big.refused, '“Big.pdf” is too big. Files can be up to 0 MB.');

        final many = await store.addFiles(
          [
            await write('a.txt', [97]),
            await write('b.txt', [98]),
            await write('c.txt', [99]),
          ],
          maxBytes: 1024 * 1024,
          room: 1,
        );
        expect(many.attached.single.name, 'a.txt');
        expect(
          many.refused,
          'A question takes up to ${KapyAttachment.perQuestion} files, so 2 '
          'were left out.',
        );
      });
    });

    testWidgets('a pasted picture is kept as a picture', (tester) async {
      await tester.runAsync(() async {
        final batch = await store.addPicture(
          _png(40, 30),
          maxBytes: 1024 * 1024,
        );
        expect(batch.attached.single.kind, KapyAttachmentKind.picture);
        expect(batch.attached.single.name, 'Pasted picture.png');
        final junk = await store.addPicture(
          Uint8List.fromList([1, 2, 3]),
          maxBytes: 1024 * 1024,
        );
        expect(junk.attached, isEmpty);
        expect(junk.refused, 'That picture couldn’t be read.');
      });
    });

    testWidgets('a sweep keeps only what is still held', (tester) async {
      await tester.runAsync(() async {
        final batch = await store.addFiles([
          await write('keep.txt', [1]),
          await write('drop.txt', [2]),
        ], maxBytes: 1024);
        final [keep, drop] = batch.attached;
        await store.sweep({keep.hash});
        expect(await store.fileFor(keep), isNotNull);
        expect(await store.fileFor(drop), isNull);
      });
    });
  });
}
