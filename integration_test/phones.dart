// Every phone integration test in one app, so Phones' iOS and Android jobs
// build it once and tool/ci/phone_screenshots.sh drives each file against that
// build. On iOS:
//
//   flutter build ios --simulator --debug --target integration_test/phones.dart \
//     --dart-define=KAPYNOTES_PHONE_TEST_FILE=/tmp/phone-test
//   echo phone_about > /tmp/phone-test
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phones.dart -d <simulator> \
//     --use-application-binary build/ios/iphonesimulator/Runner.app
//
// A simulator's app reads the Mac's own files, so the file named at build time
// says which test to run, and the script rewrites it before each drive. The
// simulator doesn't pass SIMCTL_CHILD_ variables through flutter drive to the
// app. Each file still runs in a fresh install of the app, as it does under
// its own build.
//
// An emulator's app can't read the host's files, so on Android the script
// sets the system property debug.kapynotes.phone_test to the test's name
// before each drive (adb shell setprop), and the app reads it back:
//
//   flutter build apk --debug --target-platform android-x64 \
//     --target integration_test/phones.dart
//   adb shell setprop debug.kapynotes.phone_test phone_about
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phones.dart -d emulator-5554 \
//     --use-application-binary build/app/outputs/flutter-apk/app-debug.apk
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'ai_media_native_test.dart' as ai_media_native;
import 'kapy_ai_notice_test.dart' as kapy_ai_notice;
import 'kapy_ask_box_test.dart' as kapy_ask_box;
import 'kapy_ai_sheet_test.dart' as kapy_ai_sheet;
import 'link_pill_emoji_test.dart' as link_pill_emoji;
import 'phone_about_test.dart' as phone_about;
import 'phone_ask_bar_test.dart' as phone_ask_bar;
import 'phone_back_test.dart' as phone_back;
import 'phone_bar_android_test.dart' as phone_bar_android;
import 'phone_calendar_test.dart' as phone_calendar;
import 'phone_camera_test.dart' as phone_camera;
import 'phone_card_move_test.dart' as phone_card_move;
import 'phone_cursor_test.dart' as phone_cursor;
import 'phone_format_bar_test.dart' as phone_format_bar;
import 'phone_glass_motion_test.dart' as phone_glass_motion;
import 'phone_home_test.dart' as phone_home;
import 'phone_keyboard_test.dart' as phone_keyboard;
import 'phone_link_test.dart' as phone_link;
import 'phone_note_open_test.dart' as phone_note_open;
import 'phone_note_page_test.dart' as phone_note_page;
import 'phone_note_swipe_test.dart' as phone_note_swipe;
import 'phone_notebooks_sidebar_test.dart' as phone_notebooks_sidebar;
import 'phone_page_turn_test.dart' as phone_page_turn;
import 'phone_recap_rail_test.dart' as phone_recap_rail;
import 'phone_recap_story_test.dart' as phone_recap_story;
import 'phone_recording_away_test.dart' as phone_recording_away;
import 'phone_reminders_refused_test.dart' as phone_reminders_refused;
import 'phone_reminders_test.dart' as phone_reminders;
import 'phone_remove_noise_test.dart' as phone_remove_noise;
import 'phone_share_test.dart' as phone_share;
import 'store_shots_137_test.dart' as store_shots_137;
import 'phone_sharing_test.dart' as phone_sharing;
import 'phone_tab_swipe_test.dart' as phone_tab_swipe;
import 'phone_talk_test.dart' as phone_talk;
import 'phone_tasks_test.dart' as phone_tasks;
import 'phone_time_line_test.dart' as phone_time_line;
import 'phone_trash_test.dart' as phone_trash;
import 'phone_update_notice_test.dart' as phone_update_notice;
import 'phone_upright_test.dart' as phone_upright;
import 'phone_v2_test.dart' as phone_v2;
import 'phone_video_test.dart' as phone_video;
import 'phone_video_shrink_test.dart' as phone_video_shrink;
import 'phone_voice_chip_test.dart' as phone_voice_chip;
import 'phone_voice_window_test.dart' as phone_voice_window;
import 'phone_when_test.dart' as phone_when;

const _tests = <String, void Function()>{
  'ai_media_native': ai_media_native.main,
  'kapy_ai_notice': kapy_ai_notice.main,
  'kapy_ask_box': kapy_ask_box.main,
  'kapy_ai_sheet': kapy_ai_sheet.main,
  'link_pill_emoji': link_pill_emoji.main,
  'phone_about': phone_about.main,
  'phone_ask_bar': phone_ask_bar.main,
  'phone_back': phone_back.main,
  'phone_bar_android': phone_bar_android.main,
  'phone_calendar': phone_calendar.main,
  'phone_camera': phone_camera.main,
  'phone_card_move': phone_card_move.main,
  'phone_cursor': phone_cursor.main,
  'phone_format_bar': phone_format_bar.main,
  'phone_glass_motion': phone_glass_motion.main,
  'phone_home': phone_home.main,
  'phone_keyboard': phone_keyboard.main,
  'phone_link': phone_link.main,
  'phone_note_open': phone_note_open.main,
  'phone_note_page': phone_note_page.main,
  'phone_note_swipe': phone_note_swipe.main,
  'phone_notebooks_sidebar': phone_notebooks_sidebar.main,
  'phone_page_turn': phone_page_turn.main,
  'phone_recap_rail': phone_recap_rail.main,
  'phone_recap_story': phone_recap_story.main,
  'phone_recording_away': phone_recording_away.main,
  'phone_reminders': phone_reminders.main,
  'phone_reminders_refused': phone_reminders_refused.main,
  'phone_remove_noise': phone_remove_noise.main,
  'phone_share': phone_share.main,
  'store_shots_137': store_shots_137.main,
  'phone_sharing': phone_sharing.main,
  'phone_tab_swipe': phone_tab_swipe.main,
  'phone_talk': phone_talk.main,
  'phone_tasks': phone_tasks.main,
  'phone_time_line': phone_time_line.main,
  'phone_trash': phone_trash.main,
  'phone_update_notice': phone_update_notice.main,
  'phone_upright': phone_upright.main,
  'phone_v2': phone_v2.main,
  'phone_video': phone_video.main,
  'phone_video_shrink': phone_video_shrink.main,
  'phone_voice_chip': phone_voice_chip.main,
  'phone_voice_window': phone_voice_window.main,
  'phone_when': phone_when.main,
};

const _pick = String.fromEnvironment('KAPYNOTES_PHONE_TEST_FILE');

const _property = 'debug.kapynotes.phone_test';

String? _chosen() {
  if (Platform.isAndroid) {
    return '${Process.runSync('getprop', [_property]).stdout}'.trim();
  }
  final file = File(_pick);
  return _pick.isNotEmpty && file.existsSync()
      ? file.readAsStringSync().trim()
      : null;
}

void main() {
  final name = _chosen();
  final test = _tests[name];
  if (test != null) return test();
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('integration_test/phones.dart', (_) async {
    fail(
      '${Platform.isAndroid ? _property : _pick} names '
      '${name ?? 'no test'}, which is not one of '
      '${_tests.keys.join(', ')}.',
    );
  });
}
