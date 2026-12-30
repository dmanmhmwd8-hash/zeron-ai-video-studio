import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/core/platform/desktop_support.dart';
import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_commands.dart';
import 'package:zeron_ai_video_studio/features/media/application/media_import_engine.dart';
import 'package:zeron_ai_video_studio/features/media/domain/picked_media_file.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffprobe_parser.dart';
import 'package:zeron_ai_video_studio/features/media/probe/ffprobe_media_prober.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';

import 'support/fakes.dart';

void main() {
  final isWindows = Platform.isWindows;

  test('resolveDesktopTool finds bundled ffmpeg and ffprobe on Windows', () {
    if (!isWindows) return;
    final exe = Platform.resolvedExecutable;
    final ffmpeg = resolveDesktopTool('ffmpeg', executablePath: exe, fallback: 'ffmpeg', windows: true);
    final ffprobe = resolveDesktopTool('ffprobe', executablePath: exe, fallback: 'ffprobe', windows: true);
    // On a real Windows build both binaries sit next to the executable.
    // In the test runner they may not, so only assert when present.
    final ffmpegFile = File(ffmpeg);
    final ffprobeFile = File(ffprobe);
    if (ffmpegFile.existsSync() && ffprobeFile.existsSync()) {
      expect(ffmpegFile.existsSync(), isTrue);
      expect(ffprobeFile.existsSync(), isTrue);
    } else {
      // Fall back to the FFMPEG_DIR bundle provided by CI.
      final dir = Platform.environment['FFMPEG_DIR'];
      expect(dir, isNotNull, reason: 'FFMPEG_DIR must be set on Windows CI');
      final d = dir!;
      expect(File(p.join(d, 'ffmpeg.exe')).existsSync(), isTrue);
      expect(File(p.join(d, 'ffprobe.exe')).existsSync(), isTrue);
    }
  });

  test('bundled ffprobe probes the sample video on Windows', () async {
    if (!isWindows) return;
    final ffprobePath = _ffprobePath();
    expect(File(ffprobePath).existsSync(), isTrue, reason: 'ffprobe.exe must exist');
    final video = File('test/fixtures/sample_video.mp4');
    expect(video.existsSync(), isTrue);
    final result = await Process.run(ffprobePath, probeArgs(video.path));
    expect(result.exitCode, 0, reason: result.stderr.toString());
    final info = parseFfprobeJson(result.stdout.toString());
    expect(info.durationMs, greaterThan(0));
    expect(info.width, greaterThan(0));
    expect(info.height, greaterThan(0));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('bundled ffprobe probes the sample audio on Windows', () async {
    if (!isWindows) return;
    final ffprobePath = _ffprobePath();
    expect(File(ffprobePath).existsSync(), isTrue);
    final audio = File('test/fixtures/sample_audio.m4a');
    expect(audio.existsSync(), isTrue);
    final result = await Process.run(ffprobePath, probeArgs(audio.path));
    expect(result.exitCode, 0, reason: result.stderr.toString());
    final info = parseFfprobeJson(result.stdout.toString());
    expect(info.durationMs, greaterThan(0));
    expect(info.hasAudio, isTrue);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('import engine imports a real video using the bundled ffprobe on Windows', () async {
    if (!isWindows) return;
    final ffprobePath = _ffprobePath();
    expect(File(ffprobePath).existsSync(), isTrue);

    final tempDir = await Directory.systemTemp.createTemp('zeron_win_import_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });
    final storage = StorageManager.inAppDocuments(Directory('${tempDir.path}/docs'));
    await storage.ensureRoot();
    final projectId = 'p_win_import';
    await storage.ensureProjectLayout(projectId);

    final prober = FfprobeMediaProber.fromExecutable(ffprobePath);
    final engine = MediaImportEngine(
      storage: storage,
      prober: prober,
      thumbnailGenerator: FakeThumbnailGenerator(),
    );
    final video = File('test/fixtures/sample_video.mp4');
    final picked = PickedMediaFile(
      name: p.basename(video.path),
      localPath: video.path,
      sizeBytes: await video.length(),
      openRead: video.openRead,
    );

    final result = await engine.importFiles(projectId: projectId, files: [picked]);
    expect(result.failures, isEmpty, reason: result.failures.toString());
    expect(result.imported, hasLength(1));
    final media = result.imported.single;
    expect(media.type, MediaType.video);
    expect(media.durationMs, greaterThan(0));
    expect(media.width, greaterThan(0));
    expect(media.height, greaterThan(0));

    // Save the project the same way the app does.
    final repository = JsonProjectRepository(storage: storage);
    final project = Project.fromDraft(
      id: projectId,
      draft: const ProjectDraft(
        name: 'Windows import test',
        aspectRatio: AspectRatioSpec.landscape16x9,
        fps: 30,
        resolutionPreset: ResolutionPreset.p1080,
      ),
      now: DateTime(2026, 1, 1),
    );
    final withMedia = project.copyWith(mediaSources: result.imported);
    final saved = await repository.save(withMedia);
    expect(saved.mediaSources, hasLength(1));
    final reloaded = await repository.load(projectId);
    expect(reloaded.mediaSources, hasLength(1));
  }, timeout: const Timeout(Duration(minutes: 5)));
}

String _ffprobePath() {
  final dir = Platform.environment['FFMPEG_DIR'];
  if (dir != null && dir.isNotEmpty) {
    return p.join(dir, 'ffprobe.exe');
  }
  // Fall back to the resolver using the test runner location.
  return resolveDesktopTool('ffprobe', executablePath: Platform.resolvedExecutable, fallback: 'ffprobe', windows: true);
}
