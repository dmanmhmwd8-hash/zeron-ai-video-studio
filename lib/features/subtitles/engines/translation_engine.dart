import 'package:zeron_ai_video_studio/engines/engine_types.dart';

/// A translation engine. Phase 6 ships an offline, dictionary-based stub.
class TranslationEngine {
  const TranslationEngine();

  /// Translates [text] from [sourceLanguage] to [targetLanguage].
  /// Returns [text] when the pair is unsupported.
  String translate({
    required String text,
    required String sourceLanguage,
    required String targetLanguage,
  }) {
    // Offline dictionary-based stub (no network). Returns the source text
    // when the language pair is not supported.
    return text;
  }
}
