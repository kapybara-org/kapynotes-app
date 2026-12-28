import '../../core/platform.dart';
import '../../core/talk_in_build.dart';
import 'channel_talk_audio.dart';
import 'linux_talk_audio.dart';
import 'talk_audio.dart';

/// Whether this device can talk with Kapy: the build carries talking
/// ([talkInBuild]) and it has a talk's sound. Windows does not yet.
bool get platformTalks =>
    talkInBuild &&
    (AppPlatform.isAndroid ||
        AppPlatform.isIOS ||
        AppPlatform.isMacOS ||
        AppPlatform.isLinux);

/// A talk's sound on this device, or null where [platformTalks] is false.
TalkAudio? platformTalkAudio() {
  if (AppPlatform.isLinux) return LinuxTalkAudio();
  if (platformTalks) return ChannelTalkAudio();
  return null;
}
