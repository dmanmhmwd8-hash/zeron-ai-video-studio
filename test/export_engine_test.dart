import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/export_engine.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/render/export_presets.dart';
import 'package:zeron_ai_video_studio/render/ffmpeg_export_engine.dart';

final String _ffmpegDir = Platform.environment['FFMPEG_DIR'] ?? String.fromEnvironment('FFMPEG_DIR', defaultValue: '/opt/freebuff/ffmpeg/bin');
final String _ffmpeg = p.join(_ffmpegDir, Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg');
final String _ffprobe = p.join(_ffmpegDir, Platform.isWindows ? 'ffprobe.exe' : 'ffprobe');
final bool _hasFfmpeg = File(_ffmpeg).existsSync() && File(_ffprobe).existsSync();

Future<void> _run(String exe, List<String> args) async {
  final result = await Process.run(exe, args);
  if (result.exitCode != 0) {
    fail('$exe failed (${result.exitCode}): ${result.stderr}');
  }
}

class _Media {
  _Media(this.dir);
  final Directory dir;
  String get clipA => p.join(dir.path, 'clipA.mp4');
  String get clipB => p.join(dir.path, 'clipB.mp4');
  String get tone => p.join(dir.path, 'tone.m4a');
  String get image => p.join(dir.path, 'image.jpg');
  Future<void> generate() async {
    await dir.create(recursive: true);
    await _run(_ffmpeg, ['-y', '-hide_banner', '-loglevel', 'error', '-f', 'lavfi', '-i', 'testsrc2=size=320x180:rate=30:duration=2', '-f', 'lavfi', '-i', 'sine=frequency=440:duration=2', '-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-shortest', clipA]);
    await _run(_ffmpeg, ['-y', '-hide_banner', '-loglevel', 'error', '-f', 'lavfi', '-i', 'smptebars=size=320x180:rate=30:duration=2', '-f', 'lavfi', '-i', 'sine=frequency=660:duration=2', '-c:v', 'libx264', '-preset', 'ultrafast', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-shortest', clipB]);
    await _run(_ffmpeg, ['-y', '-hide_banner', '-loglevel', 'error', '-f', 'lavfi', '-i', 'sine=frequency=330:duration=3', '-c:a', 'aac', tone]);
    await _run(_ffmpeg, ['-y', '-hide_banner', '-loglevel', 'error', '-f', 'lavfi', '-i', 'color=c=red:size=320x180:duration=1', '-frames:v', '1', image]);
  }
}

Map<String, dynamic> _probeSync(String path) {
  final result = Process.runSync(_ffprobe, ['-v', 'error', '-show_entries', 'format=duration:stream=codec_type,codec_name,width,height,r_frame_rate', '-of', 'json', path]);
  if (result.exitCode != 0) fail('ffprobe failed: ${result.stderr}');
  return jsonDecode(result.stdout as String) as Map<String, dynamic>;
}

Project _demoProject(_Media media, {double audioSpeed = 2.0, int durationMs = 2000, int audioDuration = 3000}) {
  final now = DateTime(2026, 1, 1);
  final base = Project.fromDraft(id: 'p_export', draft: const ProjectDraft(name: 'Export Demo', aspectRatio: AspectRatioSpec.landscape16x9, fps: 30, resolutionPreset: ResolutionPreset.p720), now: now);
  final sources = [
    MediaSource(id: 'mA', name: 'clipA.mp4', type: MediaType.video, storageMode: MediaStorageMode.copy, relativePath: 'media/clipA.mp4', sizeBytes: 1000, importedAt: now, durationMs: durationMs, width: 320, height: 180, fps: 30, hasAudio: true),
    MediaSource(id: 'mB', name: 'clipB.mp4', type: MediaType.video, storageMode: MediaStorageMode.copy, relativePath: 'media/clipB.mp4', sizeBytes: 1000, importedAt: now, durationMs: durationMs, width: 320, height: 180, fps: 30, hasAudio: true),
    MediaSource(id: 'mImg', name: 'image.jpg', type: MediaType.image, storageMode: MediaStorageMode.copy, relativePath: 'media/image.jpg', sizeBytes: 500, importedAt: now, width: 320, height: 180),
    MediaSource(id: 'mAudio', name: 'tone.m4a', type: MediaType.audio, storageMode: MediaStorageMode.copy, relativePath: 'media/tone.m4a', sizeBytes: 800, importedAt: now, durationMs: audioDuration, hasAudio: true),
  ];
  final tracks = [
    TimelineTrack(id: 't_video', type: TrackType.video, name: 'Video 1', clips: [TimelineClip(id: 'cA', sourceRef: 'mA', timelineStartMs: 0, durationMs: 2000, color: const ColorAdjustments(exposure: 0.2, contrast: 0.1, saturation: 0.2, temperature: 0.3, sharpen: 0.2, vignette: 0.2), keyframes: const [Keyframe(id: 'k1', timeMs: 0, property: 'opacity', value: 1.0), Keyframe(id: 'k2', timeMs: 1000, property: 'opacity', value: 0.7, interpolation: KeyframeInterpolation.easeInOut), Keyframe(id: 'k3', timeMs: 2000, property: 'opacity', value: 1.0)]), TimelineClip(id: 'cB', sourceRef: 'mB', timelineStartMs: 2000, durationMs: 2000, transform: const ClipTransform(positionX: 0.1, scaleX: 0.8, scaleY: 0.8))], transitions: const [TransitionInstance(id: 'tr1', transitionType: 'crossDissolve', fromClipId: 'cA', toClipId: 'cB', durationMs: 400)]),
    TimelineTrack(id: 't_image', type: TrackType.image, name: 'Image 1', clips: const [TimelineClip(id: 'cImg', sourceRef: 'mImg', timelineStartMs: 1000, durationMs: 1500, opacity: 0.8, transform: ClipTransform(scaleX: 0.5, scaleY: 0.5, positionX: 0.3, positionY: -0.2))]),
    TimelineTrack(id: 't_text', type: TrackType.text, name: 'Text 1', clips: const [TimelineClip(id: 'cText', label: 'Hello', timelineStartMs: 100, durationMs: 1500, extensions: {'text': 'Hello World'}, textStyle: TextStyleSpec())]),
    TimelineTrack(id: 't_audio', type: TrackType.audio, name: 'Audio 1', clips: [TimelineClip(id: 'cAudio', sourceRef: 'mAudio', timelineStartMs: 500, durationMs: audioDuration, speed: audioSpeed, volume: 0.6, extensions: const {'pitchMode': 'preserve'})]),
  ];
  return base.copyWith(mediaSources: sources, tracks: tracks);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('export codec matrix validation', () {
    const ok = ExportSettings(width: 640, height: 360, fps: 30);
    expect(validateExportSettings(ok), isEmpty);
    expect(exportSupportFor(ok).videoEncoder, 'libx264');
    expect(validateExportSettings(ok.copyWith(videoCodec: VideoCodec.hevc)), isEmpty);
    expect(validateExportSettings(ok.copyWith(container: ExportContainer.webm, videoCodec: VideoCodec.vp9, audioCodec: AudioCodec.opus)), isEmpty);
    expect(validateExportSettings(ok.copyWith(videoCodec: VideoCodec.vp9)), contains('unsupported_codec'));
    expect(validateExportSettings(ok.copyWith(videoCodec: VideoCodec.av1)), contains('unsupported_codec'));
    expect(validateExportSettings(ok.copyWith(container: ExportContainer.mov)), contains('unsupported_codec'));
    expect(validateExportSettings(ok.copyWith(width: 641)), contains('invalid_dimensions'));
    expect(validateExportSettings(ok.copyWith(fps: 31)), contains('invalid_fps'));
    expect(validateExportSettings(ok.copyWith(videoBitrateKbps: 10)), contains('invalid_video_bitrate'));
    expect(ok.copyWith(fps: 60).fps, 60);
  });
  test('resolution presets cover every aspect ratio with even sides', () {
    for (final ratio in const [AspectRatioSpec.landscape16x9, AspectRatioSpec.portrait9x16, AspectRatioSpec.square1x1, AspectRatioSpec.portrait4x5, AspectRatioSpec.cinema21x9]) {
      for (final edge in exportLongEdges) {
        final dims = exportDimensionsFor(ratio, edge);
        expect(dims.width.isEven, isTrue, reason: '${ratio.width}:${ratio.height} @ $edge');
        expect(dims.height.isEven, isTrue, reason: '${ratio.width}:${ratio.height} @ $edge');
        expect(dims.width >= dims.height, ratio.width >= ratio.height);
        expect(dims.width > dims.height ? dims.width : dims.height, edge);
      }
    }
  });
  group('real FFmpeg export', skip: _hasFfmpeg ? false : 'ffmpeg/ffprobe not found in $_ffmpegDir', () {
    late Directory tmp;
    late _Media media;
    setUpAll(() async { tmp = await Directory.systemTemp.createTemp('zeron_export_test_'); media = _Media(Directory(p.join(tmp.path, 'media'))); await media.generate(); });
    tearDownAll(() async { if (await tmp.exists()) await tmp.delete(recursive: true); });
    FfmpegExportEngine engineFor(String name) {
      final runner = ProcessFfmpegRunner(ffmpegExecutable: _ffmpeg, ffprobeExecutable: _ffprobe);
      return FfmpegExportEngine(runner: runner, scratchDirectory: Directory(p.join(tmp.path, 'scratch_$name')), exportDirectory: Directory(p.join(tmp.path, 'out_$name')), pathFor: (projectId, source) => switch (source.id) { 'mA' => media.clipA, 'mB' => media.clipB, 'mImg' => media.image, 'mAudio' => media.tone, _ => null });
    }
    test('renders video + transition + image + text + colour + keyframes + mixed audio to a real MP4', () async { final engine = engineFor('mp4'); final project = _demoProject(media); const settings = ExportSettings(width: 640, height: 360, fps: 30, quality: ExportQuality.standard, includeAudio: true); final job = await engine.start(ExportRequest(project: project, settings: settings, outputPath: p.join(tmp.path, 'out_mp4', 'demo.mp4'))); final events = <EngineJobProgress>[]; final sub = engine.progress(job.id).listen(events.add); final result = await engine.result(job.id).timeout(const Duration(seconds: 120)); await sub.cancel(); final file = File(result.outputPath); expect(file.existsSync(), isTrue); expect(await file.length(), result.sizeBytes); expect(result.sizeBytes, greaterThan(2000)); expect(File('${result.outputPath}.part').existsSync(), isFalse); expect(result.durationMs, 4000); expect(events.any((e) => e.state == EngineJobState.completed && e.fraction == 1), isTrue); expect(engine.warningsFor(job.id).any((w) => w.contains('Highlights')), isFalse); final probe = _probeSync(result.outputPath); final format = probe['format'] as Map<String, dynamic>; final streams = (probe['streams'] as List).cast<Map<String, dynamic>>(); final duration = double.parse(format['duration'] as String); expect(duration, closeTo(4.0, 0.35)); final video = streams.firstWhere((s) => s['codec_type'] == 'video'); expect(video['codec_name'], 'h264'); expect(video['width'], 640); expect(video['height'], 360); final audio = streams.firstWhere((s) => s['codec_type'] == 'audio'); expect(audio['codec_name'], 'aac'); }, timeout: const Timeout(Duration(minutes: 3)));
    test('HEVC in MP4 and VP9/Opus in WebM really encode', () async { final project = _demoProject(media, durationMs: 1500, audioDuration: 1500); final hevcEngine = engineFor('hevc'); final hevcSettings = const ExportSettings(width: 480, height: 270, fps: 24, quality: ExportQuality.draft, container: ExportContainer.mp4, videoCodec: VideoCodec.hevc, audioCodec: AudioCodec.aac); final hevcJob = await hevcEngine.start(ExportRequest(project: project, settings: hevcSettings, outputPath: p.join(tmp.path, 'out_hevc', 'demo.mp4'))); final hevcResult = await hevcEngine.result(hevcJob.id).timeout(const Duration(seconds: 120)); final hevcProbe = _probeSync(hevcResult.outputPath); final hevcStreams = (hevcProbe['streams'] as List).cast<Map<String, dynamic>>(); expect(hevcStreams.firstWhere((s) => s['codec_type'] == 'video')['codec_name'], 'hevc'); expect(hevcStreams.firstWhere((s) => s['codec_type'] == 'audio')['codec_name'], 'aac'); expect(hevcStreams.firstWhere((s) => s['codec_type'] == 'video')['width'], 480); final vp9Engine = engineFor('vp9'); final vp9Settings = const ExportSettings(width: 480, height: 270, fps: 24, quality: ExportQuality.draft, container: ExportContainer.webm, videoCodec: VideoCodec.vp9, audioCodec: AudioCodec.opus); final vp9Job = await vp9Engine.start(ExportRequest(project: project, settings: vp9Settings, outputPath: p.join(tmp.path, 'out_vp9', 'demo.webm'))); final vp9Result = await vp9Engine.result(vp9Job.id).timeout(const Duration(seconds: 120)); final vp9Probe = _probeSync(vp9Result.outputPath); final vp9Streams = (vp9Probe['streams'] as List).cast<Map<String, dynamic>>(); expect(vp9Streams.firstWhere((s) => s['codec_type'] == 'video')['codec_name'], 'vp9'); expect(vp9Streams.firstWhere((s) => s['codec_type'] == 'audio')['codec_name'], 'opus'); expect(File(vp9Result.outputPath).lengthSync(), greaterThan(1000)); }, timeout: const Timeout(Duration(minutes: 4)));
    test('an export with no audible clips has no audio stream', () async { final engine = engineFor('silent'); final base = _demoProject(media); final project = base.copyWith(tracks: [for (final t in base.tracks) if (t.type == TrackType.video) t.copyWith(clips: [for (final c in t.clips) c.copyWith(volume: 0.0)]) else if (t.id != 't_audio') t]); final job = await engine.start(ExportRequest(project: project, settings: const ExportSettings(width: 320, height: 180, fps: 24, quality: ExportQuality.draft), outputPath: p.join(tmp.path, 'out_silent', 'silent.mp4'))); final result = await engine.result(job.id).timeout(const Duration(seconds: 120)); final probe = _probeSync(result.outputPath); final streams = (probe['streams'] as List).cast<Map<String, dynamic>>(); expect(streams.where((s) => s['codec_type'] == 'audio'), isEmpty); expect(streams.where((s) => s['codec_type'] == 'video'), hasLength(1)); }, timeout: const Timeout(Duration(minutes: 3)));
    test('invalid requests fail before FFmpeg runs', () async { final engine = engineFor('invalid'); final project = _demoProject(media); final base = Project.fromDraft(id: 'p_empty', draft: const ProjectDraft(name: 'Empty', aspectRatio: AspectRatioSpec.landscape16x9, fps: 30, resolutionPreset: ResolutionPreset.p720), now: DateTime(2026, 1, 1)); await expectLater(engine.start(ExportRequest(project: base, settings: const ExportSettings(width: 640, height: 360, fps: 30))), throwsA(isA<EngineException>().having((e) => e.code, 'code', 'empty_timeline'))); await expectLater(engine.start(ExportRequest(project: project, settings: const ExportSettings(width: 640, height: 360, fps: 30, videoCodec: VideoCodec.av1))), throwsA(isA<EngineException>().having((e) => e.code, 'code', 'unsupported_export'))); });
    test('cancelling a running export stops FFmpeg and leaves no output file', () async { final engine = engineFor('cancel'); final project = _demoProject(media); final outPath = p.join(tmp.path, 'out_cancel', 'cancel.mp4'); final job = await engine.start(ExportRequest(project: project, settings: const ExportSettings(width: 1920, height: 1080, fps: 60, quality: ExportQuality.maximum), outputPath: outPath)); await Future<void>.delayed(const Duration(milliseconds: 600)); await engine.cancel(job.id); await expectLater(engine.result(job.id).timeout(const Duration(seconds: 60)), throwsA(isA<EngineException>().having((e) => e.code, 'code', 'cancelled'))); expect(File(outPath).existsSync(), isFalse); expect(File('$outPath.part').existsSync(), isFalse); }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
