import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// What the app shows when it asks for the microphone. A meeting on the Mac
/// is recorded with the sound the Mac plays, so both say so, and talking
/// with Kapy is named on the Mac and the iPhone.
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
      allOf(
        contains('the meetings you choose'),
        contains('voice notes'),
        contains('talk with Kapy'),
      ),
    );
    expect(
      _purpose(plist, 'NSAudioCaptureUsageDescription'),
      contains('only while you record a meeting'),
    );
  });

  test('the iPhone microphone question names talking with Kapy', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(
      _purpose(plist, 'NSMicrophoneUsageDescription'),
      'Kapy Notes uses the microphone to record voice notes and the sound '
      'in your videos, and to hear you when you talk with Kapy.',
    );
  });
}
