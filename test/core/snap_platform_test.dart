import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/audio/linux_voice_recorder.dart';
import 'package:kapy_notes/core/platform.dart';

void main() {
  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    AppPlatform.debugIsSnapOverride = null;
    AppPlatform.debugSnapConnectedOverride = null;
  });

  const snap = {'SNAP_NAME': 'kapy-notes', 'SNAP': '/snap/kapy-notes/x3'};

  test('the snap is the binary running from the kapy-notes snap', () {
    expect(
      AppPlatform.runsInSnap(
        snap,
        '/snap/kapy-notes/x3/lib/kapynotes/kapynotes',
      ),
      isTrue,
    );
  });

  test('another snap passing its variables on is not the snap', () {
    expect(
      AppPlatform.runsInSnap(const {
        'SNAP_NAME': 'ghostty',
        'SNAP': '/snap/ghostty/123',
      }, '/usr/lib/kapynotes/kapynotes'),
      isFalse,
      reason: 'a .deb started from a terminal that is a snap',
    );
    expect(
      AppPlatform.runsInSnap(snap, '/usr/lib/kapynotes/kapynotes'),
      isFalse,
      reason: 'the .deb, started from inside the snap',
    );
    expect(
      AppPlatform.runsInSnap(
        snap,
        '/snap/kapy-notes/x30/lib/kapynotes/kapynotes',
      ),
      isFalse,
      reason: 'a path that only begins like the mount',
    );
    expect(
      AppPlatform.runsInSnap(const {
        'SNAP_NAME': 'kapy-notes',
        'SNAP': '',
      }, '/lib/kapynotes/kapynotes'),
      isFalse,
    );
    expect(
      AppPlatform.runsInSnap(const {}, '/usr/lib/kapynotes/kapynotes'),
      isFalse,
    );
    expect(
      AppPlatform.runsInSnap(const {
        'SNAP_NAME': 'another-notes-app',
        'SNAP': '/snap/kapy-notes/x3',
      }, '/snap/kapy-notes/x3/lib/kapynotes/kapynotes'),
      isFalse,
      reason: 'a snap of another name',
    );
  });

  test('the Snap Store updates its copy, and the app does not', () {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    AppPlatform.debugIsSnapOverride = true;

    expect(AppPlatform.isSnap, isTrue);
    expect(AppPlatform.isUpdatedByStore, isTrue);
    expect(AppPlatform.hasAutoUpdate, isFalse);
  });

  test('only Linux has a snap', () {
    AppPlatform.debugIsSnapOverride = true;
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.android,
      TargetPlatform.iOS,
    ]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      expect(AppPlatform.isSnap, isFalse, reason: '$platform');
    }
  });

  test('the snap records only once audio-record is connected', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    final asked = <String>[];
    var connected = false;
    AppPlatform.debugSnapConnectedOverride = (plug) {
      asked.add(plug);
      return connected;
    };
    final recorder = LinuxVoiceRecorder();

    AppPlatform.debugIsSnapOverride = true;
    expect(await recorder.hasPermission(), isFalse);
    connected = true;
    expect(await recorder.hasPermission(), isTrue);
    expect(asked, ['audio-record', 'audio-record']);

    AppPlatform.debugIsSnapOverride = false;
    connected = false;
    expect(
      await recorder.hasPermission(),
      isTrue,
      reason: 'the .deb asks nothing',
    );
    expect(asked, hasLength(2));
  });
}
