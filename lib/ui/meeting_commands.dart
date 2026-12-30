import '../meetings/meeting_audio.dart';
import '../meetings/meeting_control.dart';
import '../meetings/meeting_recorder.dart';

/// Records a meeting now, from a menu, with or without a call: one that
/// can't start says so on the control, as it does from the question, and
/// nothing more is thrown.
Future<void> recordMeetingByHand(MeetingControl control) async {
  try {
    await control.record();
  } on MeetingAudioException {
    return;
  }
}

/// Off the record from a menu, or back on it when it already is.
Future<void> offTheRecordByHand(MeetingControl control) =>
    control.recorder.value is OffTheRecord
    ? control.resume()
    : control.offTheRecord();
