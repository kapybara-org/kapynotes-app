import '../../core/platform.dart';
import 'channel_talk_audio.dart';
import 'linux_talk_audio.dart';
import 'talk_audio.dart';

/// Whether this device can talk with Kapy: it has a talk's sound.
bool get platformTalks =>
    AppPlatform.isAndroid ||
    AppPlatform.isIOS ||
    AppPlatform.isMacOS ||
    AppPlatform.isWindows ||
    AppPlatform.isLinux;

/// A talk's sound on this device, or null where [platformTalks] is false.
TalkAudio? platformTalkAudio() {
  if (AppPlatform.isLinux) return LinuxTalkAudio();
  if (platformTalks) return ChannelTalkAudio();
  return null;
}
