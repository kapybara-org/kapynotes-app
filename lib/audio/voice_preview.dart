import 'dart:async';
import 'dart:io';

import '../core/platform.dart';
import 'in_app_sound.dart';
import 'linux_voice_player.dart';
import 'voice_player.dart';

const previewLanguages = {'en', 'hi', 'es', 'fr', 'de', 'pt'};

String voicePreviewAsset(String name, String? spoken, String device) {
  final language = [
    spoken,
    device,
  ].firstWhere(previewLanguages.contains, orElse: () => 'en');
  return 'assets/audio/voices/${name.toLowerCase()}-$language.m4a';
}

class VoicePreview {
  VoicePreview({VoicePlayerBackend? player})
    : _player =
          player ??
          (AppPlatform.isLinux
              ? LinuxVoicePlayerBackend()
              : JustAudioBackend());

  final VoicePlayerBackend _player;
  final _done = Completer<void>();
  StreamSubscription<void>? _end;
  StreamSubscription<bool>? _aloud;

  Future<void> play(String asset) async {
    if (_player case final JustAudioBackend backend) {
      await backend.loadAsset(asset);
    } else {
      final bundle = File(Platform.resolvedExecutable).parent;
      await _player.load(File('${bundle.path}/data/flutter_assets/$asset'));
    }
    if (_done.isCompleted || inAppSound.callOn) return;
    _end = _player.completions.listen((_) => _finish());
    _aloud = _player.aloud.listen((aloud) {
      if (!aloud) _finish();
    });
    inAppSound.plays(this, true);
    unawaited(
      _player.play().catchError((Object error) {
        if (!_done.isCompleted) _done.completeError(error);
      }),
    );
    await _done.future;
  }

  void _finish() {
    if (!_done.isCompleted) _done.complete();
  }

  Future<void> dispose() async {
    _finish();
    unawaited(_end?.cancel());
    unawaited(_aloud?.cancel());
    try {
      await _player.dispose();
    } catch (_) {
    } finally {
      inAppSound.plays(this, false);
    }
  }
}
