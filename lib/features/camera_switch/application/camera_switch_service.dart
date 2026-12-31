import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

/// One camera angle of the same event.
///
/// [offsetMs] is the signed audio offset of this camera relative to the
/// master angle: source time = timeline time + offsetMs. A positive offset
/// means this camera started recording later than the master. The offset is
/// only used after the user confirms it in the screen.
class CameraAngle {
  const CameraAngle({
    required this.mediaId,
    required this.name,
    this.offsetMs = 0,
  });

  final String mediaId;
  final String name;
  final int offsetMs;
}

/// A transcript cue as a time range, used as a speaker-turn boundary hint.
class TranscriptSpan {
  const TranscriptSpan({
    required this.startMs,
    required this.endMs,
    this.text = '',
  });

  final int startMs;
  final int endMs;
  final String text;
}

/// A time range spoken by one speaker.
class SpeakerSegment {
  const SpeakerSegment({
    required this.startMs,
    required this.endMs,
    required this.speakerId,
  });

  final int startMs;
  final int endMs;
  final int speakerId;

  int get durationMs => endMs - startMs;
}

/// One cut in the final switched timeline. Times are timeline (master) time.
class CameraCut {
  const CameraCut({
    required this.startMs,
    required this.endMs,
    required this.cameraIndex,
    this.crossfadeMs = 0,
  });

  final int startMs;
  final int endMs;
  final int cameraIndex;
  final int crossfadeMs;

  int get durationMs => endMs - startMs;

  CameraCut copyWith({
    int? startMs,
    int? endMs,
    int? cameraIndex,
    int? crossfadeMs,
  }) {
    return CameraCut(
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      cameraIndex: cameraIndex ?? this.cameraIndex,
      crossfadeMs: crossfadeMs ?? this.crossfadeMs,
    );
  }
}

/// Replaces the camera-switch track of a project with [cuts].
///
/// It is a normal [TimelineCommand], so [TimelineHistory] can undo and redo
/// it. Other tracks and every media file on disk stay untouched.
class ApplyCameraSwitchCommand extends TimelineCommand {
  ApplyCameraSwitchCommand({
    required List<CameraCut> cuts,
    required List<CameraAngle> cameras,
    this.trackId = 'track_camera_switch',
  }) : cuts = List.unmodifiable(cuts),
       cameras = List.unmodifiable(cameras);

  final List<CameraCut> cuts;
  final List<CameraAngle> cameras;
  final String trackId;

  @override
  String get labelKey => 'editCameraSwitch';

  @override
  Project apply(Project project) {
    if (cuts.isEmpty) {
      throw StateError('No camera cuts to apply.');
    }
    final clips = <TimelineClip>[];
    for (var i = 0; i < cuts.length; i++) {
      final cut = cuts[i];
      if (cut.cameraIndex < 0 || cut.cameraIndex >= cameras.length) {
        throw StateError('Camera index ${cut.cameraIndex} is out of range.');
      }
      if (cut.endMs <= cut.startMs) {
        throw StateError('Cut ${i + 1} ends before it starts.');
      }
      final angle = cameras[cut.cameraIndex];
      final sourceStart = cut.startMs + angle.offsetMs;
      final trimLead = sourceStart < 0 ? -sourceStart : 0;
      final duration = cut.durationMs - trimLead;
      if (duration <= 0) {
        throw StateError('Cut ${i + 1} has no media left after the offset.');
      }
      clips.add(
        TimelineClip(
          id: '${trackId}_clip_$i',
          sourceRef: angle.mediaId,
          label: angle.name,
          startInSourceMs: math.max(0, sourceStart),
          timelineStartMs: cut.startMs,
          durationMs: duration,
          extensions: {
            'cameraIndex': cut.cameraIndex,
            'cameraOffsetMs': angle.offsetMs,
            'crossfadeMs': cut.crossfadeMs,
          },
        ),
      );
    }
    final track = TimelineTrack(
      id: trackId,
      type: TrackType.video,
      name: 'camera_switch',
      clips: clips,
    );
    final tracks = <TimelineTrack>[
      track,
      for (final t in project.tracks)
        if (t.id != trackId) t,
    ];
    return project.copyWith(tracks: tracks);
  }
}

class CameraSwitchService {
  CameraSwitchService({this.sampleRate = 16000});

  final int sampleRate;

  /// Frames of 64 ms at 16 kHz with a 32 ms hop.
  static const int _frameSize = 1024;
  static const int _hopSize = 512;

  /// Detects speaker turns from audio features, optionally guided by
  /// transcript cue boundaries.
  ///
  /// Method: the audio is decoded to mono 16 kHz PCM. Every 32 ms a frame is
  /// described by spectral centroid, zero-crossing rate and high-band energy
  /// ratio (from a 1024-point FFT). Quiet frames are marked inactive. Active
  /// frames are grouped into [speakerCount] clusters with deterministic
  /// farthest-first k-means. Adjacent frames with the same cluster become a
  /// turn, short turns are merged into a neighbour, and speaker ids are
  /// numbered by first appearance. When [transcript] is not empty, each cue
  /// gets the cluster nearest to its mean feature vector (speech frames only)
  /// and the cuts are placed on the cue boundaries. This is a measured
  /// feature-based segmentation, not a trained diarization model.
  ///
  /// Returns an empty list when no audio could be decoded.
  Future<List<SpeakerSegment>> detectSpeakers(
    String audioPath, {
    required String ffmpegPath,
    int speakerCount = 2,
    int minShotMs = 600,
    List<TranscriptSpan> transcript = const [],
    bool Function()? isCancelled,
  }) async {
    final rawPath =
        '${Directory.systemTemp.path}/camswitch_${DateTime.now().microsecondsSinceEpoch}.pcm';
    final extract = await Process.run(ffmpegPath, [
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      '-i',
      audioPath,
      '-vn',
      '-ac',
      '1',
      '-ar',
      '$sampleRate',
      '-f',
      's16le',
      rawPath,
    ]);
    if (extract.exitCode != 0) {
      throw StateError('audio decode failed: ${extract.stderr}');
    }
    final rawFile = File(rawPath);
    if (!await rawFile.exists()) return const [];
    final bytes = await rawFile.readAsBytes();
    try {
      await rawFile.delete();
    } catch (_) {}
    if (isCancelled?.call() ?? false) return const [];

    final sampleCount = bytes.length ~/ 2;
    final samples = Int16List(sampleCount);
    for (var i = 0; i < sampleCount; i++) {
      final v = bytes[i * 2] | (bytes[i * 2 + 1] << 8);
      samples[i] = v >= 32768 ? v - 65536 : v;
    }
    final durationMs = sampleCount * 1000 / sampleRate;
    if (sampleCount < _frameSize) {
      return [
        SpeakerSegment(
          startMs: 0,
          endMs: durationMs.round(),
          speakerId: 0,
        ),
      ];
    }

    final frameCount = (sampleCount - _frameSize) ~/ _hopSize + 1;
    final features = <List<double>>[];
    final levels = <double>[];
    for (var f = 0; f < frameCount; f++) {
      final offset = f * _hopSize;
      final frame = Float64List(_frameSize);
      var sumSq = 0.0;
      var zeroCross = 0;
      var prev = 0;
      for (var i = 0; i < _frameSize; i++) {
        final s = samples[offset + i].toDouble();
        frame[i] = s;
        sumSq += s * s;
        final sign = s >= 0 ? 1 : 0;
        if (i > 0 && sign != prev) zeroCross++;
        prev = sign;
      }
      final rms = math.sqrt(sumSq / _frameSize);
      levels.add(rms <= 0 ? -90.0 : 20 * math.log(rms / 32768.0) / math.ln10);
      features.add(_frameFeatures(frame, zeroCross / (_frameSize - 1)));
    }
    if (isCancelled?.call() ?? false) return const [];

    final maxLevel = levels.reduce(math.max);
    final active = <int>[];
    final cutoff = math.max(-55.0, maxLevel - 35.0);
    for (var f = 0; f < frameCount; f++) {
      if (levels[f] >= cutoff) active.add(f);
    }
    if (active.length < 2) {
      return [
        SpeakerSegment(
          startMs: 0,
          endMs: durationMs.round(),
          speakerId: 0,
        ),
      ];
    }

    final activePoints = [for (final f in active) features[f]];
    final k = speakerCount.clamp(1, activePoints.length);
    final clustering = _kMeans(activePoints, k);
    final activeLabels = clustering.$1;
    var centroids = clustering.$2;

    // Number clusters by first appearance so ids are stable and time ordered.
    final remap = <int, int>{};
    var nextSpeaker = 0;
    for (final label in activeLabels) {
      if (!remap.containsKey(label)) remap[label] = nextSpeaker++;
    }
    final frameLabels = List<int>.filled(frameCount, -1);
    for (var i = 0; i < active.length; i++) {
      frameLabels[active[i]] = remap[activeLabels[i]]!;
    }
    // Renumber centroids with the same map.
    final orderedCentroids = List<List<double>>.filled(
      nextSpeaker,
      List<double>.filled(activePoints.first.length, 0),
    );
    for (final entry in remap.entries) {
      orderedCentroids[entry.value] = centroids[entry.key];
    }
    centroids = orderedCentroids;

    // Same-voice guard: nearly identical cluster centres collapse to one.
    if (centroids.length > 1 && _maxCentreDistance(centroids) < 0.05) {
      return [
        SpeakerSegment(
          startMs: 0,
          endMs: durationMs.round(),
          speakerId: 0,
        ),
      ];
    }

    final activeMask = [for (final label in frameLabels) label >= 0];
    // Quiet frames inherit the nearest earlier active speaker (or the next).
    var lastKnown = frameLabels.firstWhere((l) => l >= 0, orElse: () => 0);
    for (var f = 0; f < frameCount; f++) {
      if (frameLabels[f] < 0) {
        frameLabels[f] = lastKnown;
      } else {
        lastKnown = frameLabels[f];
      }
    }
    // Majority filter over 3 frames removes one-frame flicker.
    final smoothed = List<int>.from(frameLabels);
    for (var f = 1; f < frameCount - 1; f++) {
      final a = frameLabels[f - 1];
      final b = frameLabels[f];
      final c = frameLabels[f + 1];
      if (a == c && b != a) smoothed[f] = a;
    }

    if (transcript.isNotEmpty) {
      return _segmentsFromTranscript(
        transcript,
        features,
        smoothed,
        centroids,
        durationMs,
        minShotMs,
        activeMask,
      );
    }

    final segments = <SpeakerSegment>[];
    var runStart = 0;
    for (var f = 1; f <= frameCount; f++) {
      if (f == frameCount || smoothed[f] != smoothed[runStart]) {
        final startMs = (runStart * _hopSize * 1000 / sampleRate).round();
        final endMs = f == frameCount
            ? durationMs.round()
            : (f * _hopSize * 1000 / sampleRate).round();
        segments.add(
          SpeakerSegment(
            startMs: startMs,
            endMs: endMs,
            speakerId: smoothed[runStart],
          ),
        );
        runStart = f;
      }
    }
    return _mergeShort(segments, minShotMs);
  }

  /// Builds the camera cut list from speaker turns.
  ///
  /// Adjacent turns of the same camera merge. Cuts shorter than [minShotMs]
  /// merge into the previous cut, or into the next cut when they are first.
  List<CameraCut> buildCutList(
    List<SpeakerSegment> segments, {
    required Map<int, int> speakerToCamera,
    int minShotMs = 600,
    int crossfadeMs = 0,
  }) {
    if (segments.isEmpty) return const [];
    final sorted = [...segments]..sort((a, b) => a.startMs.compareTo(b.startMs));
    final raw = <CameraCut>[];
    for (final seg in sorted) {
      final cam = speakerToCamera[seg.speakerId] ?? 0;
      if (raw.isNotEmpty && raw.last.cameraIndex == cam) {
        final prev = raw.removeLast();
        raw.add(
          CameraCut(
            startMs: prev.startMs,
            endMs: math.max(prev.endMs, seg.endMs),
            cameraIndex: cam,
          ),
        );
      } else {
        raw.add(
          CameraCut(
            startMs: seg.startMs,
            endMs: seg.endMs,
            cameraIndex: cam,
          ),
        );
      }
    }
    final cuts = [...raw];
    var changed = true;
    while (changed && cuts.length > 1) {
      changed = false;
      for (var i = 0; i < cuts.length; i++) {
        if (cuts[i].durationMs >= minShotMs) continue;
        if (i > 0) {
          final prev = cuts[i - 1];
          final cur = cuts[i];
          cuts[i - 1] = CameraCut(
            startMs: prev.startMs,
            endMs: cur.endMs,
            cameraIndex: prev.cameraIndex,
          );
          cuts.removeAt(i);
        } else {
          final cur = cuts[0];
          final next = cuts[1];
          cuts[0] = CameraCut(
            startMs: cur.startMs,
            endMs: next.endMs,
            cameraIndex: next.cameraIndex,
          );
          cuts.removeAt(1);
        }
        changed = true;
        break;
      }
    }
    return [
      for (final c in cuts)
        CameraCut(
          startMs: c.startMs,
          endMs: c.endMs,
          cameraIndex: c.cameraIndex,
          crossfadeMs: crossfadeMs <= 0
              ? 0
              : math.min(crossfadeMs, math.max(0, c.durationMs - 100)),
        ),
    ];
  }

  /// True when [cuts] are ordered, non-overlapping and each is at least
  /// [minShotMs] long and points at an existing camera.
  bool cutsAreValid(
    List<CameraCut> cuts, {
    required int cameraCount,
    int minShotMs = 0,
  }) {
    if (cuts.isEmpty || cameraCount <= 0) return false;
    var previousEnd = -1;
    for (final cut in cuts) {
      if (cut.startMs < 0 || cut.endMs <= cut.startMs) return false;
      if (cut.durationMs < minShotMs) return false;
      if (cut.cameraIndex < 0 || cut.cameraIndex >= cameraCount) return false;
      if (previousEnd > cut.startMs) return false;
      previousEnd = cut.endMs;
    }
    return true;
  }

  /// Exports [cuts] from several camera files with the bundled FFmpeg.
  ///
  /// Every cut is extracted from its camera at timeline time plus that
  /// camera's offset, normalised to 1280x720 at 30 fps with stereo 48 kHz
  /// audio, then joined with hard cuts or an `xfade`/`acrossfade` chain when
  /// [crossfadeMs] is above zero. A camera without audio gets silent audio so
  /// the chain stays valid. Returns true only when the output file exists and
  /// is not empty. The camera files are only read, never changed.
  Future<bool> exportSwitched({
    required List<CameraCut> cuts,
    required List<String> cameraPaths,
    List<int>? cameraOffsetsMs,
    required String outputPath,
    required String ffmpegPath,
    int crossfadeMs = 0,
    bool Function()? isCancelled,
    void Function(double progress)? onProgress,
  }) async {
    if (!cutsAreValid(cuts, cameraCount: cameraPaths.length)) return false;
    final tempDir = Directory.systemTemp.createTempSync('camswitch_');
    final audioCache = <int, bool>{};
    try {
      final segments = <String>[];
      final durationsMs = <int>[];
      final total = cuts.length;
      for (var i = 0; i < cuts.length; i++) {
        if (isCancelled?.call() ?? false) return false;
        final cut = cuts[i];
        final camIdx = cut.cameraIndex;
        final offsetMs =
            cameraOffsetsMs != null && camIdx < cameraOffsetsMs.length
                ? cameraOffsetsMs[camIdx]
                : 0;
        final sourceTime = cut.startMs + offsetMs;
        final sourceStart = math.max(0, sourceTime);
        final trimLead = sourceStart - sourceTime;
        final durationMs = cut.durationMs - trimLead;
        if (durationMs <= 0) return false;
        final hasAudio = audioCache[camIdx] ??= await _hasAudio(
          cameraPaths[camIdx],
          ffmpegPath,
        );
        final segPath = p.join(tempDir.path, 'seg_$i.mp4');
        final args = <String>[
          '-y',
          '-hide_banner',
          '-loglevel',
          'error',
          '-ss',
          (sourceStart / 1000).toStringAsFixed(3),
          '-t',
          (durationMs / 1000).toStringAsFixed(3),
          '-i',
          cameraPaths[camIdx],
          if (!hasAudio)
            ...['-f', 'lavfi', '-i', 'anullsrc=r=48000:cl=stereo'],
          '-map',
          '0:v:0',
          '-map',
          hasAudio ? '0:a:0' : '1:a:0',
          '-vf',
          'scale=1280:720:force_original_aspect_ratio=decrease,'
              'pad=1280:720:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,format=yuv420p',
          '-c:v',
          'libx264',
          '-preset',
          'veryfast',
          '-crf',
          '23',
          '-c:a',
          'aac',
          '-ar',
          '48000',
          '-ac',
          '2',
          '-b:a',
          '128k',
          '-shortest',
          segPath,
        ];
        final result = await _runCancelable(ffmpegPath, args, isCancelled);
        if (result.$1 != 0 || !File(segPath).existsSync()) return false;
        segments.add(segPath);
        durationsMs.add(await _probeDurationMs(segPath, ffmpegPath));
        onProgress?.call((i + 1) / total * 0.8);
      }
      if (isCancelled?.call() ?? false) return false;

      final outFile = File(outputPath);
      await outFile.parent.create(recursive: true);
      final List<int> fades = List<int>.filled(segments.length, 0);
      if (crossfadeMs > 0 && segments.length > 1) {
        var useXfade = true;
        for (var i = 1; i < segments.length; i++) {
          final fade = math.min(
            crossfadeMs,
            math.min(durationsMs[i - 1] - 100, durationsMs[i] - 100),
          );
          if (fade < 50) {
            useXfade = false;
            break;
          }
          fades[i] = fade;
        }
        if (useXfade) {
          final built = _buildXfadeArgs(
            segments,
            durationsMs,
            fades,
            outputPath,
          );
          final result = await _runCancelable(
            ffmpegPath,
            built,
            isCancelled,
          );
          if (result.$1 != 0 || !outFile.existsSync()) return false;
          onProgress?.call(1.0);
          return outFile.lengthSync() > 0;
        }
      }

      final listFile = File(p.join(tempDir.path, 'list.txt'));
      final buffer = StringBuffer();
      for (final seg in segments) {
        buffer.writeln("file '${seg.replaceAll("'", "'\\''")}'");
      }
      await listFile.writeAsString(buffer.toString());
      final result = await _runCancelable(
        ffmpegPath,
        [
          '-y',
          '-hide_banner',
          '-loglevel',
          'error',
          '-f',
          'concat',
          '-safe',
          '0',
          '-i',
          listFile.path,
          '-c',
          'copy',
          '-movflags',
          '+faststart',
          outputPath,
        ],
        isCancelled,
      );
      if (result.$1 != 0 || !outFile.existsSync()) return false;
      onProgress?.call(1.0);
      return outFile.lengthSync() > 0;
    } finally {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  List<String> _buildXfadeArgs(
    List<String> segments,
    List<int> durationsMs,
    List<int> fades,
    String outputPath,
  ) {
    final filters = <String>[];
    var videoLabel = '[0:v]';
    var audioLabel = '[0:a]';
    var cumulativeMs = durationsMs[0];
    for (var i = 1; i < segments.length; i++) {
      final fadeSec = (fades[i] / 1000).toStringAsFixed(3);
      final offsetSec =
          ((cumulativeMs - fades[i]) / 1000).toStringAsFixed(3);
      final vOut = '[v$i]';
      final aOut = '[a$i]';
      filters.add(
        '$videoLabel[$i:v]xfade=transition=fade:duration=$fadeSec:offset=$offsetSec$vOut',
      );
      filters.add(
        '$audioLabel[$i:a]acrossfade=d=$fadeSec:c1=tri:c2=tri$aOut',
      );
      videoLabel = vOut;
      audioLabel = aOut;
      cumulativeMs += durationsMs[i] - fades[i];
    }
    return [
      '-y',
      '-hide_banner',
      '-loglevel',
      'error',
      for (final seg in segments) ...['-i', seg],
      '-filter_complex',
      filters.join(';'),
      '-map',
      videoLabel,
      '-map',
      audioLabel,
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '23',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      '-b:a',
      '128k',
      '-movflags',
      '+faststart',
      outputPath,
    ];
  }

  Future<(int, String)> _runCancelable(
    String executable,
    List<String> args,
    bool Function()? isCancelled,
  ) async {
    final process = await Process.start(executable, args);
    final outFuture = process.stdout.drain<void>();
    final errFuture = process.stderr.transform(utf8.decoder).join();
    final exitFuture = process.exitCode.then<int?>((value) => value);
    while (true) {
      final code = await exitFuture.timeout(
        const Duration(milliseconds: 100),
        onTimeout: () => null,
      );
      if (code != null) {
        final err = await errFuture;
        await outFuture;
        return (code, err);
      }
      if (isCancelled?.call() ?? false) {
        process.kill();
        await process.exitCode;
        await errFuture;
        await outFuture;
        return (-1, 'cancelled');
      }
    }
  }

  List<double> _frameFeatures(Float64List frame, double zcr) {
    final n = _frameSize;
    final re = Float64List(n);
    final im = Float64List(n);
    for (var i = 0; i < n; i++) {
      final hann = 0.5 * (1 - math.cos(2 * math.pi * i / (n - 1)));
      re[i] = frame[i] * hann;
    }
    _fft(re, im);
    var weighted = 0.0;
    var totalMag = 0.0;
    var highEnergy = 0.0;
    var totalEnergy = 0.0;
    for (var k = 1; k < n ~/ 2; k++) {
      final mag = math.sqrt(re[k] * re[k] + im[k] * im[k]);
      final freq = k * sampleRate / n;
      weighted += freq * mag;
      totalMag += mag;
      final power = mag * mag;
      totalEnergy += power;
      if (freq >= 1500) highEnergy += power;
    }
    final centroid = totalMag <= 0 ? 0.0 : weighted / totalMag;
    final highRatio = totalEnergy <= 0 ? 0.0 : highEnergy / totalEnergy;
    return [
      (centroid / 4000.0).clamp(0.0, 1.0),
      (zcr * 10.0).clamp(0.0, 1.0),
      highRatio.clamp(0.0, 1.0),
    ];
  }

  void _fft(Float64List re, Float64List im) {
    final n = re.length;
    var j = 0;
    for (var i = 1; i < n; i++) {
      var bit = n >> 1;
      while ((j & bit) != 0) {
        j ^= bit;
        bit >>= 1;
      }
      j ^= bit;
      if (i < j) {
        final tr = re[i];
        re[i] = re[j];
        re[j] = tr;
        final ti = im[i];
        im[i] = im[j];
        im[j] = ti;
      }
    }
    for (var len = 2; len <= n; len <<= 1) {
      final ang = -2 * math.pi / len;
      final wRe = math.cos(ang);
      final wIm = math.sin(ang);
      for (var i = 0; i < n; i += len) {
        var curRe = 1.0;
        var curIm = 0.0;
        final half = len >> 1;
        for (var k = 0; k < half; k++) {
          final uRe = re[i + k];
          final uIm = im[i + k];
          final vRe = re[i + k + half] * curRe - im[i + k + half] * curIm;
          final vIm = re[i + k + half] * curIm + im[i + k + half] * curRe;
          re[i + k] = uRe + vRe;
          im[i + k] = uIm + vIm;
          re[i + k + half] = uRe - vRe;
          im[i + k + half] = uIm - vIm;
          final nextRe = curRe * wRe - curIm * wIm;
          curIm = curRe * wIm + curIm * wRe;
          curRe = nextRe;
        }
      }
    }
  }

  (List<int>, List<List<double>>) _kMeans(
    List<List<double>> points,
    int k,
  ) {
    final n = points.length;
    final dim = points.first.length;
    final mean = List<double>.filled(dim, 0);
    for (final point in points) {
      for (var d = 0; d < dim; d++) {
        mean[d] += point[d];
      }
    }
    for (var d = 0; d < dim; d++) {
      mean[d] /= n;
    }
    var first = 0;
    var firstDist = -1.0;
    for (var i = 0; i < n; i++) {
      final dist = _squaredDistance(points[i], mean);
      if (dist > firstDist) {
        firstDist = dist;
        first = i;
      }
    }
    final centroids = <List<double>>[List<double>.from(points[first])];
    while (centroids.length < k) {
      var next = -1;
      var nextDist = -1.0;
      for (var i = 0; i < n; i++) {
        var minDist = double.infinity;
        for (final c in centroids) {
          final dist = _squaredDistance(points[i], c);
          if (dist < minDist) minDist = dist;
        }
        if (minDist > nextDist) {
          nextDist = minDist;
          next = i;
        }
      }
      if (next < 0 || nextDist <= 1e-12) break;
      centroids.add(List<double>.from(points[next]));
    }
    final labels = List<int>.filled(n, 0);
    for (var iter = 0; iter < 25; iter++) {
      var changed = false;
      for (var i = 0; i < n; i++) {
        var best = 0;
        var bestDist = double.infinity;
        for (var c = 0; c < centroids.length; c++) {
          final dist = _squaredDistance(points[i], centroids[c]);
          if (dist < bestDist) {
            bestDist = dist;
            best = c;
          }
        }
        if (labels[i] != best) {
          labels[i] = best;
          changed = true;
        }
      }
      final sums = List.generate(
        centroids.length,
        (_) => List<double>.filled(dim, 0),
      );
      final counts = List<int>.filled(centroids.length, 0);
      for (var i = 0; i < n; i++) {
        final label = labels[i];
        counts[label]++;
        for (var d = 0; d < dim; d++) {
          sums[label][d] += points[i][d];
        }
      }
      for (var c = 0; c < centroids.length; c++) {
        if (counts[c] == 0) continue;
        for (var d = 0; d < dim; d++) {
          centroids[c][d] = sums[c][d] / counts[c];
        }
      }
      if (!changed) break;
    }
    return (labels, centroids);
  }

  double _squaredDistance(List<double> a, List<double> b) {
    var sum = 0.0;
    for (var i = 0; i < a.length; i++) {
      final diff = a[i] - b[i];
      sum += diff * diff;
    }
    return sum;
  }

  double _maxCentreDistance(List<List<double>> centroids) {
    var maxDist = 0.0;
    for (var i = 0; i < centroids.length; i++) {
      for (var j = i + 1; j < centroids.length; j++) {
        final dist = math.sqrt(_squaredDistance(centroids[i], centroids[j]));
        if (dist > maxDist) maxDist = dist;
      }
    }
    return maxDist;
  }

  List<SpeakerSegment> _segmentsFromTranscript(
    List<TranscriptSpan> transcript,
    List<List<double>> features,
    List<int> frameLabels,
    List<List<double>> centroids,
    double durationMs,
    int minShotMs,
    List<bool> activeMask,
  ) {
    final spans = [...transcript]
      ..sort((a, b) => a.startMs.compareTo(b.startMs));
    final labels = <int>[];
    var previousLabel = 0;
    for (final span in spans) {
      final startFrame = (span.startMs * sampleRate / 1000 / _hopSize)
          .floor()
          .clamp(0, frameLabels.length - 1);
      final endFrame = (span.endMs * sampleRate / 1000 / _hopSize)
          .ceil()
          .clamp(startFrame + 1, frameLabels.length);
      final sums = List<double>.filled(features.first.length, 0);
      var count = 0;
      // Average only frames that carry speech. Silent frames pull the mean
      // towards zero and can push two different voices onto the same centroid.
      for (var f = startFrame; f < endFrame && f < features.length; f++) {
        if (f < activeMask.length && !activeMask[f]) continue;
        for (var d = 0; d < sums.length; d++) {
          sums[d] += features[f][d];
        }
        count++;
      }
      if (count == 0) {
        for (var f = startFrame; f < endFrame && f < features.length; f++) {
          for (var d = 0; d < sums.length; d++) {
            sums[d] += features[f][d];
          }
          count++;
        }
      }
      int label;
      if (count == 0) {
        label = previousLabel;
      } else {
        for (var d = 0; d < sums.length; d++) {
          sums[d] /= count;
        }
        label = 0;
        var bestDist = double.infinity;
        for (var c = 0; c < centroids.length; c++) {
          final dist = _squaredDistance(sums, centroids[c]);
          if (dist < bestDist) {
            bestDist = dist;
            label = c;
          }
        }
      }
      labels.add(label);
      previousLabel = label;
    }
    final segments = <SpeakerSegment>[];
    for (var i = 0; i < spans.length; i++) {
      final startMs = i == 0 ? 0 : spans[i].startMs;
      final endMs = i + 1 < spans.length
          ? spans[i + 1].startMs
          : math.max(spans[i].endMs, spans[i].startMs + 1).round();
      if (endMs <= startMs) continue;
      if (segments.isNotEmpty && segments.last.speakerId == labels[i]) {
        final prev = segments.removeLast();
        segments.add(
          SpeakerSegment(
            startMs: prev.startMs,
            endMs: endMs,
            speakerId: prev.speakerId,
          ),
        );
      } else {
        segments.add(
          SpeakerSegment(
            startMs: startMs,
            endMs: endMs,
            speakerId: labels[i],
          ),
        );
      }
    }
    final clampedEnd = durationMs.round();
    if (segments.isNotEmpty && segments.last.endMs > clampedEnd) {
      final last = segments.removeLast();
      segments.add(
        SpeakerSegment(
          startMs: last.startMs,
          endMs: clampedEnd,
          speakerId: last.speakerId,
        ),
      );
    }
    return _mergeShort(segments, minShotMs);
  }

  List<SpeakerSegment> _mergeShort(
    List<SpeakerSegment> input,
    int minShotMs,
  ) {
    final segments = [...input];
    var changed = true;
    while (changed && segments.length > 1) {
      changed = false;
      for (var i = 0; i < segments.length; i++) {
        if (segments[i].durationMs >= minShotMs) continue;
        if (i > 0) {
          final prev = segments[i - 1];
          final cur = segments[i];
          segments[i - 1] = SpeakerSegment(
            startMs: prev.startMs,
            endMs: cur.endMs,
            speakerId: prev.speakerId,
          );
          segments.removeAt(i);
        } else {
          final cur = segments[0];
          final next = segments[1];
          segments[0] = SpeakerSegment(
            startMs: cur.startMs,
            endMs: next.endMs,
            speakerId: next.speakerId,
          );
          segments.removeAt(1);
        }
        changed = true;
        break;
      }
    }
    return segments;
  }

  Future<bool> _hasAudio(String mediaPath, String ffmpegPath) async {
    final result = await Process.run(ffmpegPath, [
      '-hide_banner',
      '-i',
      mediaPath,
    ]);
    final text = '${result.stderr}\n${result.stdout}';
    return text.contains('Audio:');
  }

  Future<int> _probeDurationMs(String filePath, String ffmpegPath) async {
    final result = await Process.run(ffmpegPath, ['-hide_banner', '-i', filePath]);
    final text = '${result.stderr}\n${result.stdout}';
    final match = RegExp(
      r'Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)',
    ).firstMatch(text);
    if (match == null) return 0;
    final h = int.parse(match.group(1)!);
    final m = int.parse(match.group(2)!);
    final s = double.parse(match.group(3)!);
    return ((h * 3600 + m * 60 + s) * 1000).round();
  }
}
