import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_cpp_engine.dart';

/// WER (word error rate) on synthesized Arabic speech.
///
/// espeak-ng generates a short Arabic clip from a known sentence; the bundled
/// Whisper model transcribes it; the measured WER is reported. This is WER on
/// synthesized speech, not on human recordings. Nothing is invented: if the
/// model, binary or espeak-ng is missing, the whole group is skipped and no
/// number is reported.
///
/// The espeak-ng WAV (22050 Hz) is resampled to 16 kHz mono 16-bit with the
/// bundled FFmpeg before transcription, and whisper-cli is called with an
/// explicit `-l ar`.

final String? _whisperBin = Platform.environment['WHISPER_BIN'];
final String? _whisperModel = Platform.environment['WHISPER_MODEL'];
final String? _whisperModelTiny = Platform.environment['WHISPER_MODEL_TINY'];
final String _ffmpegBin = Platform.environment['FFMPEG_BIN'] ??
    (Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg');
final String _espeak = Platform.isWindows ? 'espeak-ng.exe' : 'espeak-ng';
final bool _hasEspeak = _commandExists(_espeak);
final bool _hasFfmpeg = File(_ffmpegBin).existsSync() || _commandExists(_ffmpegBin);
final bool _hasWhisper = _whisperBin != null &&
    File(_whisperBin!).existsSync();

bool _commandExists(String name) {
  try {
    final result = Process.runSync(Platform.isWindows ? 'where' : 'which', [name]);
    return result.exitCode == 0;
  } catch (_) {
    return false;
  }
}

/// Levenshtein distance at word level.
int _editDistance(List<String> a, List<String> b) {
  final m = a.length;
  final n = b.length;
  final dp = List.generate(m + 1, (_) => List.filled(n + 1, 0));
  for (var i = 0; i <= m; i++) {
    dp[i][0] = i;
  }
  for (var j = 0; j <= n; j++) {
    dp[0][j] = j;
  }
  for (var i = 1; i <= m; i++) {
    for (var j = 1; j <= n; j++) {
      if (a[i - 1] == b[j - 1]) {
        dp[i][j] = dp[i - 1][j - 1];
      } else {
        dp[i][j] = 1 + [dp[i - 1][j], dp[i][j - 1], dp[i - 1][j - 1]].reduce((x, y) => x < y ? x : y);
      }
    }
  }
  return dp[m][n];
}

double _wer(String reference, String hypothesis) {
  final ref = reference.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  final hyp = hypothesis.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (ref.isEmpty) return hyp.isEmpty ? 0.0 : 1.0;
  return _editDistance(ref, hyp) / ref.length;
}

Future<String> _transcribeModel({
  required String label,
  required String modelPath,
  required String wavPath,
  required Directory tempDir,
}) async {
  const knownText = 'مرحبا بالعالم هذا اختبار للكلام العربي';
  final prefix = p.join(tempDir.path, 'whisper_${label}_${DateTime.now().microsecondsSinceEpoch}');
  final args = whisperTranscribeArgs(
    modelPath: modelPath,
    wavPath: wavPath,
    outputPrefix: prefix,
    languageCode: 'ar',
  );
  // ignore: avoid_print
  print('WER_COMMAND ($label): ${_whisperBin!} ${args.join(' ')}');
  final result = await Process.run(_whisperBin!, args, stdoutEncoding: utf8, stderrEncoding: utf8);
  if (result.exitCode != 0) {
    // ignore: avoid_print
    print('WER_STDERR ($label): ${result.stderr}');
    throw StateError('whisper-cli exited ${result.exitCode}');
  }
  final jsonFile = File('$prefix.json');
  final content = await jsonFile.readAsString();
  try {
    await jsonFile.delete();
  } catch (_) {}
  final transcript = parseWhisperJson(content);
  final hypothesis = transcript.text;
  final wer = _wer(knownText, hypothesis);
  // ignore: avoid_print
  print('WER_MEASURED ($label): ${wer.toStringAsFixed(4)} (reference: "$knownText", hypothesis: "$hypothesis")');
  return hypothesis;
}

void main() {
  group('WER on synthesized Arabic speech', skip: !_hasWhisper || !_hasEspeak || !_hasFfmpeg
      ? 'WHISPER_BIN/WHISPER_MODEL or espeak-ng/ffmpeg not available'
      : false, () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('zeron_wer_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('measures WER on a short Arabic clip', timeout: const Timeout(Duration(minutes: 10)), () async {
      const knownText = 'مرحبا بالعالم هذا اختبار للكلام العربي';
      final espeakWav = p.join(tempDir.path, 'arabic_espeak.wav');
      // Generate synthesized Arabic speech with espeak-ng (22050 Hz mono).
      final gen = await Process.run(_espeak, ['-v', 'ar', '-w', espeakWav, knownText]);
      expect(gen.exitCode, 0, reason: '${gen.stderr}');
      expect(File(espeakWav).existsSync(), isTrue);

      // Resample to 16 kHz mono 16-bit WAV for whisper-cli.
      final wavPath = p.join(tempDir.path, 'arabic_16k.wav');
      final resample = await Process.run(_ffmpegBin, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-i', espeakWav,
        '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le',
        wavPath,
      ]);
      expect(resample.exitCode, 0, reason: '${resample.stderr}');
      expect(File(wavPath).existsSync(), isTrue);

      // Measure each available model.
      final models = <String, String>{};
      if (_whisperModel != null && File(_whisperModel!).existsSync()) {
        models['large-v3-turbo'] = _whisperModel!;
      }
      if (_whisperModelTiny != null && File(_whisperModelTiny!).existsSync()) {
        models['tiny'] = _whisperModelTiny!;
      }
      expect(models, isNotEmpty, reason: 'No Whisper model available');

      for (final entry in models.entries) {
        await _transcribeModel(
          label: entry.key,
          modelPath: entry.value,
          wavPath: wavPath,
          tempDir: tempDir,
        );
      }
    });
  });
}
