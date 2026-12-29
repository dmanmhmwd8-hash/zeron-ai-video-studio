import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/engines/export_engine.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_cpp_engine.dart';
import 'package:zeron_ai_video_studio/render/ffmpeg_export_engine.dart';

final String _ffmpegDir = Platform.environment['FFMPEG_DIR'] ?? String.fromEnvironment('FFMPEG_DIR', defaultValue: '/opt/freebuff/ffmpeg/bin');
final String _ffmpeg = p.join(_ffmpegDir, Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg');
final String _ffprobe = p.join(_ffmpegDir, Platform.isWindows ? 'ffprobe.exe' : 'ffprobe');
final bool _hasFfmpeg = File(_ffmpeg).existsSync() && File(_ffprobe).existsSync();

/// Real FFmpeg checks for Phase 5: audio extraction to 16 kHz mono WAV, and
/// subtitle burn-in through the `subtitles` filter with a generated `.ass`
/// file (karaoke highlight included), proven by comparing decoded frames.
void main() {
  group('real FFmpeg subtitle burn-in', skip: _hasFfmpeg ? false : 'ffmpeg/ffprobe not found in $_ffmpegDir', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('zeron_burnin_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    Future<void> run(String exe, List<String> args) async {
      final result = await Process.run(exe, args);
      if (result.exitCode != 0) {
        fail('$exe ${args.join(' ')} failed (${result.exitCode}): ${result.stderr}');
      }
    }

    test('ffmpeg extracts audio to a 16 kHz mono WAV with the whisper arguments', () async {
      final tone = p.join(tempDir.path, 'tone.m4a');
      await run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', 'sine=frequency=440:duration=2:sample_rate=44100',
        '-ac', '2', '-c:a', 'aac', tone,
      ]);
      final wav = p.join(tempDir.path, 'speech.wav');
      final args = whisperAudioExtractArgs(inputPath: tone, outputWavPath: wav, startMs: 0, durationMs: 2000);
      final runner = ProcessFfmpegRunner(ffmpegExecutable: _ffmpeg, ffprobeExecutable: _ffprobe);
      final result = await runner.start(args).result;
      expect(result.exitCode, 0, reason: result.logTail);
      final bytes = File(wav).readAsBytesSync();
      expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
      final data = ByteData.sublistView(bytes);
      final channels = data.getUint16(22, Endian.little);
      final sampleRate = data.getUint32(24, Endian.little);
      final bits = data.getUint16(34, Endian.little);
      expect(channels, 1);
      expect(sampleRate, 16000);
      expect(bits, 16);
      // 2 s of 16 kHz 16-bit mono PCM is about 64 kB plus the header.
      expect(bytes.length, greaterThan(60000));
    });

    test('karaoke subtitles are burned into the exported video and the highlight moves', () async {
      final source = p.join(tempDir.path, 'clip.mp4');
      await run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', 'color=c=0x14325A:s=640x360:r=25:d=3',
        '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-preset', 'ultrafast', source,
      ]);

      Project projectWithSubtitle({required bool withSubtitle}) {
        final base = Project.fromDraft(
          id: 'p_burn',
          draft: const ProjectDraft(
            name: 'Burn in',
            aspectRatio: AspectRatioSpec.landscape16x9,
            fps: 25,
            resolutionPreset: ResolutionPreset.p720,
          ),
          now: DateTime(2026, 1, 1),
        );
        final withClip = base.copyWith(
          mediaSources: [
            MediaSource(
              id: 'm_video',
              name: 'clip.mp4',
              type: MediaType.video,
              storageMode: MediaStorageMode.copy,
              relativePath: 'media/clip.mp4',
              sizeBytes: File(source).lengthSync(),
              importedAt: DateTime(2026, 1, 1),
              durationMs: 3000,
              width: 640,
              height: 360,
              fps: 25,
              hasAudio: false,
            ),
          ],
          tracks: const [
            TimelineTrack(
              id: 't_video',
              type: TrackType.video,
              name: 'Video',
              clips: [TimelineClip(id: 'c_video', sourceRef: 'm_video', timelineStartMs: 0, durationMs: 3000)],
            ),
          ],
        );
        if (!withSubtitle) return withClip;
        final withCues = writeSubtitleCues(withClip, [
          const SubtitleCue(
            id: 'sub_k',
            startMs: 200,
            endMs: 2600,
            text: 'Hello world',
            styleId: 'karaoke',
            words: [
              SubtitleWord(text: 'Hello', startMs: 200, endMs: 900),
              SubtitleWord(text: 'world', startMs: 1100, endMs: 1900),
            ],
          ),
        ]);
        return writeSubtitleStyle(withCues, 'karaoke', SubtitleStylePresets.karaoke.style.copyWith(fontSize: 48));
      }

      const settings = ExportSettings(
        container: ExportContainer.mp4,
        videoCodec: VideoCodec.h264,
        audioCodec: AudioCodec.aac,
        quality: ExportQuality.draft,
        width: 640,
        height: 360,
        fps: 25,
        includeAudio: false,
      );
      final runner = ProcessFfmpegRunner(ffmpegExecutable: _ffmpeg, ffprobeExecutable: _ffprobe);
      final scratch = Directory(p.join(tempDir.path, 'scratch'));
      final exports = Directory(p.join(tempDir.path, 'exports'));
      final engine = FfmpegExportEngine(
        runner: runner,
        scratchDirectory: scratch,
        exportDirectory: exports,
        pathFor: (projectId, media) => source,
      );

      Future<String> exportProject(Project project, String name) async {
        final output = p.join(tempDir.path, name);
        final job = await engine.start(ExportRequest(project: project, settings: settings, outputPath: output));
        final result = await engine.result(job.id);
        expect(await File(output).exists(), isTrue);
        expect(result.sizeBytes, greaterThan(1000));
        return output;
      }

      final plain = await exportProject(projectWithSubtitle(withSubtitle: false), 'plain.mp4');
      final burned = await exportProject(projectWithSubtitle(withSubtitle: true), 'burned.mp4');
      // The generated ASS file was written for the burn-in filter.
      final assFiles = scratch.listSync().whereType<File>().where((f) => f.path.endsWith('.ass')).toList();
      expect(assFiles.length, 1);
      final ass = assFiles.single.readAsStringSync();
      expect(ass, contains('{\\k70}Hello {\\k20}{\\k80}world {\\k70}'));
      expect(ass, contains('Style: S_karaoke,'));

      Future<Uint8List> frameAt(String video, double seconds) async {
        final result = await Process.run(
          _ffmpeg,
          ['-hide_banner', '-loglevel', 'error', '-ss', seconds.toString(), '-i', video, '-frames:v', '1', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-'],
          stdoutEncoding: null,
        );
        expect(result.exitCode, 0, reason: '${result.stderr}');
        final bytes = result.stdout as List<int>;
        expect(bytes.length, 640 * 360 * 3, reason: 'one raw RGB frame expected');
        return Uint8List.fromList(bytes);
      }

      int diffPixels(Uint8List a, Uint8List b, {int threshold = 24}) {
        var count = 0;
        for (var i = 0; i + 2 < a.length; i += 3) {
          final dr = (a[i] - b[i]).abs();
          final dg = (a[i + 1] - b[i + 1]).abs();
          final db = (a[i + 2] - b[i + 2]).abs();
          if (dr + dg + db > threshold) count++;
        }
        return count;
      }

      /// Pixels that look like the karaoke highlight colour (#FFD400: strong
      /// red and green, weak blue).
      int highlightPixels(Uint8List frame) {
        var count = 0;
        for (var i = 0; i + 2 < frame.length; i += 3) {
          final r = frame[i];
          final g = frame[i + 1];
          final b = frame[i + 2];
          if (r > 180 && g > 140 && b < 120 && r - b > 100) count++;
        }
        return count;
      }

      final plainEarly = await frameAt(plain, 0.4);
      final plainLate = await frameAt(plain, 1.4);
      final burnedEarly = await frameAt(burned, 0.4);
      final burnedLate = await frameAt(burned, 1.4);

      // The source is a flat colour, so the control frames are identical.
      expect(diffPixels(plainEarly, plainLate), 0);
      // Burned frames have text where the control has only the flat colour.
      final textEarly = diffPixels(burnedEarly, plainEarly);
      final textLate = diffPixels(burnedLate, plainLate);
      expect(textEarly, greaterThan(500), reason: 'burned frame at 0.4 s must show the subtitle');
      expect(textLate, greaterThan(500), reason: 'burned frame at 1.4 s must show the subtitle');
      // The highlight is visible at both times and moves as the words pass.
      expect(highlightPixels(burnedEarly), greaterThan(150));
      expect(highlightPixels(burnedLate), greaterThan(150));
      expect(diffPixels(burnedEarly, burnedLate, threshold: 12), greaterThan(150), reason: 'karaoke highlight moved');
      // The control frames did not change, so the change comes from the ASS karaoke timing.
      expect(highlightsDifferOnlyBecauseOfText(plainEarly, plainLate), isFalse);
    });
  });
}

/// The control frames are identical, so any difference between them would
/// come from noise, not from subtitles.
bool highlightsDifferOnlyBecauseOfText(Uint8List a, Uint8List b) {
  if (a.length != b.length) return true;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return true;
  }
  return false;
}
