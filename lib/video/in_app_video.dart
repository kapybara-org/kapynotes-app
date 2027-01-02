import 'dart:io';

import 'package:video_player/video_player.dart';

import '../audio/in_app_sound.dart';
import '../core/platform.dart';

/// [file]'s player. Made during a call with Kapy on Android, it plays beside
/// the call rather than taking the phone's sound, which would pause the call.
/// An iPhone's leaves the call's sound as it is by itself.
VideoPlayerController inAppVideoPlayer(File file) => VideoPlayerController.file(
  file,
  videoPlayerOptions: AppPlatform.isAndroid
      ? VideoPlayerOptions(mixWithOthers: inAppSound.callOn)
      : null,
);

/// Whether [player] plays with its sound on.
bool videoAloud(VideoPlayerController? player) =>
    player != null && player.value.isPlaying && player.value.volume > 0;
