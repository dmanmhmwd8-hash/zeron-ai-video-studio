// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/features/camera_switch/application/camera_switch_service.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

final String _ffmpegDir =
    Platform.environment['FFMPEG_DIR'] ?? '/opt/freebuff/ffmpeg/bin';
final String _ffmpegBin = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
final String _ffprobeBin = Platform.isWindows ? 'ffprobe.exe' : 'ffprobe';
final String _ffmpegPath = '$_ffmpegDir/$_ffmpegBin';
final String _ffprobePath = '$_ffmpegDir/$_ffprobeBin';

/// Known speaker change of the generated clips, in milliseconds.
const int _speakerChangeMs = 2000;
const int _speakerChangeToleranceMs = 300;

Future<void> _run(List<String> args) async {
  final result = await Process.run(_ffmpegPath, args);
  if (result.exitCode != 0) {
    throw StateError('ffmpeg failed (${result.exitCode}): ${result.stderr}');
  }
}

/// Two different voices (440 Hz then 880 Hz) sharing one timeline.
Future<String> _makeTwoVoiceWav(Directory dir) async {
  final out = p.join(dir.path, 'voices.wav');
  await _run([
    '-y',
    '-hide_banner',
    '-loglevel',
    'error',
    '-f',
    'lavfi',
    '-i',
    'sine=frequency=440:duration=2',
    '-f',
    'lavfi',
    '-i',
    'sine=frequency=880:duration=2',
    '-filter_complex',
    '[0:a][1:a]concat=n=2:v=0:a=1[a]',
    '-map',
    '[a]',
    '-c:a',
    'pcm_s16le',
    out,
  ]);
  return out;
}

Future<String> _makeCamera(
  Directory dir,
  String name,
  String color,
  String audioPath,
) async {
  final out = p.join(dir.path, name);
  await _run([
    '-y',
    '-hide_banner',
    '-loglevel',
    'error',
    '-f',
    'lavfi',
    '-i',
    'color=c=$color:s=320x240:r=25:d=4',
    '-i',
    audioPath,
    '-shortest',
    '-c:v',
    'libx264',
    '-preset',
    'veryfast',
    '-pix_fmt',
    'yuv420p',
    '-c:a',
    'aac',
    '-b:a',
    '128k',
    out,
  ]);
  return out;
}

Future<(int, int)> _probeVideoWh(String path) async {
  final probe = await Process.run(_ffprobePath, [
    '-v',
    'error',
    '-select_streams',
    'v:0',
    '-show_entries',
    'stream=width,height',
    '-of',
    'csv=s=x:p=0',
    path,
  ]);
  final parts = probe.stdout.toString().trim().split('x');
  if (parts.length != 2) {
    throw StateError('ffprobe video failed: ${probe.stderr}');
  }
  return (int.parse(parts[0]), int.parse(parts[1]));
}

Future<int> _probeAudioStreams(String path) async {
  final probe = await Process.run(_ffprobePath, [
    '-v',
    'error',
    '-select_streams',
    'a',
    '-show_entries',
    'stream=index',
    '-of',
    'csv=p=0',
    path,
  ]);
  return probe.stdout
      .toString()
      .trim()
      .split(RegExp(r'\r?\n'))
      .where((line) => line.trim().isNotEmpty)
      .length;
}

Future<int> _probeDurationMs(String path) async {
  final dur = await Process.run(_ffprobePath, [
    '-v',
    'error',
    '-show_entries',
    'format=duration',
    '-of',
    'default=noprint_wrappers=1:nokey=1',
    path,
  ]);
  return ((double.tryParse(dur.stdout.toString().trim()) ?? 0) * 1000).round();
}

/// Average RGB of the frame at [timeMs], decoded with FFmpeg.
Future<(int, int, int)> _averageColorAt(String path, int timeMs) async {
  final result = await Process.run(
    _ffmpegPath,
    [
      '-hide_banner',
      '-loglevel',
      'error',
      '-i',
      path,
      '-ss',
      (timeMs / 1000).toStringAsFixed(3),
      '-frames:v',
      '1',
      '-vf',
      'scale=1:1',
      '-f',
      'rawvideo',
      '-pix_fmt',
      'rgb24',
      '-',
    ],
    stdoutEncoding: null,
  );
  final bytes = result.stdout as List<int>;
  if (result.exitCode != 0 || bytes.length < 3) {
    throw StateError(
      'color probe failed (${result.exitCode}, ${bytes.length} bytes): ${result.stderr}',
    );
  }
  return (bytes[0], bytes[1], bytes[2]);
}

Future<int> _probeStderrExit(String path, String label) async {
  final decode = await Process.run(_ffmpegPath, [
    '-v',
    'error',
    '-i',
    path,
    '-f',
    'null',
    '-',
  ]);
  print(
    'MEASURED $label decode: exitCode=${decode.exitCode}, '
    'stderr="${decode.stderr.toString().trim()}"',
  );
  return decode.exitCode;
}

String _sha256(File file) => sha256.convert(file.readAsBytesSync()).toString();

Project _project() {
  final base = Project.fromDraft(
    id: 'p_camera',
    draft: const ProjectDraft(
      name: 'Camera switch demo',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 30,
      resolutionPreset: ResolutionPreset.p1080,
    ),
    now: DateTime(2026, 1, 1),
  );
  return base.copyWith(
    mediaSources: [
      MediaSource(
        id: 'm_cam0',
        name: 'cam0.mp4',
        type: MediaType.video,
        storageMode: MediaStorageMode.copy,
        sizeBytes: 100,
        importedAt: DateTime(2026, 1, 1),
        relativePath: 'media/cam0.mp4',
        durationMs: 4000,
        hasAudio: true,
      ),
      MediaSource(
        id: 'm_cam1',
        name: 'cam1.mp4',
        type: MediaType.video,
        storageMode: MediaStorageMode.copy,
        sizeBytes: 100,
        importedAt: DateTime(2026, 1, 1),
        relativePath: 'media/cam1.mp4',
        durationMs: 4000,
        hasAudio: true,
      ),
    ],
  );
}

void main() {
  late Directory tempDir;
  setUp(() => tempDir = Directory.systemTemp.createTempSync('phase10_'));
  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase 10 speaker detection', () {
    test('finds the speaker change on a generated two-voice clip', () async {
      final audio = await _makeTwoVoiceWav(tempDir);
      final service = CameraSwitchService();
      final segments = await service.detectSpeakers(
        audio,
        ffmpegPath: _ffmpegPath,
        speakerCount: 2,
        minShotMs: 500,
      );
      print(
        'MEASURED segments: '
        '${segments.map((s) => 'spk${s.speakerId}@${s.startMs}-${s.endMs}').toList()}',
      );
      expect(segments.length, greaterThanOrEqualTo(2));
      expect(segments.first.speakerId, isNot(segments.last.speakerId));
      final boundary = segments.first.endMs;
      final delta = (boundary - _speakerChangeMs).abs();
      print(
        'MEASURED speaker boundary: $boundary ms, '
        'expected=$_speakerChangeMs ms, delta=$delta ms, '
        'tolerance=$_speakerChangeToleranceMs ms',
      );
      expect(delta, lessThanOrEqualTo(_speakerChangeToleranceMs));
    });

    test('transcript cue boundaries guide the speaker turns', () async {
      final audio = await _makeTwoVoiceWav(tempDir);
      final service = CameraSwitchService();
      final segments = await service.detectSpeakers(
        audio,
        ffmpegPath: _ffmpegPath,
        speakerCount: 2,
        minShotMs: 500,
        transcript: const [
          TranscriptSpan(startMs: 0, endMs: 2000, text: 'first speaker'),
          TranscriptSpan(startMs: 2000, endMs: 4000, text: 'second speaker'),
        ],
      );
      print(
        'MEASURED transcript segments: '
        '${segments.map((s) => 'spk${s.speakerId}@${s.startMs}-${s.endMs}').toList()}',
      );
      expect(segments.length, 2);
      expect(segments[0].startMs, 0);
      expect(segments[0].endMs, 2000);
      expect(segments[1].startMs, 2000);
      expect(segments[0].speakerId, isNot(segments[1].speakerId));
    });
  });

  group('Phase 10 cut list', () {
    test('builds cuts from speakers and enforces the minimum shot length', () {
      final service = CameraSwitchService();
      final segments = const [
        SpeakerSegment(startMs: 0, endMs: 2000, speakerId: 0),
        SpeakerSegment(startMs: 2000, endMs: 5000, speakerId: 1),
        SpeakerSegment(startMs: 5000, endMs: 6000, speakerId: 0),
      ];
      final cuts = service.buildCutList(
        segments,
        speakerToCamera: const {0: 0, 1: 1},
        minShotMs: 1500,
        crossfadeMs: 300,
      );
      print(
        'MEASURED cuts: '
        '${cuts.map((c) => 'cam${c.cameraIndex}@${c.startMs}-${c.endMs}').toList()}',
      );
      expect(cuts, hasLength(2));
      expect(cuts[0].cameraIndex, 0);
      expect(cuts[0].startMs, 0);
      expect(cuts[1].cameraIndex, 1);
      expect(cuts.every((c) => c.durationMs >= 1500), isTrue);
      expect(cuts.every((c) => c.crossfadeMs == 300), isTrue);
      expect(
        service.cutsAreValid(cuts, cameraCount: 2, minShotMs: 1500),
        isTrue,
      );

      // Adjacent turns that map to the same camera merge into one cut.
      final merged = service.buildCutList(
        const [
          SpeakerSegment(startMs: 0, endMs: 2000, speakerId: 0),
          SpeakerSegment(startMs: 2000, endMs: 4000, speakerId: 1),
          SpeakerSegment(startMs: 4000, endMs: 6000, speakerId: 2),
        ],
        speakerToCamera: const {0: 0, 1: 0, 2: 1},
        minShotMs: 500,
      );
      expect(merged, hasLength(2));
      expect(merged[0].startMs, 0);
      expect(merged[0].endMs, 4000);
      expect(merged[0].cameraIndex, 0);
      expect(merged[1].cameraIndex, 1);

      // A short first cut merges into the next camera.
      final shortFirst = service.buildCutList(
        const [
          SpeakerSegment(startMs: 0, endMs: 400, speakerId: 0),
          SpeakerSegment(startMs: 400, endMs: 4000, speakerId: 1),
        ],
        speakerToCamera: const {0: 0, 1: 1},
        minShotMs: 1000,
      );
      expect(shortFirst, hasLength(1));
      expect(shortFirst.single.cameraIndex, 1);
      expect(shortFirst.single.startMs, 0);
      expect(shortFirst.single.endMs, 4000);
    });

    test('applying cuts is undoable and keeps the original timeline', () {
      final original = _project();
      final history = TimelineHistory(original);
      final command = ApplyCameraSwitchCommand(
        cuts: const [
          CameraCut(startMs: 0, endMs: 2000, cameraIndex: 0),
          CameraCut(startMs: 2000, endMs: 4000, cameraIndex: 1),
        ],
        cameras: const [
          CameraAngle(mediaId: 'm_cam0', name: 'cam0.mp4', offsetMs: 0),
          CameraAngle(mediaId: 'm_cam1', name: 'cam1.mp4', offsetMs: -500),
        ],
      );
      final beforeJson = jsonEncode(original.toJson());
      final after = history.execute(command);
      final track = after.tracks.firstWhere((t) => t.id == 'track_camera_switch');
      expect(track.clips, hasLength(2));
      expect(track.clips[0].sourceRef, 'm_cam0');
      expect(track.clips[0].startInSourceMs, 0);
      expect(track.clips[0].timelineStartMs, 0);
      expect(track.clips[0].durationMs, 2000);
      // Offset -500 ms on camera 1: timeline 2000 becomes source time 1500.
      expect(track.clips[1].sourceRef, 'm_cam1');
      expect(track.clips[1].startInSourceMs, 1500);
      expect(track.clips[1].timelineStartMs, 2000);
      expect(track.clips[1].durationMs, 2000);
      print(
        'MEASURED applied clips: '
        '${track.clips.map((c) => '${c.sourceRef}@${c.timelineStartMs}+${c.durationMs}(src ${c.startInSourceMs})').toList()}',
      );
      expect(history.canUndo, isTrue);
      final undone = history.undo();
      expect(jsonEncode(undone.toJson()), beforeJson);
      final redone = history.redo();
      expect(redone.tracks.first.id, 'track_camera_switch');
      expect(history.undo().tracks, isEmpty);
    });
  });

  group('Phase 10 real export', () {
    test('switches between two camera angles with a known speaker change', () async {
      final audio = await _makeTwoVoiceWav(tempDir);
      final cam0 = await _makeCamera(tempDir, 'cam0.mp4', 'red', audio);
      final cam1 = await _makeCamera(tempDir, 'cam1.mp4', 'blue', audio);
      final cam0Hash = _sha256(File(cam0));
      final cam1Hash = _sha256(File(cam1));
      final service = CameraSwitchService();
      final segments = await service.detectSpeakers(
        cam0,
        ffmpegPath: _ffmpegPath,
        speakerCount: 2,
        minShotMs: 500,
      );
      print(
        'MEASURED export segments: '
        '${segments.map((s) => 'spk${s.speakerId}@${s.startMs}-${s.endMs}').toList()}',
      );
      final speakers = segments.map((s) => s.speakerId).toSet().toList()..sort();
      expect(speakers.length, 2);
      final mapping = <int, int>{speakers[0]: 0, speakers[1]: 1};
      final cuts = service.buildCutList(
        segments,
        speakerToCamera: mapping,
        minShotMs: 500,
      );
      print(
        'MEASURED export cuts: '
        '${cuts.map((c) => 'cam${c.cameraIndex}@${c.startMs}-${c.endMs}').toList()}',
      );
      expect(cuts, hasLength(2));
      expect(cuts[0].cameraIndex, 0);
      expect(cuts[1].cameraIndex, 1);

      final outPath = p.join(tempDir.path, 'switched.mp4');
      final progress = <double>[];
      final ok = await service.exportSwitched(
        cuts: cuts,
        cameraPaths: [cam0, cam1],
        cameraOffsetsMs: const [0, 0],
        outputPath: outPath,
        ffmpegPath: _ffmpegPath,
        isCancelled: () => false,
        onProgress: progress.add,
      );
      print('MEASURED export ok=$ok, progress=${progress.map((v) => v.toStringAsFixed(2)).toList()}');
      expect(ok, isTrue);
      expect(File(outPath).existsSync(), isTrue);
      final size = File(outPath).lengthSync();
      expect(size, greaterThan(0));
      final (w, h) = await _probeVideoWh(outPath);
      final durationMs = await _probeDurationMs(outPath);
      final audioStreams = await _probeAudioStreams(outPath);
      print(
        'MEASURED switched: size=$size bytes, ${w}x$h, '
        'durationMs=$durationMs, audioStreams=$audioStreams',
      );
      expect(w, 1280);
      expect(h, 720);
      expect(durationMs, greaterThan(3400));
      expect(durationMs, lessThan(4600));
      expect(audioStreams, greaterThan(0));
      expect(await _probeStderrExit(outPath, 'switched'), 0);

      // The picture must really switch: red at 1 s, blue at 3 s.
      final first = await _averageColorAt(outPath, 1000);
      final second = await _averageColorAt(outPath, 3000);
      print(
        'MEASURED frame colors: t=1000ms rgb=$first, t=3000ms rgb=$second',
      );
      expect(first.$1, greaterThan(first.$3));
      expect(second.$3, greaterThan(second.$1));

      // Original camera files are never changed.
      expect(_sha256(File(cam0)), cam0Hash);
      expect(_sha256(File(cam1)), cam1Hash);
    });

    test('exports a crossfaded switched cut and decodes cleanly', () async {
      final audio = await _makeTwoVoiceWav(tempDir);
      final cam0 = await _makeCamera(tempDir, 'cam0.mp4', 'red', audio);
      final cam1 = await _makeCamera(tempDir, 'cam1.mp4', 'blue', audio);
      final service = CameraSwitchService();
      final cuts = const [
        CameraCut(startMs: 0, endMs: 2000, cameraIndex: 0, crossfadeMs: 300),
        CameraCut(startMs: 2000, endMs: 4000, cameraIndex: 1, crossfadeMs: 300),
      ];
      final outPath = p.join(tempDir.path, 'switched_crossfade.mp4');
      final ok = await service.exportSwitched(
        cuts: cuts,
        cameraPaths: [cam0, cam1],
        outputPath: outPath,
        ffmpegPath: _ffmpegPath,
        crossfadeMs: 300,
      );
      expect(ok, isTrue);
      expect(File(outPath).existsSync(), isTrue);
      final size = File(outPath).lengthSync();
      final (w, h) = await _probeVideoWh(outPath);
      final durationMs = await _probeDurationMs(outPath);
      final audioStreams = await _probeAudioStreams(outPath);
      print(
        'MEASURED crossfade: size=$size bytes, ${w}x$h, '
        'durationMs=$durationMs, audioStreams=$audioStreams',
      );
      expect(size, greaterThan(0));
      expect(w, 1280);
      expect(h, 720);
      // 4 s total minus the 300 ms overlap.
      expect(durationMs, greaterThan(3400));
      expect(durationMs, lessThan(3900));
      expect(audioStreams, greaterThan(0));
      expect(await _probeStderrExit(outPath, 'crossfade'), 0);
    });

    test('cancel stops the export before any segment is written', () async {
      final audio = await _makeTwoVoiceWav(tempDir);
      final cam0 = await _makeCamera(tempDir, 'cam0.mp4', 'red', audio);
      final outPath = p.join(tempDir.path, 'cancelled.mp4');
      final service = CameraSwitchService();
      final ok = await service.exportSwitched(
        cuts: const [CameraCut(startMs: 0, endMs: 4000, cameraIndex: 0)],
        cameraPaths: [cam0],
        outputPath: outPath,
        ffmpegPath: _ffmpegPath,
        isCancelled: () => true,
      );
      print('MEASURED cancelled export ok=$ok');
      expect(ok, isFalse);
      expect(File(outPath).existsSync(), isFalse);
    });
  });
}
