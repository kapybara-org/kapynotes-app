import 'dart:async';
import 'dart:typed_data';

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

  /// Stops [turn] at once, dropping what is queued, and says how much of it
  /// was heard.
  Future<Duration> stop(int turn);

  /// Whether any of Kapy's voice is still to be heard.
  bool get playing;

  /// Ends hearing and playing.
  Future<void> close();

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
enum TalkOutside { listening, thinking, speaking, paused, muted }

/// A press on the talk shown outside the app, or [call]: the phone took the
/// sound for a call.
enum TalkPress { mute, unmute, end, call }
