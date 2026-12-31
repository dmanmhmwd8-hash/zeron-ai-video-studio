import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_cpp_engine.dart';

/// WER (word error rate) on Arabic speech.
///
/// Real human recordings are the scored test. A short espeak-ng clip is kept
/// only as an informational print: synthesized speech is not what an owner
/// records, so it is never treated as a WER result.
///
/// Whisper is called with plain flags only: `-m model -f wav -ojf -l ar -np`.
/// No `-ml 1 -sow` is used, because those flags force one-word segments and
/// are known to make whisper.cpp hallucinate.

final String? _whisperBin = Platform.environment['WHISPER_BIN'];
final String? _whisperModel = Platform.environment['WHISPER_MODEL'];
final String? _whisperModelTiny = Platform.environment['WHISPER_MODEL_TINY'];
final String _ffmpegBin = Platform.environment['FFMPEG_BIN'] ??
    (Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg');
final String _espeak = Platform.isWindows ? 'espeak-ng.exe' : 'espeak-ng';
final bool _hasEspeak = _commandExists(_espeak);
final bool _hasFfmpeg = File(_ffmpegBin).existsSync() || _commandExists(_ffmpegBin);
final bool _hasWhisper =
    _whisperBin != null && File(_whisperBin!).existsSync();
final bool _hasArabicModel =
    _whisperModel != null && File(_whisperModel!).existsSync();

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

/// Normalize Arabic text for WER scoring.
///
/// Strips diacritics and tatweel, unifies alef/ya/ta-marbuta forms, and
/// drops punctuation and extra spaces.
String _normalizeArabic(String text) {
  var t = text;
  t = t.replaceAll(RegExp(r'[\u064B-\u065F\u0670\u06D6-\u06ED]'), '');
  t = t.replaceAll('\u0640', '');
  t = t.replaceAll(RegExp(r'[أإآٱ]'), 'ا');
  t = t.replaceAll(RegExp(r'[ىئ]'), 'ي');
  t = t.replaceAll('ة', 'ه');
  t = t.replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), '');
  t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t;
}

double _wer(String reference, String hypothesis) {
  final ref = reference.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  final hyp = hypothesis.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (ref.isEmpty) return hyp.isEmpty ? 0.0 : 1.0;
  return _editDistance(ref, hyp) / ref.length;
}

double _werNormalized(String reference, String hypothesis) {
  return _wer(_normalizeArabic(reference), _normalizeArabic(hypothesis));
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

Future<String> _transcribe({
  required String label,
  required String modelPath,
  required String wavPath,
  required Directory tempDir,
  required String reference,
  required bool scored,
}) async {
  final prefix = p.join(tempDir.path, 'whisper_${label}_${DateTime.now().microsecondsSinceEpoch}');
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
  if (scored) {
    final raw = _wer(reference, hypothesis);
    final normalized = _werNormalized(reference, hypothesis);
    // ignore: avoid_print
    print('WER_RAW ($label): ${raw.toStringAsFixed(4)} (reference: "$reference", hypothesis: "$hypothesis")');
    // ignore: avoid_print
    print('WER_NORMALIZED ($label): ${normalized.toStringAsFixed(4)} (reference: "${_normalizeArabic(reference)}", hypothesis: "${_normalizeArabic(hypothesis)}")');
  } else {
    // ignore: avoid_print
    print('ESPEAK_HYPOTHESIS ($label): "$hypothesis"');
  }
  return hypothesis;
}

/// Short human Arabic recordings used for the real-speech check.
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
  group('WER on Arabic speech', skip: !_hasWhisper || !_hasFfmpeg || !_hasArabicModel
      ? 'WHISPER_BIN/WHISPER_MODEL or ffmpeg not available'
      : false, () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('zeron_wer_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('measures WER on short Arabic clips', timeout: const Timeout(Duration(minutes: 20)), () async {
      const knownText = 'مرحبا بالعالم هذا اختبار للكلام العربي';

      if (_hasEspeak) {
        final voices = await Process.run(_espeak, ['--voices=ar']);
        // ignore: avoid_print
        print('ESPEAK_VOICES_AR: exit=${voices.exitCode}\n${voices.stdout}\n${voices.stderr}');
        if (voices.exitCode == 0 && voices.stdout.toString().trim().isNotEmpty) {
          final espeakWav = p.join(tempDir.path, 'arabic_espeak.wav');
          final textFile = p.join(tempDir.path, 'arabic_text.txt');
          await File(textFile).writeAsString(knownText, encoding: utf8);
          final espeakArgs = ['-v', 'ar', '-w', espeakWav, '-f', textFile];
          // ignore: avoid_print
          print('ESPEAK_COMMAND: $_espeak ${espeakArgs.join(' ')}');
          final gen = await Process.run(_espeak, espeakArgs);
          // ignore: avoid_print
          print('ESPEAK_EXIT: ${gen.exitCode} stderr=${gen.stderr}');
          if (gen.exitCode == 0 && File(espeakWav).existsSync()) {
            final espeakSize = File(espeakWav).lengthSync();
            // ignore: avoid_print
            print('ESPEAK_WAV_SIZE: $espeakSize bytes');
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
            }
            final durMatch = RegExp(r'Duration: (\d{2}):(\d{2}):(\d{2}\.\d{2})').firstMatch(vol.stderr.toString());
            if (durMatch != null) {
              // ignore: avoid_print
              print('ESPEAK_DURATION: ${durMatch.group(1)}:${durMatch.group(2)}:${durMatch.group(3)}');
            }

            final wavPath = p.join(tempDir.path, 'arabic_16k.wav');
            final resample = await Process.run(_ffmpegBin, [
              '-y', '-hide_banner', '-loglevel', 'error',
              '-i', espeakWav,
              '-ac', '1', '-ar', '16000', '-c:a', 'pcm_s16le',
              wavPath,
            ]);
            // ignore: avoid_print
            print('ESPEAK_RESAMPLE_EXIT: ${resample.exitCode} stderr=${resample.stderr}');
            if (resample.exitCode == 0 && File(wavPath).existsSync()) {
              final resampledSize = File(wavPath).lengthSync();
              // ignore: avoid_print
              print('ESPEAK_RESAMPLED_WAV_SIZE: $resampledSize bytes');
              final models = <String, String>{};
              models['large-v3-turbo (informational)'] = _whisperModel!;
              if (_whisperModelTiny != null && File(_whisperModelTiny!).existsSync()) {
                models['tiny (informational)'] = _whisperModelTiny!;
              }
              for (final entry in models.entries) {
                try {
                  await _transcribe(
                    label: entry.key,
                    modelPath: entry.value,
                    wavPath: wavPath,
                    tempDir: tempDir,
                    reference: knownText,
                    scored: false,
                  );
                } catch (e) {
                  // ignore: avoid_print
                  print('ESPEAK_TRANSCRIPTION_FAILED ($entry): $e');
                }
              }
            }
          }
        }
      } else {
        // ignore: avoid_print
        print('ESPEAK_SKIPPED: espeak-ng is not available');
      }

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

        await _transcribe(
          label: 'large-v3-turbo ($label)',
          modelPath: _whisperModel!,
          wavPath: realWav,
          tempDir: tempDir,
          reference: reference,
          scored: true,
        );
      }
    });
  });
}
