import 'dart:async';
import 'dart:typed_data';

class TalkMicrophoneRefused implements Exception {
  const TalkMicrophoneRefused();
}

/// The sound of a talk: the microphone in, Kapy's voice out, on one device
/// at once, with the voice taken back out of what the microphone hears.
///
/// An interface so a talk can be driven in a test with no microphone and no
/// speaker, and so each platform brings its own.
abstract class TalkAudio {
  /// Whether the microphone may be used, asking the first time.
  Future<bool> allowed();

  /// Starts hearing: 16 kHz mono 16-bit little-endian PCM as it comes, in
  /// frames of about 20 ms. Throws when no microphone can be opened.
  Future<Stream<Uint8List>> hear();

  /// Plays [pcm], 24 kHz mono 16-bit little-endian, after whatever of
  /// [turn] is already queued.
  void play(int turn, Uint8List pcm);

  /// Loops [pcm] quietly on the call's route until the next call with null.
  /// A silenced phone plays nothing. The samples stay on the device.
  void ring(Uint8List? pcm);

  /// Stops [turn] at once, dropping what is queued, and says how much of it
  /// was heard.
  Future<Duration> stop(int turn);

  /// Whether any of Kapy's voice is still to be heard.
  bool get playing;

  /// Ends hearing and playing. With [tone], 24 kHz PCM, Kapy stops and
  /// [tone] plays out first: a call that ended by itself says so.
  Future<void> close({Uint8List? tone});

  /// Shows the talk outside the app while it goes on, where the platform
  /// has a place for it (Android's ongoing notification, on the lock screen
  /// too): its state and how long since it [began], never what was said.
  /// Shown again on every change; a platform without one ignores it.
  void showOutside(TalkOutside state, {required DateTime began});

  /// Takes away what [showOutside] showed.
  void hideOutside();

  /// After a call paused the talk: takes the sound back as a call holds it,
  /// with the microphone and Kapy's voice going again. False while the phone
  /// still holds it.
  Future<bool> carryOn();

  /// Mute, Unmute and End pressed where the talk is shown outside the app.
  Stream<TalkPress> get presses;
}

/// A talk's state as it is shown outside the app.
/// [starting] from the moment Call starts the sound until the server is
/// ready, as the call's own screen says it, [paused] after a quiet spell,
/// [callPaused] for a phone call.
enum TalkOutside {
  starting,
  listening,
  thinking,
  speaking,
  paused,
  callPaused,
  muted,
  reconnecting,
}

/// A press on the talk shown outside the app, or [call]: the phone took the
/// sound for a call, and [carryOn]: Carry on was pressed, or the phone gave
/// the sound back after the call.
enum TalkPress { mute, unmute, end, call, carryOn }

/// The turn a closing tone plays as: none of the server's.
const int talkToneTurn = 0x7fffffff;
