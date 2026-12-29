import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/default_subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_transcription_service.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_cpp_engine.dart';

/// Real, optional checks against a locally installed whisper.cpp binary and a
/// ggml model. Nothing here downloads or bundles anything; the paths come
/// from the environment and the whole group is skipped when they are absent:
///
///   WHISPER_BIN=/path/to/whisper-cli
///   WHISPER_MODEL=/path/to/ggml-tiny.bin
///   WHISPER_WAV=/path/to/speech.wav   (16 kHz mono, e.g. whisper.cpp samples/jfk.wav)
///   FFMPEG_DIR=/path/to/ffmpeg/bin    (optional, for the extraction step)
final String? _whisperBin = Platform.environment['WHISPER_BIN'];
final String? _whisperModel = Platform.environment['WHISPER_MODEL'];
final String? _sampleWav = Platform.environment['WHISPER_WAV'];
final bool _hasWhisper =
    _whisperBin != null && _whisperModel != null && _sampleWav != null && File(_whisperBin!).existsSync() && File(_whisperModel!).existsSync() && File(_sampleWav!).existsSync();
final String _ffmpegDir = Platform.environment['FFMPEG_DIR'] ?? String.fromEnvironment('FFMPEG_DIR', defaultValue: '/opt/freebuff/ffmpeg/bin');
final String _ffmpeg = p.join(_ffmpegDir, Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg');
final String _ffprobe = p.join(_ffmpegDir, Platform.isWindows ? 'ffprobe.exe' : 'ffprobe');
final bool _hasFfmpeg = File(_ffmpeg).existsSync() && File(_ffprobe).existsSync();

void main() {
  group('real local Whisper (whisper.cpp) with FFmpeg', skip: !_hasWhisper
      ? 'WHISPER_BIN, WHISPER_MODEL or WHISPER_WAV is not set to an existing file'
      : (_hasFfmpeg ? false : 'ffmpeg/ffprobe not found in $_ffmpegDir'), () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('zeron_real_whisper_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('transcribes real speech into timed words and cues', () async {
      final engine = WhisperCppEngine(binaryPath: _whisperBin!, modelPath: _whisperModel!, outputDirectory: tempDir);
      final status = await engine.status();
      expect(status.state, SpeechEngineState.ready);
      expect(status.ready, isTrue);

      final progress = <double>[];
      final transcript = await engine.transcribe(audioPath: _sampleWav!, languageCode: 'en', onProgress: progress.add);
      expect(progress, isNotEmpty);
      expect(transcript.words.length, greaterThan(10), reason: 'word-level timing expected');
      final fullText = transcript.words.map((w) => w.text).join(' ').toLowerCase();
      expect(fullText, contains('ask'));
      expect(fullText, contains('country'));
      // No whisper special tokens leak into the words.
      for (final word in transcript.words) {
        expect(word.text, isNot(contains('[_')));
        expect(word.startMs, lessThanOrEqualTo(word.endMs));
        expect(word.text.trim(), isNotEmpty);
      }
      for (var i = 1; i < transcript.words.length; i++) {
        expect(transcript.words[i].startMs, greaterThanOrEqualTo(transcript.words[i - 1].startMs));
      }
      // Word timings span roughly the 11 s sample.
      expect(transcript.words.last.endMs, greaterThan(8000));
      expect(transcript.words.first.startMs, lessThan(1000));

      var n = 0;
      final cues = groupWordsIntoCues(transcript.words, newId: () => 'c${++n}');
      expect(cues, isNotEmpty);
      expect(cues.map((c) => c.text).join(' ').toLowerCase(), contains('country'));
      expect(cues.every((c) => c.endMs > c.startMs), isTrue);
    });

    test('full pipeline: FFmpeg extracts audio from a real media file and Whisper transcribes it', () async {
      final m4a = p.join(tempDir.path, 'speech.m4a');
      final convert = await Process.run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-i', _sampleWav!,
        '-ac', '2', '-ar', '44100', '-c:a', 'aac', m4a,
      ]);
      expect(convert.exitCode, 0, reason: '${convert.stderr}');
      final output = p.join(tempDir.path, 'out.wav');
      final extract = await Process.run(_ffmpeg, whisperAudioExtractArgs(inputPath: m4a, outputWavPath: output, startMs: 0, durationMs: 11000));
      expect(extract.exitCode, 0, reason: '${extract.stderr}');
      final wavBytes = File(output).readAsBytesSync();
      expect(String.fromCharCodes(wavBytes.sublist(0, 4)), 'RIFF');

      final speech = WhisperCppEngine(binaryPath: _whisperBin!, modelPath: _whisperModel!, outputDirectory: tempDir);
      final runner = ProcessFfmpegRunner(ffmpegExecutable: _ffmpeg, ffprobeExecutable: _ffprobe);
      final service = SubtitleTranscriptionService(
        runner: runner,
        scratchDirectory: tempDir,
        speech: speech,
        subtitles: DefaultSubtitleEngine(),
      );
      final cues = await service.transcribeMedia(filePath: m4a, timelineStartMs: 2000, languageCode: 'en');
      final text = cues.map((c) => c.text).join(' ').toLowerCase();
      expect(text, contains('ask'));
      expect(text, contains('country'));
      expect(cues.first.startMs, greaterThanOrEqualTo(2000));
      expect(cues.every((c) => c.words.isNotEmpty), isTrue);
    });
  });
}
