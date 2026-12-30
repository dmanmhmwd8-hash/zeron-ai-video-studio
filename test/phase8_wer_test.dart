import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_cpp_engine.dart';

/// WER (word error rate) on synthesized and real Arabic speech.
///
/// Two kinds of clips are measured:
/// 1. A short clip synthesized by espeak-ng from a known Arabic sentence.
/// 2. Short human recordings downloaded in CI from stable URLs (see
///    [_realSpeechClips]). The source and licence of each clip are printed.
///
/// Whisper is called with plain flags only: `-m model -f wav -ojf -l ar -np`.
/// No `-ml 1 -sow` is used, because those flags force one-word segments and
/// are known to make whisper.cpp hallucinate.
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

Future<void> _downloadFile(String url, String dest) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close();
    if (response.statusCode != 200) {
      throw StateError('Download failed for $url (HTTP ${response.statusCode})');
    }
    final out = File(dest).openWrite();
    await response.pipe(out);
    await out.close();
  } finally {
    client.close();
  }
}

Future<String> _transcribeModel({
  required String label,
  required String modelPath,
  required String wavPath,
  required Directory tempDir,
  required String reference,
}) async {
  final prefix = p.join(tempDir.path, 'whisper_${label}_${DateTime.now().microsecondsSinceEpoch}');
  // Plain whisper.cpp flags only. No -ml 1 / -sow.
  final args = <String>[
    '-m', modelPath,
    '-f', wavPath,
    '-of', prefix,
    '-ojf',
    '-l', 'ar',
    '-np',
  ];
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
  final wer = _wer(reference, hypothesis);
  // ignore: avoid_print
  print('WER_MEASURED ($label): ${wer.toStringAsFixed(4)} (reference: "$reference", hypothesis: "$hypothesis")');
  return hypothesis;
}

/// Short human Arabic recordings used for the real-speech check.
///
/// Sources and licences:
/// - common-voice-msa: Mozilla Common Voice 18.0, Arabic test split, clip
///   common_voice_ar_27141077.mp3. CC0 1.0. Redistributed via
///   abedbanna/Sygma-ASR-Arabic (test_audio/benchmark_samples/common_voice/).
///   Reference from results.csv of that repository.
/// - masc-gulf: MASC test split, clip v_Ma1Vf_wDs_76.52.wav. CC BY 4.0.
///   Redistributed via abedbanna/Sygma-ASR-Arabic
///   (test_audio/benchmark_samples/masc/). Reference from results.csv.
const List<Map<String, String>> _realSpeechClips = <Map<String, String>>[
  <String, String>{
    'label': 'common-voice-msa',
    'url':
        'https://raw.githubusercontent.com/abedbanna/Sygma-ASR-Arabic/main/test_audio/benchmark_samples/common_voice/common_voice_ar_27141077.mp3',
    'reference': 'كانت ليلى وسط الطّريق',
    'source':
        'Mozilla Common Voice 18.0, Arabic test split, clip common_voice_ar_27141077.mp3 (redistributed via abedbanna/Sygma-ASR-Arabic)',
    'license': 'CC0 1.0',
  },
  <String, String>{
    'label': 'masc-gulf',
    'url':
        'https://raw.githubusercontent.com/abedbanna/Sygma-ASR-Arabic/main/test_audio/benchmark_samples/masc/v_Ma1Vf_wDs_76.52.wav',
    'reference': 'وحرك ابهامك وحاول اتشيل كتاب',
    'source':
        'MASC test split, clip v_Ma1Vf_wDs_76.52.wav (redistributed via abedbanna/Sygma-ASR-Arabic)',
    'license': 'CC BY 4.0',
  },
];

void main() {
  group('WER on synthesized and real Arabic speech', skip: !_hasWhisper || !_hasEspeak || !_hasFfmpeg
      ? 'WHISPER_BIN/WHISPER_MODEL or espeak-ng/ffmpeg not available'
      : false, () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('zeron_wer_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('measures WER on short Arabic clips', timeout: const Timeout(Duration(minutes: 15)), () async {
      const knownText = 'مرحبا بالعالم هذا اختبار للكلام العربي';
      // Check that the Arabic voice is really available in espeak-ng.
      final voices = await Process.run(_espeak, ['--voices=ar']);
      // ignore: avoid_print
      print('ESPEAK_VOICES_AR: exit=${voices.exitCode}\n${voices.stdout}\n${voices.stderr}');
      expect(voices.exitCode, 0, reason: 'espeak-ng --voices=ar failed: ${voices.stderr}');
      expect(voices.stdout.toString().trim(), isNotEmpty, reason: 'espeak-ng Arabic voice is not installed');
      final espeakWav = p.join(tempDir.path, 'arabic_espeak.wav');
      // Write the reference text to a UTF-8 file and pass it via -f.
      final textFile = p.join(tempDir.path, 'arabic_text.txt');
      await File(textFile).writeAsString(knownText, encoding: utf8);
      // Generate synthesized Arabic speech with espeak-ng (22050 Hz mono).
      final espeakArgs = ['-v', 'ar', '-w', espeakWav, '-f', textFile];
      // ignore: avoid_print
      print('ESPEAK_COMMAND: $_espeak ${espeakArgs.join(' ')}');
      final gen = await Process.run(_espeak, espeakArgs);
      // ignore: avoid_print
      print('ESPEAK_EXIT: ${gen.exitCode} stderr=${gen.stderr}');
      expect(gen.exitCode, 0, reason: '${gen.stderr}');
      expect(File(espeakWav).existsSync(), isTrue);
      final espeakSize = File(espeakWav).lengthSync();
      // ignore: avoid_print
      print('ESPEAK_WAV_SIZE: $espeakSize bytes');

      // Measure duration and volume of the espeak clip.
      final vol = await Process.run(_ffmpegBin, [
        '-hide_banner', '-i', espeakWav, '-af', 'volumedetect', '-f', 'null', '-',
      ]);
      // ignore: avoid_print
      print('ESPEAK_VOLUME: exit=${vol.exitCode}\n${vol.stderr}');
      final maxVolMatch = RegExp(r'max_volume:\s*(-?[\d.]+)\s*dB').firstMatch(vol.stderr.toString());
      if (maxVolMatch != null) {
        final maxVol = double.tryParse(maxVolMatch.group(1)!);
        // ignore: avoid_print
        print('ESPEAK_MAX_VOLUME: $maxVol dB');
        expect(maxVol, isNotNull);
        expect(maxVol!, greaterThan(-60.0),
            reason: 'espeak clip is silence (max volume $maxVol dB)');
      }
      final durMatch = RegExp(r'Duration: (\d{2}):(\d{2}):(\d{2}\.\d{2})').firstMatch(vol.stderr.toString());
      if (durMatch != null) {
        // ignore: avoid_print
        print('ESPEAK_DURATION: ${durMatch.group(1)}:${durMatch.group(2)}:${durMatch.group(3)}');
      }

      // Resample to 16 kHz mono 16-bit WAV for whisper-cli.
      final wavPath = p.join(tempDir.path, 'arabic_16k.wav');
      final resample = await Process.run(_ffmpegBin, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-i', espeakWav,
        '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le',
        wavPath,
      ]);
      // ignore: avoid_print
      print('RESAMPLE_EXIT: ${resample.exitCode} stderr=${resample.stderr}');
      expect(resample.exitCode, 0, reason: '${resample.stderr}');
      expect(File(wavPath).existsSync(), isTrue);
      final resampledSize = File(wavPath).lengthSync();
      // ignore: avoid_print
      print('RESAMPLED_WAV_SIZE: $resampledSize bytes');
      expect(resampledSize, greaterThan(0));

      // Measure each available model on the synthesized clip.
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
          reference: knownText,
        );
      }

      // Real human speech clips.
      if (_whisperModel != null && File(_whisperModel!).existsSync()) {
        for (final clip in _realSpeechClips) {
          final label = clip['label']!;
          final reference = clip['reference']!;
          // ignore: avoid_print
          print('REAL_CLIP: $label');
          // ignore: avoid_print
          print('REAL_CLIP_SOURCE: ${clip['source']}');
          // ignore: avoid_print
          print('REAL_CLIP_LICENSE: ${clip['license']}');
          final isMp3 = clip['url']!.toLowerCase().endsWith('.mp3');
          final ext = isMp3 ? 'mp3' : 'wav';
          final downloadPath = p.join(tempDir.path, 'real_$label.$ext');
          await _downloadFile(clip['url']!, downloadPath);
          final realWav = p.join(tempDir.path, 'real_${label}_16k.wav');
          final rr = await Process.run(_ffmpegBin, [
            '-y', '-hide_banner', '-loglevel', 'error',
            '-i', downloadPath,
            '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le',
            realWav,
          ]);
          // ignore: avoid_print
          print('REAL_RESAMPLE_EXIT ($label): ${rr.exitCode} stderr=${rr.stderr}');
          expect(rr.exitCode, 0, reason: '${rr.stderr}');
          expect(File(realWav).existsSync(), isTrue);
          final realSize = File(realWav).lengthSync();
          // ignore: avoid_print
          print('REAL_RESAMPLED_WAV_SIZE ($label): $realSize bytes');
          expect(realSize, greaterThan(0));

          await _transcribeModel(
            label: 'large-v3-turbo ($label)',
            modelPath: _whisperModel!,
            wavPath: realWav,
            tempDir: tempDir,
            reference: reference,
          );
        }
      }
    });
  });
}
