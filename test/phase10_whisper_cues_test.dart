// ignore_for_file: avoid_print

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/features/camera_switch/application/camera_switch_service.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_cpp_engine.dart';

/// End-to-end check: real Arabic Whisper transcript -> real transcript cues ->
/// camera cut boundaries snap to those cues.
///
/// The audio is two real Arabic recordings concatenated: the CC0 Common Voice
/// clip that the Phase 8 WER test uses and a second CC0 Common Voice clip with
/// a different voice from the same benchmark set. Whisper
/// large-v3-turbo (whisper.cpp) transcribes the joined audio. Its word times
/// are grouped into cues by pauses (gap above 400 ms). Those cues are fed to
/// `CameraSwitchService.detectSpeakers` as the transcript. Nothing is faked:
/// when the Whisper binary or model is missing the whole group is skipped with
/// an explicit reason that names the missing file.
///
/// CI provides WHISPER_BIN and WHISPER_MODEL; locally the group is skipped.

final String? _whisperBin = Platform.environment['WHISPER_BIN'];
final String? _whisperModel = Platform.environment['WHISPER_MODEL'];
final String _ffmpegDir =
    Platform.environment['FFMPEG_DIR'] ?? '/opt/freebuff/ffmpeg/bin';
final String _ffmpegBin =
    '$_ffmpegDir/${Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg'}';
final String _ffprobeBin =
    '$_ffmpegDir/${Platform.isWindows ? 'ffprobe.exe' : 'ffprobe'}';

final bool _hasWhisperBin =
    _whisperBin != null && File(_whisperBin!).existsSync();
final bool _hasWhisperModel =
    _whisperModel != null && File(_whisperModel!).existsSync();
final bool _hasFfmpeg = File(_ffmpegBin).existsSync();

String get _skipReason {
  final missing = <String>[];
  final bin = _whisperBin ?? 'not set';
  if (!_hasWhisperBin) missing.add('WHISPER_BIN ($bin)');
  final model = _whisperModel ?? 'not set';
  if (!_hasWhisperModel) missing.add('WHISPER_MODEL ($model)');
  if (!_hasFfmpeg) missing.add('FFMPEG_DIR ($_ffmpegDir)');
  return missing.isEmpty
      ? ''
      : 'blocked: missing ${missing.join(', ')}; the real Whisper cue test needs the local whisper-cli binary and model';
}

const String _clipAUrl =
    'https://raw.githubusercontent.com/abedbanna/Sygma-ASR-Arabic/main/test_audio/benchmark_samples/common_voice/common_voice_ar_27141077.mp3';
const String _clipBUrl =
    'https://raw.githubusercontent.com/abedbanna/Sygma-ASR-Arabic/main/test_audio/benchmark_samples/common_voice/common_voice_ar_19644854.mp3';

Future<void> _download(String url, String dest) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(Uri.parse(url));
    final res = await req.close();
    if (res.statusCode != 200) {
      throw StateError('download failed ($url): HTTP ${res.statusCode}');
    }
    final out = File(dest).openWrite();
    await res.pipe(out);
    await out.close();
  } finally {
    client.close();
  }
}

Future<void> _run(String exe, List<String> args) async {
  final r = await Process.run(exe, args);
  if (r.exitCode != 0) {
    throw StateError('$exe failed (${r.exitCode}): ${r.stderr}');
  }
}

Future<int> _durationMs(String path) async {
  final r = await Process.run(_ffprobeBin, [
    '-v',
    'error',
    '-show_entries',
    'format=duration',
    '-of',
    'default=noprint_wrappers=1:nokey=1',
    path,
  ]);
  return ((double.tryParse(r.stdout.toString().trim()) ?? 0) * 1000).round();
}

/// Groups real Whisper words into cues: a new cue starts when the pause
/// before a word is above [gapMs] or when the cue would exceed [maxCueMs].
List<TranscriptSpan> _cuesFromWords(
  List<SpeechWord> words, {
  int gapMs = 400,
  int maxCueMs = 4000,
}) {
  final cues = <TranscriptSpan>[];
  final buffer = <SpeechWord>[];
  void flush() {
    if (buffer.isEmpty) return;
    cues.add(
      TranscriptSpan(
        startMs: buffer.first.startMs,
        endMs: buffer.last.endMs,
        text: buffer.map((w) => w.text.trim()).join(' ').trim(),
      ),
    );
    buffer.clear();
  }

  for (final w in words) {
    if (buffer.isNotEmpty &&
        (w.startMs - buffer.last.endMs > gapMs ||
            w.endMs - buffer.first.startMs > maxCueMs)) {
      flush();
    }
    buffer.add(w);
  }
  flush();
  return cues;
}

void main() {
  final skip = _skipReason;
  group('Phase 10 real Arabic Whisper cues', skip: skip.isEmpty ? false : skip, () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('phase10_whisper_');
    });

    tearDown(() async {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    test(
      'camera cuts snap to real Arabic Whisper transcript cues',
      timeout: const Timeout(Duration(minutes: 20)),
      () async {
        print('WHISPER_BIN: $_whisperBin');
        print(
          'WHISPER_MODEL: $_whisperModel (${File(_whisperModel!).lengthSync()} bytes)',
        );
        final fileA = p.join(tempDir.path, 'clip_a.mp3');
        final fileB = p.join(tempDir.path, 'clip_b.mp3');
        await _download(_clipAUrl, fileA);
        await _download(_clipBUrl, fileB);
        print(
          'CLIPS: A(CC0 Common Voice)=${File(fileA).lengthSync()} B (CC0 Common Voice)=${File(fileB).lengthSync()} bytes',
        );
        final wavA = p.join(tempDir.path, 'a16k.wav');
        final wavB = p.join(tempDir.path, 'b16k.wav');
        for (final pair in [(fileA, wavA), (fileB, wavB)]) {
          await _run(_ffmpegBin, [
            '-y',
            '-hide_banner',
            '-loglevel',
            'error',
            '-i',
            pair.$1,
            '-vn',
            '-ac',
            '1',
            '-ar',
            '16000',
            '-c:a',
            'pcm_s16le',
            pair.$2,
          ]);
        }
        final durA = await _durationMs(wavA);
        final durB = await _durationMs(wavB);
        final master = p.join(tempDir.path, 'two_speakers.wav');
        await _run(_ffmpegBin, [
          '-y',
          '-hide_banner',
          '-loglevel',
          'error',
          '-i',
          wavA,
          '-i',
          wavB,
          '-filter_complex',
          '[0:a][1:a]concat=n=2:v=0:a=1[a]',
          '-map',
          '[a]',
          '-c:a',
          'pcm_s16le',
          master,
        ]);
        final masterMs = await _durationMs(master);
        print(
          'AUDIO: speakerA=0-$durA ms, speakerB=$durA-${durA + durB} ms, master=$masterMs ms',
        );

        // Real Whisper run on the joined audio.
        final engine = WhisperCppEngine(
          binaryPath: _whisperBin!,
          modelPath: _whisperModel!,
          outputDirectory: Directory(p.join(tempDir.path, 'whisper_out')),
        );
        final transcript = await engine.transcribe(
          audioPath: master,
          languageCode: 'ar',
        );
        final cues = _cuesFromWords(transcript.words);
        print(
          'WHISPER_WORDS: ${transcript.words.length}, text="${transcript.text}"',
        );
        print('WHISPER_CUES: ${cues.length}');
        for (final c in cues) {
          print('  CUE ${c.startMs}-${c.endMs} ms: "${c.text}"');
        }
        expect(
          transcript.words,
          isNotEmpty,
          reason: 'Whisper returned no words for the real Arabic audio',
        );
        expect(cues, isNotEmpty);
        expect(
          cues.any((c) => RegExp(r'[\u0600-\u06FF]').hasMatch(c.text)),
          isTrue,
          reason: 'the transcript should contain Arabic text',
        );
        expect(
          cues.map((c) => c.startMs).toSet().length,
          cues.length,
          reason: 'cue start times must be unique',
        );

        // Speaker turns from the real audio features, with the real cues.
        final service = CameraSwitchService();
        final segments = await service.detectSpeakers(
          master,
          ffmpegPath: _ffmpegBin,
          speakerCount: 2,
          minShotMs: 300,
          transcript: cues,
        );
        print(
          'SEGMENTS: ${segments.map((s) => 'spk${s.speakerId}@${s.startMs}-${s.endMs}').toList()}',
        );
        expect(
          segments.length,
          greaterThanOrEqualTo(2),
          reason: 'expected at least two speaker turns from two real speakers',
        );
        final speakers = segments.map((s) => s.speakerId).toSet();
        expect(speakers.length, greaterThanOrEqualTo(2));

        final cueStarts = cues.map((c) => c.startMs).toSet();
        for (final s in segments) {
          if (s.startMs == 0) continue;
          final delta = _nearestDelta(s.startMs, cueStarts);
          print(
            'SNAP segment start=${s.startMs} ms -> nearest cue start delta=$delta ms',
          );
          expect(
            cueStarts.contains(s.startMs),
            isTrue,
            reason: 'segment boundary ${s.startMs} ms must be a real cue start',
          );
        }

        final cuts = service.buildCutList(
          segments,
          speakerToCamera: const {0: 0, 1: 1},
          minShotMs: 300,
        );
        print(
          'CUTS: ${cuts.map((c) => 'cam${c.cameraIndex}@${c.startMs}-${c.endMs}').toList()}',
        );
        expect(cuts.length, greaterThanOrEqualTo(2));
        for (final cut in cuts) {
          if (cut.startMs == 0) continue;
          expect(
            cueStarts.contains(cut.startMs),
            isTrue,
            reason: 'cut boundary ${cut.startMs} ms must be a real cue start',
          );
        }
      },
    );
  });
}

int _nearestDelta(int value, Set<int> starts) {
  var best = 1 << 60;
  for (final s in starts) {
    final d = (s - value).abs();
    if (d < best) best = d;
  }
  return best;
}
