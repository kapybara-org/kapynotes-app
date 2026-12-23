// The microphone as the app sees it, for the phone tests that record.
import 'package:record/record.dart';

/// Whether the app may use the microphone, read without asking, so that a
/// phone never granted it fails rather than waiting on a dialog nobody
/// answers. tool/ci/phone_screenshots.sh grants a simulator's before the file
/// starts and reads the grant back until it holds (KAP-708); an emulator's is
/// granted by the test's host.
Future<bool> microphoneGranted() async {
  final probe = AudioRecorder();
  final granted = await probe.hasPermission(request: false);
  await probe.dispose();
  return granted;
}
