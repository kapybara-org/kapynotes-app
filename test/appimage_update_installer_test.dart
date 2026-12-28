@TestOn('linux')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:kapy_notes/core/app_image.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/appimage_update_installer.dart';
import 'package:kapy_notes/data/update_installer.dart';
import 'package:kapy_notes/data/update_manifest.dart';

import 'update_test_fixtures.dart';

final _newAppImage = testAppImage(testX64);
final _oldAppImage = [...testAppImage(testX64), ...utf8.encode('old\n')];
const _files = LinuxFiles();

AvailableUpdate _update({
  String version = '1.38.0',
  String architecture = 'x86_64',
  int? length,
  String signature = testAppImageX64Signature,
}) => AvailableUpdate(
  version: version,
  build: 40,
  notesUrl: '',
  appImages: {
    architecture: UpdatePackage(
      url: Uri.parse(
        'https://dl.example.test/KapyNotes-$version-$architecture.AppImage',
      ),
      length: length ?? _newAppImage.length,
      signature: signature,
    ),
  },
);

/// Serves [body] whole, or from an offset when asked for a range, in small
/// pieces; [cutAfter] drops the connection after that many bytes.
class _Server {
  _Server(this.body, {this.cutAfter});

  static const chunk = 7;

  final List<int> body;
  int? cutAfter;
  final List<http.BaseRequest> requests = [];

  http.Client get client => MockClient.streaming((request, _) async {
    requests.add(request);
    final range = request.headers['range'];
    final start = range == null
        ? 0
        : int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
    final rest = body.sublist(start);
    final cut = cutAfter;
    cutAfter = null;
    Stream<List<int>> pieces() async* {
      for (var i = 0; i < rest.length; i += chunk) {
        if (cut != null && i >= cut) {
          throw const SocketException('Connection reset by peer');
        }
        yield rest.sublist(
          i,
          i + chunk > rest.length ? rest.length : i + chunk,
        );
      }
    }

    return http.StreamedResponse(
      pieces(),
      start > 0 ? 206 : 200,
      headers: {
        if (start > 0)
          'content-range': 'bytes $start-${body.length - 1}/${body.length}',
      },
    );
  });
}

class _Launch {
  _Launch(this.executable, this.arguments, this.environment, this.folder);

  final String executable;
  final List<String> arguments;
  final Map<String, String> environment;
  final String folder;
}

void main() {
  late Directory root;
  late Directory folder;
  late File appImage;
  late List<_Launch> launches;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('kn-appimage');
    folder = await Directory('${root.path}/My Apps').create();
    appImage = File('${folder.path}/Kapy Notes.AppImage');
    await appImage.writeAsBytes(_oldAppImage);
    _files.setPermissions(appImage.path, 0x1ED); // 0755
    launches = [];
  });
  tearDown(() async {
    _files.setPermissions(folder.path, 0x1ED);
    if (await root.exists()) await root.delete(recursive: true);
  });

  RunningAppImage running() => RunningAppImage.detect(
    environment: {'APPIMAGE': appImage.path, 'APPDIR': '/tmp/.mount_KapyNo1'},
    executable: '/tmp/.mount_KapyNo1/usr/lib/kapynotes/kapynotes',
    architecture: 'x86_64',
  )!;

  AppImageUpdateInstaller installer(
    http.Client client, {
    RunningAppImage? image,
    Map<String, String>? environment,
    Future<void> Function()? launch,
    IOSink Function(File part, FileMode mode)? openPart,
  }) => AppImageUpdateInstaller(
    appImage: image ?? running(),
    client: client,
    publicKeyPem: testAppImageKey,
    processId: 4242,
    openPart: openPart,
    environment:
        environment ??
        {
          'APPIMAGE': appImage.path,
          'APPDIR': '/tmp/.mount_KapyNo1',
          'ARGV0': 'Kapy Notes.AppImage',
          'OWD': '/home/someone',
          'HOME': '/home/someone',
          'PATH': '/tmp/.mount_KapyNo1/usr/lib/kapynotes/libexec:/usr/bin:/bin',
        },
    launch: (executable, arguments, environment, folder) async {
      launches.add(_Launch(executable, arguments, environment, folder));
      await launch?.call();
    },
  );

  File download([String version = '1.38.0']) =>
      File('${folder.path}/.kapynotes-update-$version-x86_64.AppImage');

  List<String> namesInFolder() =>
      [for (final entry in folder.listSync()) entry.uri.pathSegments.last]
        ..sort();

  test('downloads beside the AppImage, puts it in its place with its '
      'permissions, and starts it once this copy has quit', () async {
    _files.setPermissions(appImage.path, 0x1C0); // 0700
    final updates = installer(_Server(_newAppImage).client);
    final progress = <double?>[];

    final staged = await updates.download(_update(), onProgress: progress.add);

    expect(staged.version, '1.38.0');
    expect(download().readAsBytesSync(), _newAppImage);
    expect(appImage.readAsBytesSync(), _oldAppImage, reason: 'not yet');
    expect(progress.first, 0);
    expect(progress.last, 1);

    await updates.install();

    expect(appImage.readAsBytesSync(), _newAppImage);
    expect(_files.identify(appImage.path)!.permissions, 0x1C0);
    expect(namesInFolder(), ['Kapy Notes.AppImage']);
    expect(updates.quitsTheApp, isFalse);

    final launch = launches.single;
    expect(launch.executable, '/bin/sh');
    expect(launch.arguments, [
      '-c',
      AppImageUpdateInstaller.restartScript,
      'kapynotes-restart',
      '4242',
      appImage.path,
      '600',
    ]);
    expect(launch.folder, folder.path);
    expect(launch.environment, {
      'HOME': '/home/someone',
      'PATH': '/usr/bin:/bin',
    });
  });

  test('a validly signed file of the wrong kind is refused', () async {
    for (final (body, update) in [
      (testAppImage(testArm64), _update(signature: testAppImageArm64Signature)),
      (
        utf8.encode(testPayload),
        _update(
          length: utf8.encode(testPayload).length,
          signature: testPayloadAppImageKeySignature,
        ),
      ),
    ]) {
      final updates = installer(_Server(body).client);
      await expectLater(
        updates.download(update),
        throwsA(
          isA<UpdateInstallerException>().having(
            (e) => e.message,
            'message',
            'The download did not match its signature',
          ),
        ),
      );
      expect(namesInFolder(), ['Kapy Notes.AppImage']);
      expect(appImage.readAsBytesSync(), _oldAppImage);
    }
  });

  test('a file whose signature does not match is not kept', () async {
    final tampered = List<int>.of(_newAppImage)..[30] ^= 0x20;
    final updates = installer(_Server(tampered).client);

    await expectLater(
      updates.download(_update()),
      throwsA(isA<UpdateInstallerException>()),
    );
    expect(namesInFolder(), ['Kapy Notes.AppImage']);
    expect(appImage.readAsBytesSync(), _oldAppImage);
    await expectLater(
      updates.install(),
      throwsA(isA<UpdateInstallerException>()),
    );
    expect(appImage.readAsBytesSync(), _oldAppImage);
  });

  test('a download that is cut off leaves the app alone and carries on '
      'from where it stopped', () async {
    final server = _Server(_newAppImage, cutAfter: 21);
    final updates = installer(server.client);

    await expectLater(
      updates.download(_update()),
      throwsA(isA<UpdateInstallerException>()),
    );
    expect(appImage.readAsBytesSync(), _oldAppImage);
    final part = File('${download().path}.part');
    expect(part.lengthSync(), 21);

    await updates.download(_update());
    expect(server.requests.last.headers['range'], 'bytes=21-');
    expect(download().readAsBytesSync(), _newAppImage);
    expect(part.existsSync(), isFalse);
  });

  test('a full disk leaves the app alone and keeps no part', () async {
    // What the first chunk left on disk, then every write failing the way
    // a full disk fails it: /dev/full answers each one with ENOSPC.
    final updates = installer(
      _Server(_newAppImage).client,
      openPart: (part, mode) {
        part.writeAsBytesSync(_newAppImage.sublist(0, 7));
        return File('/dev/full').openWrite();
      },
    );

    await expectLater(
      updates.download(_update()),
      throwsA(
        isA<UpdateInstallerException>().having(
          (e) => e.message,
          'message',
          'Not enough space for the update',
        ),
      ),
    );
    expect(namesInFolder(), ['Kapy Notes.AppImage']);
    expect(appImage.readAsBytesSync(), _oldAppImage);
  });

  test('a link left where the download goes is not written through', () async {
    final target = File('${root.path}/elsewhere')..writeAsStringSync('keep');
    await Link('${download().path}.part').create(target.path);
    final updates = installer(_Server(_newAppImage).client);

    await updates.download(_update());

    expect(target.readAsStringSync(), 'keep');
    expect(download().readAsBytesSync(), _newAppImage);
  });

  test('an AppImage that was moved after the download is left as it is, '
      'and nothing more is fetched for it', () async {
    final server = _Server(_newAppImage);
    final updates = installer(server.client);
    await updates.download(_update());
    final elsewhere = await appImage.rename('${root.path}/Kapy Notes.AppImage');

    await expectLater(
      updates.install(),
      throwsA(
        isA<UpdateInstallerException>().having(
          (e) => e.message,
          'message',
          'Reopen Kapy Notes to update',
        ),
      ),
    );
    expect(elsewhere.readAsBytesSync(), _oldAppImage);
    expect(namesInFolder(), isEmpty, reason: 'the download is deleted');
    expect(launches, isEmpty);

    final requests = server.requests.length;
    await expectLater(
      updates.download(_update()),
      throwsA(isA<UpdateInstallerException>()),
    );
    expect(server.requests.length, requests);
  });

  test('another file put in its place is not replaced', () async {
    final updates = installer(_Server(_newAppImage).client);
    await updates.download(_update());
    final other = [..._oldAppImage, ...utf8.encode('another copy\n')];
    await appImage.delete();
    await appImage.writeAsBytes(other);

    await expectLater(
      updates.install(),
      throwsA(isA<UpdateInstallerException>()),
    );
    expect(appImage.readAsBytesSync(), other);
    expect(launches, isEmpty);
  });

  test('a folder that became read-only leaves everything as it was', () async {
    final updates = installer(_Server(_newAppImage).client);
    await updates.download(_update());
    _files.setPermissions(folder.path, 0x16D); // 0555

    await expectLater(
      updates.install(),
      throwsA(
        isA<UpdateInstallerException>().having(
          (e) => e.message,
          'message',
          'Could not install the update',
        ),
      ),
    );
    expect(appImage.readAsBytesSync(), _oldAppImage);
    expect(download().readAsBytesSync(), _newAppImage);
    expect(launches, isEmpty);
  });

  test('a download changed after its check is checked again, and refused '
      'if it no longer matches', () async {
    final updates = installer(_Server(_newAppImage).client);
    await updates.download(_update());
    final tampered = List<int>.of(_newAppImage)..[30] ^= 0x20;
    await download().writeAsBytes(tampered, flush: true);
    await download().setLastModified(DateTime(2020));

    await expectLater(
      updates.install(),
      throwsA(isA<UpdateInstallerException>()),
    );
    expect(appImage.readAsBytesSync(), _oldAppImage);
    expect(download().existsSync(), isFalse);
  });

  test('a release with nothing for this processor downloads nothing', () async {
    final server = _Server(_newAppImage);
    final updates = installer(server.client);

    await expectLater(
      updates.download(
        _update(architecture: 'aarch64', signature: testAppImageArm64Signature),
      ),
      throwsA(isA<UpdateInstallerException>()),
    );
    expect(server.requests, isEmpty);
  });

  test('a release has a package for this computer only when it carries an '
      'AppImage for its processor', () {
    final updates = installer(_Server(_newAppImage).client);

    expect(updates.hasPackageFor(_update()), isTrue);
    expect(updates.hasPackageFor(_update(architecture: 'aarch64')), isFalse);
    expect(
      updates.hasPackageFor(
        const AvailableUpdate(version: '1.38.0', build: 40, notesUrl: ''),
      ),
      isFalse,
    );
  });

  test('a download an earlier run finished is found, and tidying deletes '
      'only its own files', () async {
    await installer(_Server(_newAppImage).client).download(_update());
    File('${folder.path}/notes.txt').writeAsStringSync('mine');
    File('${folder.path}/Other.AppImage').writeAsBytesSync(_oldAppImage);
    File(
      '${folder.path}/.kapynotes-update-1.37.9-x86_64.AppImage.part',
    ).writeAsBytesSync([1, 2, 3]);

    final later = installer(MockClient((_) async => fail('no download')));
    final restored = await later.restore(_update());
    expect(restored?.version, '1.38.0');

    await later.cleanUp(keep: _update());
    expect(namesInFolder(), [
      '.kapynotes-update-1.38.0-x86_64.AppImage',
      'Kapy Notes.AppImage',
      'Other.AppImage',
      'notes.txt',
    ]);
    await later.cleanUp();
    expect(namesInFolder(), [
      'Kapy Notes.AppImage',
      'Other.AppImage',
      'notes.txt',
    ]);
  });

  test('a new version that cannot be started is still in place for the '
      'next launch', () async {
    final updates = installer(
      _Server(_newAppImage).client,
      launch: () async => throw const ProcessException('/bin/sh', []),
    );
    await updates.download(_update());

    await expectLater(
      updates.install(),
      throwsA(isA<UpdateInstallerException>()),
    );
    expect(appImage.readAsBytesSync(), _newAppImage);
  });

  group('the restart', () {
    Future<bool> runs({required bool parentQuits}) async {
      final marker = File('${root.path}/started');
      final app = File('${folder.path}/start me')
        ..writeAsStringSync('#!/bin/sh\necho "\$@" > "${marker.path}"\n');
      _files.setPermissions(app.path, 0x1ED);
      final parent = await Process.start('sleep', [parentQuits ? '0.3' : '30']);
      final waiter = await Process.start('/bin/sh', [
        '-c',
        AppImageUpdateInstaller.restartScript,
        'kapynotes-restart',
        '${parent.pid}',
        app.path,
        '10',
      ]);
      final waited = await waiter.exitCode;
      parent.kill();
      await parent.exitCode;
      expect(waited, 0);
      return marker.existsSync();
    }

    test('starts the new version once the old one has gone', () async {
      expect(await runs(parentQuits: true), isTrue);
    });

    test('starts nothing while the old one is still running', () async {
      expect(await runs(parentQuits: false), isFalse);
    });
  });

  group('which AppImage may be replaced', () {
    RunningAppImage? detect({
      Map<String, String>? environment,
      String executable = '/tmp/.mount_KapyNo1/usr/lib/kapynotes/kapynotes',
      String architecture = 'x86_64',
    }) => RunningAppImage.detect(
      environment:
          environment ??
          {'APPIMAGE': appImage.path, 'APPDIR': '/tmp/.mount_KapyNo1/'},
      executable: executable,
      architecture: architecture,
    );

    test('one the person owns and can write, in a folder they can write '
        'to, whose path has spaces', () {
      final image = detect();
      expect(image?.path, appImage.path);
      expect(image?.folder, folder.path);
      expect(image?.architecture, 'x86_64');
      expect(image?.identity.permissions, 0x1ED);
    });

    test('not an APPIMAGE inherited from another program', () {
      expect(detect(executable: '/usr/lib/kapynotes/kapynotes'), isNull);
      expect(detect(environment: {'APPIMAGE': appImage.path}), isNull);
      expect(detect(environment: {}), isNull);
    });

    test('not one in a folder everyone can write in', () {
      _files.setPermissions(folder.path, 0x1FF); // 0777
      expect(detect(), isNull);
    });

    test('not one that is read-only, or in a folder that is', () {
      _files.setPermissions(appImage.path, 0x16D);
      expect(detect(), isNull);
      _files.setPermissions(appImage.path, 0x1ED);
      _files.setPermissions(folder.path, 0x16D);
      expect(detect(), isNull);
    });

    test('not a file that is not an AppImage for this processor', () {
      expect(detect(architecture: 'aarch64'), isNull);
      appImage.writeAsStringSync('#!/bin/sh\n');
      expect(detect(), isNull);
    });
  });

  group('on Linux, only an AppImage it can replace updates itself', () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux);
    tearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      AppPlatform.debugIsReplaceableAppImageOverride = null;
      AppPlatform.debugIsFlatpakOverride = null;
    });

    test('the AppImage it can replace', () {
      AppPlatform.debugIsReplaceableAppImageOverride = true;
      expect(AppPlatform.hasAutoUpdate, isTrue);
      expect(AppPlatform.isUpdatedByStore, isFalse);
    });

    test('not the .deb, the tarball or an AppImage it cannot replace', () {
      AppPlatform.debugIsReplaceableAppImageOverride = false;
      expect(AppPlatform.hasAutoUpdate, isFalse);
      expect(
        RunningAppImage.current,
        isNull,
        reason: 'never under flutter test, whatever the host is running',
      );
    });

    test('not the Flatpak', () {
      AppPlatform.debugIsReplaceableAppImageOverride = true;
      AppPlatform.debugIsFlatpakOverride = true;
      expect(AppPlatform.hasAutoUpdate, isFalse);
    });
  });
}
