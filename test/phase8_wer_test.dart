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
final String? _whisperBin = Platform.environment['WHISPER_BIN'];
final String? _whisperModel = Platform.environment['WHISPER_MODEL'];
final String _espeak = Platform.isWindows ? 'espeak-ng.exe' : 'espeak-ng';
final bool _hasEspeak = _commandExists(_espeak);
final bool _hasWhisper = _whisperBin != null &&
    _whisperModel != null &&
    File(_whisperBin!).existsSync() &&
    File(_whisperModel!).existsSync();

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

void main() {
  group('WER on synthesized Arabic speech', skip: !_hasWhisper || !_hasEspeak
      ? 'WHISPER_BIN/WHISPER_MODEL or espeak-ng not available'
      : false, () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('zeron_wer_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('measures WER on a short Arabic clip', () async {
      const knownText = 'مرحبا بالعالم هذا اختبار للكلام العربي';
      final wavPath = p.join(tempDir.path, 'arabic.wav');
      // Generate synthesized Arabic speech with espeak-ng.
      final gen = await Process.run(_espeak, ['-v', 'ar', '-w', wavPath, knownText]);
      expect(gen.exitCode, 0, reason: '${gen.stderr}');
      expect(File(wavPath).existsSync(), isTrue);

      final engine = WhisperCppEngine(
        binaryPath: _whisperBin!,
        modelPath: _whisperModel!,
        outputDirectory: tempDir,
      );
      final status = await engine.status();
      expect(status.ready, isTrue);

      final transcript = await engine.transcribe(audioPath: wavPath, languageCode: 'ar');
      final hypothesis = transcript.text;
      final wer = _wer(knownText, hypothesis);

      // Report the measured value (printed, not invented).
      // ignore: avoid_print
      print('WER_MEASURED: ${wer.toStringAsFixed(4)} (reference: "$knownText", hypothesis: "$hypothesis")');
      // Sanity: WER should be a finite number between 0 and 1+.
      expect(wer.isFinite, isTrue);
      expect(wer, greaterThanOrEqualTo(0.0));
    });
  });
}
