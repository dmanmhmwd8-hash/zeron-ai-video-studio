import 'dart:io';

import 'package:zeron_ai_video_studio/engines/engine_types.dart';

/// Availability of a local translation model.
class TranslationStatus {
  const TranslationStatus({required this.available, this.reason, this.modelPath});

  final bool available;

  /// Why translation is not available, shown in the UI.
  final String? reason;
  final String? modelPath;

  static const TranslationStatus unavailable = TranslationStatus(
    available: false,
    reason: 'No local translation model is installed. Translation stays off; nothing is sent to the internet.',
  );
}

/// Offline translation of subtitle text.
///
/// The app never calls a cloud service. A local engine is used only when its
/// model is installed; otherwise [status] reports unavailable and the UI shows
/// the option as unavailable.
abstract interface class TranslationEngine {
  String get engineName;

  TranslationStatus status();

  /// Translates [text] from [fromLanguage] to [toLanguage] on this machine.
  /// Throws `EngineException` with code `translation_unavailable` when no
  /// local model is installed.
  Future<String> translate(String text, {required String fromLanguage, required String toLanguage});
}

/// Default implementation: looks for a local model file and a local runner.
///
/// No such model ships with the app, so [status] normally returns
/// [TranslationStatus.unavailable]. Another local engine can replace this
/// class through [TranslationEngine] without touching the UI.
class LocalTranslationEngine implements TranslationEngine {
  LocalTranslationEngine({
    required this.modelPath,
    required this.runnerPath,
    bool Function(String path)? exists,
  }) : _exists = exists ?? ((path) => File(path).existsSync());

  final String modelPath;
  final String runnerPath;
  final bool Function(String path) _exists;

  @override
  String get engineName => 'Local translation';

  @override
  TranslationStatus status() {
    final model = modelPath.trim();
    final runner = runnerPath.trim();
    if (model.isEmpty || !_exists(model) || runner.isEmpty || !_exists(runner)) {
      return TranslationStatus(
        available: false,
        reason: TranslationStatus.unavailable.reason,
        modelPath: model,
      );
    }
    return TranslationStatus(
      available: false,
      reason: 'No local translation command is configured for this model.',
      modelPath: model,
    );
  }

  @override
  Future<String> translate(String text, {required String fromLanguage, required String toLanguage}) {
    throw EngineException(
      'translation_unavailable',
      status().reason ?? 'Translation is not available.',
    );
  }
}
