import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// What macOS shows when the app asks for the microphone and for the sound
/// the Mac plays: a meeting is recorded with both, so both say so.
String _purpose(String plist, String key) {
  final found = RegExp(
    '<key>$key</key>\\s*<string>([^<]*)</string>',
  ).firstMatch(plist);
  expect(found, isNotNull, reason: '$key is missing');
  return found!.group(1)!;
}

void main() {
  test('the Mac\'s microphone and sound questions name meetings', () {
    final plist = File('macos/Runner/Info.plist').readAsStringSync();
    expect(
      _purpose(plist, 'NSMicrophoneUsageDescription'),
      allOf(contains('meetings you choose to record'), contains('voice notes')),
    );
    expect(
      _purpose(plist, 'NSAudioCaptureUsageDescription'),
      contains('only while you record a meeting'),
    );
  });
}
