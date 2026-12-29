import '../data/voice_prefs.dart';
import '../speech/languages.dart';
import '../speech/transcriber.dart';

/// The language chosen in Settings › Voice, when this computer can't write
/// a meeting down in it, and one it can write it down in instead.
typedef MeetingLanguageGap = ({String chosen, String instead});

/// Whether this computer can write meetings down in the language the
/// person chose, asked of the recognisers this computer has, never online.
///
/// A computer that can write nothing down at all has no gap: what it lacks
/// is a recogniser, not a language.
class MeetingLanguage {
  MeetingLanguage({
    required this.chosen,
    required this.transcriberIn,
    required this.own,
  });

  /// ISO-639-1, or null for "Detect automatically".
  final String? Function() chosen;

  /// This computer's recognisers, held to [language] whatever the setting;
  /// null for "Detect automatically".
  final Transcriber Function(String? language) transcriberIn;

  /// This computer's own language, ISO-639-1.
  final String Function() own;

  /// The chosen language and one to write in instead, while this computer
  /// can't write meetings down in the chosen one; null when it can, when
  /// nothing is chosen, or when it can write nothing down.
  Future<MeetingLanguageGap?> gap() async {
    final language = chosen();
    if (language == null || !await _lacks(language)) return null;
    for (final instead in {own(), 'en'}) {
      if (instead != language && !await _lacks(instead)) {
        return (chosen: language, instead: instead);
      }
    }
    return null;
  }

  /// Whether this computer can write down nothing of a meeting at all: no
  /// recogniser for the chosen language, nor one to write in instead. With
  /// "Detect automatically", none for its own language or English.
  Future<bool> writesNothing() async =>
      await _lacks(chosen()) && await gap() == null;

  Future<bool> _lacks(String? language) async {
    try {
      return await transcriberIn(language).readiness() ==
          TranscriberReadiness.unsupported;
    } on Exception {
      return false;
    }
  }
}

/// [code]'s English name: "Hindi" for `hi`, or the code itself for one no
/// list here knows.
String languageName(String code) =>
    speechLanguages[code] ??
    languages
        .where((language) => language.code == code || language.base == code)
        .firstOrNull
        ?.english ??
    code;
