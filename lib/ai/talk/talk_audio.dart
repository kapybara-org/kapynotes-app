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
}
