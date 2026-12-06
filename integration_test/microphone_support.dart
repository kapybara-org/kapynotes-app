// The microphone as the app sees it, for the phone tests that record.
import 'package:record/record.dart';

/// Whether the app may use the microphone, read without asking, so that a
/// phone never granted it fails rather than waiting on a dialog nobody
/// answers. tool/ci/phone_screenshots.sh grants a simulator's just before the
/// file starts, and on a busy simulator the grant can reach the app a few
/// seconds after it does (KAP-708), so a refusal is read again each second
/// for up to [wait].
Future<bool> microphoneGranted({
  Duration wait = const Duration(seconds: 20),
}) async {
  final watch = Stopwatch()..start();
  while (true) {
    final probe = AudioRecorder();
    final granted = await probe.hasPermission(request: false);
    await probe.dispose();
    if (granted || watch.elapsed >= wait) return granted;
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}
