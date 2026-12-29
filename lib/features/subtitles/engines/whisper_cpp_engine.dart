import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_model_downloader.dart';

/// Whisper.cpp engine: runs `whisper-cli` (or `main`) on a 16 kHz mono WAV
/// and parses the JSON output for word timings.
class WhisperCppEngine implements SpeechToTextEngine {
  WhisperCppEngine({
    this.binaryPath,
    this.modelPath,
    this.launcher = _defaultLauncher,
    this.modelDownloader,
  });

  /// Path of the `whisper-cli` (or `main`) executable.
  final String? binaryPath;

  /// Path of the ggml model file.
  final String? modelPath;

  final ProcessLauncher launcher;
  final WhisperModelDownloader? modelDownloader;

  @override
  String get engineName => 'Whisper (local)';

  static Future<ProcessResult> _defaultLauncher(String executable, List<String> arguments) {
    return Process.run(executable, arguments);
  }

  String? _resolvedBinary;
  String? _resolvedModel;

  /// Resolves the binary path, checking several candidate locations.
  Future<String?> _findBinary() async {
    if (_resolvedBinary != null) return _resolvedBinary;
    if (binaryPath != null && await File(binaryPath!).exists()) {
      _resolvedBinary = binaryPath;
      return _resolvedBinary;
    }
    final candidates = <String>[
      p.join(Platform.resolvedExecutable, '..', 'whisper', 'whisper-cli'),
      p.join(Platform.resolvedExecutable, '..', 'whisper', 'main'),
      p.join('whisper', 'whisper-cli'),
      p.join('whisper', 'main'),
      'whisper-cli',
      'main',
    ];
    for (final candidate in candidates) {
      try {
        if (await File(candidate).exists()) {
          _resolvedBinary = candidate;
          return _resolvedBinary;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Resolves the model path, checking several candidate locations.
  Future<String?> _findModel() async {
    if (_resolvedModel != null) return _resolvedModel;
    if (modelPath != null && await File(modelPath!).exists()) {
      _resolvedModel = modelPath;
      return _resolvedModel;
    }
    final candidates = <String>[
      p.join(Platform.resolvedExecutable, '..', 'whisper', 'ggml-base.en.bin'),
      p.join(Platform.resolvedExecutable, '..', 'models', 'ggml-base.en.bin'),
      p.join('whisper', 'ggml-base.en.bin'),
      p.join('models', 'ggml-base.en.bin'),
    ];
    for (final candidate in candidates) {
      try {
        if (await File(candidate).exists()) {
          _resolvedModel = candidate;
          return _resolvedModel;
        }
      } catch (_) {}
    }
    return null;
  }

  @override
  Future<SpeechEngineStatus> status() async {
    final binary = await _findBinary();
    final model = await _findModel();
    if (binary == null) {
      return SpeechEngineStatus(
        state: SpeechEngineState.missingBinary,
        binaryPath: binaryPath ?? 'whisper/whisper-cli',
        modelPath: modelPath ?? 'whisper/ggml-base.en.bin',
        message: 'The Whisper binary is not installed.',
      );
    }
    if (model == null) {
      return SpeechEngineStatus(
        state: SpeechEngineState.missingModel,
        binaryPath: binary,
        modelPath: modelPath ?? 'whisper/ggml-base.en.bin',
        message: 'The Whisper model is not installed.',
      );
    }
    return SpeechEngineStatus(
      state: SpeechEngineState.ready,
      binaryPath: binary,
      modelPath: model,
    );
  }

  @override
  Future<SpeechTranscript> transcribe({
    required String audioPath,
    String? languageCode,
    void Function(double progress)? onProgress,
  }) async {
    final status = await this.status();
    if (!status.ready) {
      throw EngineException('stt_unavailable', status.message ?? 'The local speech engine is not installed.');
    }
    final outputDir = p.dirname(audioPath);
    final baseName = p.basenameWithoutExtension(audioPath);
    final jsonPath = p.join(outputDir, '$baseName.json');
    final args = <String>[
      '-m', status.modelPath,
      '-f', audioPath,
      '-of', p.join(outputDir, baseName),
      '-oj',
      '-l', languageCode ?? 'auto',
    ];
    onProgress?.call(0.05);
    final result = await launcher(status.binaryPath, args);
    onProgress?.call(0.9);
    if (result.exitCode != 0) {
      throw EngineException(
        'transcription_failed',
        'Whisper failed (exit ${result.exitCode}). ${result.stderr}',
      );
    }
    final jsonFile = File(jsonPath);
    if (!await jsonFile.exists()) {
      throw const EngineException('transcription_failed', 'Whisper did not produce JSON output.');
    }
    final contents = await jsonFile.readAsString();
    final parsed = jsonDecode(contents);
    final words = <SpeechWord>[];
    final segments = parsed is Map ? parsed['transcription'] : null;
    if (segments is List) {
      for (final segment in segments) {
        if (segment is! Map) continue;
        final tokens = segment['tokens'];
        if (tokens is List) {
          for (final token in tokens) {
            if (token is! Map) continue;
            final text = token['text'];
            final timestamps = token['timestamps'];
            if (text is! String || timestamps is! Map) continue;
            final from = timestamps['from'];
            final to = timestamps['to'];
            if (from is! String || to is! String) continue;
            final start = _parseWhisperTime(from);
            final end = _parseWhisperTime(to);
            if (start == null || end == null || end <= start) continue;
            final clean = text.trim();
            if (clean.isEmpty) continue;
            words.add(SpeechWord(text: clean, startMs: start, endMs: end));
          }
        }
      }
    }
    final fullText = words.map((w) => w.text).join(' ');
    return SpeechTranscript(text: fullText, words: words);
  }

  static int? _parseWhisperTime(String raw) {
    final parts = raw.split(':');
    if (parts.length != 3) return null;
    final hours = int.tryParse(parts[0]);
    final minutes = int.tryParse(parts[1]);
    final seconds = double.tryParse(parts[2]);
    if (hours == null || minutes == null || seconds == null) return null;
    return ((hours * 60 + minutes) * 60 * 1000 + (seconds * 1000).round());
  }
}
