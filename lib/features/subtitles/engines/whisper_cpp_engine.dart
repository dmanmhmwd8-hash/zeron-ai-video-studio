import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';

/// Default model file name (whisper.cpp ggml large-v3-turbo, multilingual,
/// quantized q5_0). This is the approved model for Arabic speech recognition.
const String kWhisperDefaultModelFile = 'ggml-large-v3-turbo-q5_0.bin';

/// Default download URL of the large-v3-turbo model (about 574 MB). Used only
/// by the explicit "download model" action; never at app start.
const String kWhisperLargeV3TurboModelUrl =
    'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin';

/// Backwards-compatible alias for the old tiny-model constant.
const String kWhisperTinyModelUrl = kWhisperLargeV3TurboModelUrl;

/// Where the Whisper engine looks for its binary and model file.
class WhisperPaths {
  const WhisperPaths({required this.binaryPath, required this.modelPath});

  final String binaryPath;
  final String modelPath;
}

/// Resolves the Whisper binary and model paths.
///
/// For the binary: `envBinary`, then `<exe dir>/whisper/whisper-cli(.exe)`,
/// then `<exe dir>/whisper-cli(.exe)`; the first existing file wins.
/// For the model: `envModel`, then `<exe dir>/whisper/ggml-large-v3-turbo-q5_0.bin`, then
/// `<models dir>/ggml-large-v3-turbo-q5_0.bin`; the first existing file wins.
/// When nothing exists, the default target paths are returned so the UI can
/// show where the files must go.
WhisperPaths resolveWhisperPaths({
  required String executablePath,
  required String modelsDirectory,
  required bool windows,
  bool Function(String path)? exists,
  String? envBinary,
  String? envModel,
}) {
  final has = exists ?? (String path) => File(path).existsSync();
  final exeDir = executablePath.isEmpty ? '' : p.dirname(executablePath);
  final exe = windows ? 'whisper-cli.exe' : 'whisper-cli';
  final bundledDir = exeDir.isEmpty ? '' : p.join(exeDir, 'whisper');

  String? binary;
  if (envBinary != null && envBinary.trim().isNotEmpty) {
    binary = envBinary.trim();
  } else {
    final candidates = [
      if (bundledDir.isNotEmpty) p.join(bundledDir, exe),
      if (exeDir.isNotEmpty) p.join(exeDir, exe),
    ];
    for (final candidate in candidates) {
      if (has(candidate)) {
        binary = candidate;
        break;
      }
    }
    binary ??= candidates.isNotEmpty ? candidates.first : exe;
  }

  String? model;
  if (envModel != null && envModel.trim().isNotEmpty) {
    model = envModel.trim();
  } else {
    final candidates = [
      if (bundledDir.isNotEmpty) p.join(bundledDir, kWhisperDefaultModelFile),
      p.join(modelsDirectory, kWhisperDefaultModelFile),
    ];
    for (final candidate in candidates) {
      if (has(candidate)) {
        model = candidate;
        break;
      }
    }
    model ??= p.join(modelsDirectory, kWhisperDefaultModelFile);
  }
  return WhisperPaths(binaryPath: binary, modelPath: model);
}

/// FFmpeg arguments that turn a media file into the 16 kHz mono WAV that
/// Whisper expects. [startMs] and [durationMs] select a range of the source.
List<String> whisperAudioExtractArgs({
  required String inputPath,
  required String outputWavPath,
  int startMs = 0,
  int? durationMs,
}) {
  String s(int ms) => (ms / 1000.0).toStringAsFixed(3);
  return [
    '-y',
    '-hide_banner',
    '-loglevel',
    'error',
    if (startMs > 0) ...['-ss', s(startMs)],
    '-i',
    inputPath,
    if (durationMs != null && durationMs > 0) ...['-t', s(durationMs)],
    '-vn',
    '-ac',
    '1',
    '-ar',
    '16000',
    '-c:a',
    'pcm_s16le',
    outputWavPath,
  ];
}

/// Whisper.cpp arguments for word-level JSON output.
List<String> whisperTranscribeArgs({
  required String modelPath,
  required String wavPath,
  required String outputPrefix,
  String? languageCode,
}) {
  return [
    '-m',
    modelPath,
    '-f',
    wavPath,
    '-of',
    outputPrefix,
    '-ojf',
    '-l',
    (languageCode == null || languageCode.trim().isEmpty) ? 'auto' : languageCode.trim(),
    '-ml',
    '1',
    '-sow',
    '-np',
  ];
}

/// Parses the full JSON file that `whisper-cli -ojf` writes.
///
/// Words are built from the token list: a token that starts with a space (or
/// is the first token) starts a new word, tokens without a leading space are
/// joined to the current word, and the word end is the last token end. Times
/// come from `offsets.from` / `offsets.to` in milliseconds.
SpeechTranscript parseWhisperJson(String content) {
  final Object? decoded;
  try {
    decoded = jsonDecode(content);
  } catch (error) {
    throw EngineException('transcription_failed', 'The Whisper output is not valid JSON.', cause: error);
  }
  if (decoded is! Map) {
    throw const EngineException('transcription_failed', 'The Whisper output has an unexpected shape.');
  }
  final language = decoded['result'] is Map ? (decoded['result'] as Map)['language'] as String? : null;
  final transcription = decoded['transcription'];
  if (transcription is! List) {
    throw const EngineException('transcription_failed', 'The Whisper output has no transcription list.');
  }
  final words = <SpeechWord>[];
  String? currentText;
  int? currentStart;
  int? currentEnd;
  void flush() {
    final text = currentText?.trim();
    if (text != null && text.isNotEmpty && currentStart != null && currentEnd != null && currentEnd! > currentStart!) {
      words.add(SpeechWord(text: text, startMs: currentStart!, endMs: currentEnd!));
    }
    currentText = null;
    currentStart = null;
    currentEnd = null;
  }

  // whisper.cpp emits control tokens such as [_BEG_], [_LANG_en] and
  // [_TT_528] (timestamp markers). They are not spoken text.
  final specialToken = RegExp(r'^\s*\[_*[^\]]*\]\s*$');

  void addToken(String rawText, int startMs, int endMs) {
    if (rawText.trim().isEmpty || specialToken.hasMatch(rawText)) return;
    final startsWord = currentText == null || rawText.startsWith(' ') || rawText.startsWith('\n');
    if (startsWord) {
      flush();
      currentText = rawText;
      currentStart = startMs;
      currentEnd = endMs;
    } else {
      currentText = '${currentText ?? ''}$rawText';
      currentEnd = endMs;
    }
  }

  for (final segment in transcription) {
    if (segment is! Map) continue;
    final tokens = segment['tokens'];
    if (tokens is List && tokens.isNotEmpty && tokens.any((t) => t is Map && t['offsets'] is Map)) {
      for (final token in tokens) {
        if (token is! Map) continue;
        final text = token['text'];
        final offsets = token['offsets'];
        if (text is! String || offsets is! Map) continue;
        final from = offsets['from'];
        final to = offsets['to'];
        if (from is! num || to is! num) continue;
        addToken(text, from.round(), to.round());
      }
    } else {
      // Segment without token offsets: fall back to the segment text and range.
      final text = segment['text'];
      final offsets = segment['offsets'];
      if (text is String && offsets is Map && offsets['from'] is num && offsets['to'] is num) {
        flush();
        final from = (offsets['from'] as num).round();
        final to = (offsets['to'] as num).round();
        if (to > from && text.trim().isNotEmpty) {
          words.add(SpeechWord(text: text.trim(), startMs: from, endMs: to));
        }
      }
    }
  }
  flush();
  final fullText = words.map((w) => w.text).join(' ').trim();
  return SpeechTranscript(text: fullText, words: words, language: language);
}

/// Local Whisper engine: starts the whisper.cpp executable as a child process
/// and reads its word-level JSON output. Nothing leaves the machine.
class WhisperCppEngine implements SpeechToTextEngine {
  WhisperCppEngine({
    required this.binaryPath,
    required this.modelPath,
    required this.outputDirectory,
    ProcessLauncher? processLauncher,
    DateTime Function()? clock,
  }) : _launch = processLauncher ?? ((exe, args) => Process.run(exe, args, stdoutEncoding: utf8, stderrEncoding: utf8)),
       _clock = clock ?? DateTime.now;

  final String binaryPath;
  final String modelPath;

  /// Folder for the temporary JSON that whisper.cpp writes.
  final Directory outputDirectory;
  final ProcessLauncher _launch;
  final DateTime Function() _clock;

  /// Progress milestones (0..1) reported while the process runs.
  static const List<double> progressSteps = [0.1, 0.4, 0.7, 0.9];

  @override
  String get engineName => 'Whisper (local, whisper.cpp)';

  @override
  Future<SpeechEngineStatus> status() async {
    final hasBinary = binaryPath.isNotEmpty && File(binaryPath).existsSync();
    final hasModel = modelPath.isNotEmpty && File(modelPath).existsSync();
    if (!hasBinary) {
      return SpeechEngineStatus(
        state: SpeechEngineState.missingBinary,
        binaryPath: binaryPath,
        modelPath: modelPath,
        message: 'The whisper.cpp executable was not found at "$binaryPath".',
      );
    }
    if (!hasModel) {
      return SpeechEngineStatus(
        state: SpeechEngineState.missingModel,
        binaryPath: binaryPath,
        modelPath: modelPath,
        message: 'The Whisper model file was not found at "$modelPath".',
      );
    }
    return SpeechEngineStatus(state: SpeechEngineState.ready, binaryPath: binaryPath, modelPath: modelPath);
  }

  @override
  Future<SpeechTranscript> transcribe({
    required String audioPath,
    String? languageCode,
    void Function(double progress)? onProgress,
  }) async {
    final current = await status();
    if (!current.ready) {
      if (current.state == SpeechEngineState.missingModel) {
        throw EngineException('stt_missing_model', current.message ?? 'The Whisper model is not installed.');
      }
      throw EngineException('stt_unavailable', current.message ?? 'The local Whisper engine is not installed.');
    }
    if (!File(audioPath).existsSync()) {
      throw EngineException('transcription_failed', 'The audio file does not exist: $audioPath');
    }
    await outputDirectory.create(recursive: true);
    final prefix = p.join(outputDirectory.path, 'whisper_${_clock().microsecondsSinceEpoch}');
    final jsonPath = '$prefix.json';
    final args = whisperTranscribeArgs(
      modelPath: modelPath,
      wavPath: audioPath,
      outputPrefix: prefix,
      languageCode: languageCode,
    );
    onProgress?.call(0);
    final ProcessResult result;
    try {
      result = await _launch(binaryPath, args);
    } on ProcessException catch (error) {
      throw EngineException('transcription_failed', 'Could not start Whisper ("$binaryPath"): $error', cause: error);
    }
    onProgress?.call(progressSteps[2]);
    if (result.exitCode != 0) {
      final tail = '${result.stderr ?? ''}'.trim();
      throw EngineException(
        'transcription_failed',
        'Whisper exited with code ${result.exitCode}.${tail.isEmpty ? '' : ' $tail'}',
      );
    }
    final jsonFile = File(jsonPath);
    if (!await jsonFile.exists()) {
      throw const EngineException('transcription_failed', 'Whisper did not write its JSON output.');
    }
    final content = await jsonFile.readAsString();
    try {
      await jsonFile.delete();
    } catch (_) {
      // Temporary file cleanup is best effort.
    }
    final transcript = parseWhisperJson(content);
    onProgress?.call(1);
    return transcript;
  }
}
