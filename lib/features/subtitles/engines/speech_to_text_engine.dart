import 'dart:io';

/// One word recognised by a speech engine with its timing inside the audio
/// file that was given to the engine (milliseconds from the audio start).
class SpeechWord {
  const SpeechWord({required this.text, required this.startMs, required this.endMs});

  final String text;
  final int startMs;
  final int endMs;

  int get durationMs => endMs - startMs;
}

/// Result of one speech-to-text run.
class SpeechTranscript {
  const SpeechTranscript({required this.text, required this.words, this.language});

  final String text;
  final List<SpeechWord> words;

  /// Language code reported by the engine, when it reports one.
  final String? language;
}

/// Availability of a local speech engine.
enum SpeechEngineState { ready, missingBinary, missingModel }

class SpeechEngineStatus {
  const SpeechEngineStatus({
    required this.state,
    required this.binaryPath,
    required this.modelPath,
    this.message,
  });

  final SpeechEngineState state;

  /// Path of the engine executable the app looks for.
  final String binaryPath;

  /// Path of the model file the app looks for.
  final String modelPath;
  final String? message;

  bool get ready => state == SpeechEngineState.ready;
}

/// Signature of a child-process launcher, so the Whisper engine can be tested
/// without the real binary.
typedef ProcessLauncher = Future<ProcessResult> Function(String executable, List<String> arguments);

/// A local, offline speech-to-text engine.
///
/// The engine must run on the device: no network calls, no cloud service. The
/// first implementation is [WhisperCppEngine] (whisper.cpp binary plus a ggml
/// model file); another local engine can replace it through this interface.
abstract interface class SpeechToTextEngine {
  /// Short engine name shown in the UI, for example `Whisper (local)`.
  String get engineName;

  /// Checks that the binary and the model are present on this machine.
  Future<SpeechEngineStatus> status();

  /// Transcribes the 16 kHz mono WAV file at [audioPath].
  ///
  /// Word times are relative to the start of [audioPath]. Throws
  /// `EngineException` with code `stt_unavailable` when the engine is not
  /// installed and `transcription_failed` when the run fails.
  Future<SpeechTranscript> transcribe({
    required String audioPath,
    String? languageCode,
    void Function(double progress)? onProgress,
  });
}
