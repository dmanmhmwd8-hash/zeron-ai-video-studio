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
import 'package:zeron_ai_video_studio/render/ffmpeg_export_engine.dart';

final String _ffmpegDir = Platform.environment['FFMPEG_DIR'] ?? String.fromEnvironment('FFMPEG_DIR', defaultValue: '/opt/freebuff/ffmpeg/bin');
final String _ffmpeg = p.join(_ffmpegDir, Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg');
final String _ffprobe = p.join(_ffmpegDir, Platform.isWindows ? 'ffprobe.exe' : 'ffprobe');
final bool _hasFfmpeg = File(_ffmpeg).existsSync() && File(_ffprobe).existsSync();

/// Phase 8: burn Arabic titles with real FFmpeg and an Arabic-shaped font.
void main() {
  group('Phase 8 Arabic burn-in', skip: _hasFfmpeg ? false : 'ffmpeg/ffprobe not found in $_ffmpegDir', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('zeron_phase8_arabic_');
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

    test('Arabic subtitle text is burned into the exported video', () async {
      final source = p.join(tempDir.path, 'clip.mp4');
      await run(_ffmpeg, [
        '-y', '-hide_banner', '-loglevel', 'error',
        '-f', 'lavfi', '-i', 'color=c=0x14325A:s=640x360:r=25:d=3',
        '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-preset', 'ultrafast', source,
      ]);

      Project projectWithSubtitle({required bool withSubtitle}) {
        final base = Project.fromDraft(
          id: 'p_burn_ar',
          draft: const ProjectDraft(
            name: 'Arabic burn',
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
            id: 'sub_ar',
            startMs: 200,
            endMs: 2600,
            text: 'مرحبا بالعالم',
            styleId: 'standard',
          ),
        ]);
        return writeSubtitleStyle(withCues, 'standard', SubtitleStylePresets.standard.style.copyWith(fontSize: 48));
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
      expect(ass, contains('مرحبا بالعالم'));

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

      final plainFrame = await frameAt(plain, 1.0);
      final burnedFrame = await frameAt(burned, 1.0);

      // Burned frame must differ from the plain frame (Arabic text was rendered).
      final diff = diffPixels(burnedFrame, plainFrame);
      expect(diff, greaterThan(500), reason: 'Arabic subtitle must change the burned frame, got $diff pixels');
    });
  });
}
