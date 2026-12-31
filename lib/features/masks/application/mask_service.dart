import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

/// Phase 11 mask operations. Every operation runs fully offline on the device
/// with classical (non machine-learning) image processing:
///  * [MaskMode.erase]: temporal fill from a reference frame (static camera).
///  * [MaskMode.backgroundRemoval]: border-colour keying replaced by a solid
///    fill colour (chroma green by default).
///  * [MaskMode.faceBlur]: skin-colour connected-component face detection,
///    then a box blur over each detected face box.
///  * [MaskMode.magicMask]: user seed box tracked by colour similarity, then
///    a feathered box blur over the tracked box.
/// No third-party model is downloaded, so no model license applies.
enum MaskMode { erase, backgroundRemoval, faceBlur, magicMask }

/// A rectangle in normalised frame coordinates (0..1, origin top-left).
class MaskRect {
  const MaskRect(this.x, this.y, this.w, this.h);

  final double x;
  final double y;
  final double w;
  final double h;

  static const MaskRect zero = MaskRect(0, 0, 0, 0);

  double get right => x + w;
  double get bottom => y + h;
  double get centerX => x + w / 2;
  double get centerY => y + h / 2;

  MaskRect clampUnit() {
    final nx = x.clamp(0.0, 1.0);
    final ny = y.clamp(0.0, 1.0);
    final nw = w.clamp(0.0, 1.0 - nx);
    final nh = h.clamp(0.0, 1.0 - ny);
    return MaskRect(nx, ny, nw, nh);
  }

  bool get isEmpty => w <= 0 || h <= 0;

  bool contains(double px, double py) =>
      px >= x && px <= right && py >= y && py <= bottom;

  MaskRect expandBy(double fraction, {double minPx = 0, required int width, required int height}) {
    final dx = math.max(w * fraction, minPx / width);
    final dy = math.max(h * fraction, minPx / height);
    return MaskRect(x - dx, y - dy, w + 2 * dx, h + 2 * dy).clampUnit();
  }

  @override
  String toString() =>
      'MaskRect(${x.toStringAsFixed(3)}, ${y.toStringAsFixed(3)}, '
      '${w.toStringAsFixed(3)}, ${h.toStringAsFixed(3)})';
}

/// One mask keyframe: the mask rectangle at a timeline time.
class MaskKeyframe {
  const MaskKeyframe({required this.timeMs, required this.rect});

  final int timeMs;
  final MaskRect rect;
}

/// A mask over time, stored as sorted keyframes. Between keyframes the
/// rectangle is linearly interpolated; before the first and after the last
/// keyframe the nearest rectangle is held.
class MaskTrack {
  MaskTrack(List<MaskKeyframe> keyframes)
      : keyframes = List.unmodifiable(
          [...keyframes]..sort((a, b) => a.timeMs.compareTo(b.timeMs)),
        );

  static MaskTrack get empty => MaskTrack(const []);

  final List<MaskKeyframe> keyframes;

  bool get isEmpty => keyframes.isEmpty;

  int get firstMs => keyframes.first.timeMs;
  int get lastMs => keyframes.last.timeMs;

  MaskRect? rectAt(int timeMs) {
    if (keyframes.isEmpty) return null;
    if (timeMs <= keyframes.first.timeMs) return keyframes.first.rect;
    if (timeMs >= keyframes.last.timeMs) return keyframes.last.rect;
    for (var i = 0; i < keyframes.length - 1; i++) {
      final a = keyframes[i];
      final b = keyframes[i + 1];
      if (timeMs >= a.timeMs && timeMs <= b.timeMs) {
        final span = b.timeMs - a.timeMs;
        if (span <= 0) return b.rect;
        final t = (timeMs - a.timeMs) / span;
        return MaskRect(
          a.rect.x + (b.rect.x - a.rect.x) * t,
          a.rect.y + (b.rect.y - a.rect.y) * t,
          a.rect.w + (b.rect.w - a.rect.w) * t,
          a.rect.h + (b.rect.h - a.rect.h) * t,
        );
      }
    }
    return keyframes.last.rect;
  }

  MaskTrack withKeyframe(int timeMs, MaskRect rect) {
    final next = [
      for (final k in keyframes)
        if (k.timeMs != timeMs) k,
      MaskKeyframe(timeMs: timeMs, rect: rect.clampUnit()),
    ];
    return MaskTrack(next);
  }

  MaskTrack withoutKeyframe(int timeMs) =>
      MaskTrack([for (final k in keyframes) if (k.timeMs != timeMs) k]);
}

/// Editable mask keyframes with per-edit undo and redo.
///
/// Every add, move or delete saves the previous track, so the user can undo
/// each keyframe change one step at a time.
class MaskKeyframeEditor {
  MaskTrack _track = MaskTrack.empty;
  final List<MaskTrack> _undo = [];
  final List<MaskTrack> _redo = [];

  MaskTrack get track => _track;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void reset(MaskTrack track) {
    _track = track;
    _undo.clear();
    _redo.clear();
  }

  void setKeyframe(int timeMs, MaskRect rect) {
    _undo.add(_track);
    _redo.clear();
    _track = _track.withKeyframe(timeMs, rect);
  }

  void removeKeyframe(int timeMs) {
    _undo.add(_track);
    _redo.clear();
    _track = _track.withKeyframe(timeMs, const MaskRect(0, 0, 0, 0)).withoutKeyframe(timeMs);
  }

  bool undo() {
    if (_undo.isEmpty) return false;
    _redo.add(_track);
    _track = _undo.removeLast();
    return true;
  }

  bool redo() {
    if (_redo.isEmpty) return false;
    _undo.add(_track);
    _track = _redo.removeLast();
    return true;
  }
}

/// Writes the mask keyframes into the project as a normal timeline track
/// (`track_masks`), so timeline undo and redo cover the apply step and the
/// original media files never change.
class ApplyMaskCommand extends TimelineCommand {
  ApplyMaskCommand({
    required this.mode,
    required this.track,
    this.trackId = 'track_masks',
  });

  final MaskMode mode;
  final MaskTrack track;
  final String trackId;

  @override
  String get labelKey => 'editMasks';

  @override
  Project apply(Project project) {
    if (track.isEmpty) {
      throw StateError('No mask keyframes to apply.');
    }
    final clips = <TimelineClip>[];
    for (var i = 0; i < track.keyframes.length; i++) {
      final k = track.keyframes[i];
      clips.add(
        TimelineClip(
          id: '${trackId}_kf_$i',
          sourceRef: trackId,
          label: mode.name,
          timelineStartMs: k.timeMs,
          durationMs: 1,
          extensions: {
            'maskMode': mode.name,
            'maskX': k.rect.x,
            'maskY': k.rect.y,
            'maskW': k.rect.w,
            'maskH': k.rect.h,
          },
        ),
      );
    }
    final timelineTrack = TimelineTrack(
      id: trackId,
      type: TrackType.effect,
      name: 'masks',
      clips: clips,
    );
    return project.copyWith(
      tracks: [
        timelineTrack,
        for (final t in project.tracks)
          if (t.id != trackId) t,
      ],
    );
  }
}

/// Reads the applied mask keyframes back from the project, if any.
MaskTrack readMaskTrack(Project project, {String trackId = 'track_masks'}) {
  for (final t in project.tracks) {
    if (t.id != trackId) continue;
    final kfs = <MaskKeyframe>[];
    for (final c in t.clips) {
      final e = c.extensions;
      final x = e['maskX'];
      final y = e['maskY'];
      final w = e['maskW'];
      final h = e['maskH'];
      if (x is num && y is num && w is num && h is num) {
        kfs.add(
          MaskKeyframe(
            timeMs: c.timelineStartMs,
            rect: MaskRect(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble()),
          ),
        );
      }
    }
    return MaskTrack(kfs);
  }
  return MaskTrack.empty;
}

/// Small job state for mask work: progress 0..1, a message key and a cancel
/// flag that the long operations poll.
class MaskJobController {
  bool _running = false;
  bool _cancelled = false;
  double _progress = 0;
  String _message = '';

  bool get isRunning => _running;
  bool get isCancelled => _cancelled;
  double get progress => _progress;
  String get message => _message;

  Future<void> run(Future<void> Function() body) async {
    _running = true;
    _cancelled = false;
    _progress = 0;
    try {
      await body();
    } finally {
      _running = false;
    }
  }

  void setProgress(double value, {String? message}) {
    _progress = value.clamp(0.0, 1.0);
    if (message != null) _message = message;
  }

  void cancel() {
    _cancelled = true;
  }

  Future<void> cleanupPartial(List<String> paths) async {
    for (final path in paths) {
      try {
        final f = File(path);
        if (f.existsSync()) await f.delete();
      } catch (_) {
        // Best effort cleanup.
      }
    }
  }

  void dispose() {}
}

// ---------------------------------------------------------------------------
// Pixel helpers
// ---------------------------------------------------------------------------

int _clampByte(num v) => v < 0 ? 0 : (v > 255 ? 255 : v.round());

/// Box blur over a pixel box [l,t,r,b) (clamped to the frame). Pixels outside
/// the box are not touched.
void boxBlurRegion(Uint8List rgb, int width, int height, int l, int t, int r, int b, int radius) {
  l = l.clamp(0, width);
  r = r.clamp(0, width);
  t = t.clamp(0, height);
  b = b.clamp(0, height);
  if (r <= l || b <= t || radius <= 0) return;
  final rw = r - l;
  final rh = b - t;
  final src = Uint8List(rw * rh * 3);
  for (var y = 0; y < rh; y++) {
    final from = ((t + y) * width + l) * 3;
    src.setRange(y * rw * 3, (y + 1) * rw * 3, rgb, from);
  }
  final tmp = Uint8List(rw * rh * 3);
  for (var y = 0; y < rh; y++) {
    for (var x = 0; x < rw; x++) {
      var sr = 0, sg = 0, sb = 0, n = 0;
      final x0 = math.max(0, x - radius);
      final x1 = math.min(rw - 1, x + radius);
      for (var xx = x0; xx <= x1; xx++) {
        final i = (y * rw + xx) * 3;
        sr += src[i];
        sg += src[i + 1];
        sb += src[i + 2];
        n++;
      }
      final o = (y * rw + x) * 3;
      tmp[o] = _clampByte(sr / n);
      tmp[o + 1] = _clampByte(sg / n);
      tmp[o + 2] = _clampByte(sb / n);
    }
  }
  for (var y = 0; y < rh; y++) {
    for (var x = 0; x < rw; x++) {
      var sr = 0, sg = 0, sb = 0, n = 0;
      final y0 = math.max(0, y - radius);
      final y1 = math.min(rh - 1, y + radius);
      for (var yy = y0; yy <= y1; yy++) {
        final i = (yy * rw + x) * 3;
        sr += tmp[i];
        sg += tmp[i + 1];
        sb += tmp[i + 2];
        n++;
      }
      final o = ((t + y) * width + (l + x)) * 3;
      rgb[o] = _clampByte(sr / n);
      rgb[o + 1] = _clampByte(sg / n);
      rgb[o + 2] = _clampByte(sb / n);
    }
  }
}

/// Blurs every rect in [rects] on the frame. Outside the rects nothing
/// changes. A fractional [feather] fades the blur out at the rect edge.
void blurRects(
  Uint8List rgb,
  int width,
  int height,
  List<MaskRect> rects, {
  int radius = 10,
  double feather = 0.15,
}) {
  for (final rect in rects) {
    final l = (rect.x * width).floor();
    final t = (rect.y * height).floor();
    final r = (rect.right * width).ceil();
    final b = (rect.bottom * height).ceil();
    if (r <= l || b <= t) continue;
    final before = Uint8List.fromList(rgb);
    boxBlurRegion(rgb, width, height, l, t, r, b, radius);
    final featherPx = feather <= 0
        ? 0
        : (feather * math.min(math.max(1, r - l), math.max(1, b - t))).round();
    if (featherPx <= 0) continue;
    for (var y = math.max(0, t); y < math.min(height, b); y++) {
      for (var x = math.max(0, l); x < math.min(width, r); x++) {
        final edge = math.min(
          math.min(x - l, r - 1 - x),
          math.min(y - t, b - 1 - y),
        );
        if (edge >= featherPx) continue;
        final alpha = edge / featherPx;
        final i = (y * width + x) * 3;
        for (var c = 0; c < 3; c++) {
          rgb[i + c] = _clampByte(rgb[i + c] * alpha + before[i + c] * (1 - alpha));
        }
      }
    }
  }
}

double _colourDistance(int r, int g, int b, int r2, int g2, int b2) {
  final dr = r - r2;
  final dg = g - g2;
  final db = b - b2;
  return math.sqrt((dr * dr + dg * dg + db * db).toDouble());
}

/// Background colour estimated from the outer border ring of the frame:
/// per-channel median of the border pixels.
(int, int, int) estimateBorderColour(Uint8List rgb, int width, int height, {int ring = 2}) {
  final rs = <int>[];
  final gs = <int>[];
  final bs = <int>[];
  void add(int x, int y) {
    final i = (y * width + x) * 3;
    rs.add(rgb[i]);
    gs.add(rgb[i + 1]);
    bs.add(rgb[i + 2]);
  }

  for (var y = 0; y < height; y++) {
    final edgeY = y < ring || y >= height - ring;
    if (edgeY) {
      for (var x = 0; x < width; x++) {
        add(x, y);
      }
    } else {
      for (var x = 0; x < math.min(ring, width); x++) {
        add(x, y);
        add(width - 1 - x, y);
      }
    }
  }
  int median(List<int> v) {
    v.sort();
    return v.isEmpty ? 0 : v[v.length ~/ 2];
  }

  return (median(rs), median(gs), median(bs));
}

/// Replaces background-like pixels with [fill]. A pixel is background when
/// its colour is within [threshold] of [bg]. Between [threshold] and
/// [threshold] + [soft] the fill fades in linearly.
void removeBackgroundOnFrame(
  Uint8List rgb,
  int width,
  int height, {
  required (int, int, int) bg,
  (int, int, int) fill = (0, 255, 0),
  double threshold = 60,
  double soft = 30,
}) {
  final total = width * height;
  for (var i = 0; i < total; i++) {
    final o = i * 3;
    final d = _colourDistance(rgb[o], rgb[o + 1], rgb[o + 2], bg.$1, bg.$2, bg.$3);
    if (d >= threshold + soft) continue;
    if (d <= threshold) {
      rgb[o] = fill.$1;
      rgb[o + 1] = fill.$2;
      rgb[o + 2] = fill.$3;
    } else {
      final a = 1 - (d - threshold) / soft;
      rgb[o] = _clampByte(rgb[o] * (1 - a) + fill.$1 * a);
      rgb[o + 1] = _clampByte(rgb[o + 1] * (1 - a) + fill.$2 * a);
      rgb[o + 2] = _clampByte(rgb[o + 2] * (1 - a) + fill.$3 * a);
    }
  }
}

/// Copies [reference] into [frame] inside [rect], with a feathered edge.
/// Used for the object erase temporal fill.
void fillRectFromReference(
  Uint8List frame,
  Uint8List reference,
  int width,
  int height,
  MaskRect rect, {
  int featherPx = 4,
}) {
  if (frame.length != reference.length) return;
  final l = (rect.x * width).floor().clamp(0, width);
  final t = (rect.y * height).floor().clamp(0, height);
  final r = (rect.right * width).ceil().clamp(0, width);
  final b = (rect.bottom * height).ceil().clamp(0, height);
  for (var y = t; y < b; y++) {
    for (var x = l; x < r; x++) {
      final edge = math.min(
        math.min(x - l, r - 1 - x),
        math.min(y - t, b - 1 - y),
      );
      final alpha = featherPx <= 0 ? 1.0 : math.min(1.0, edge / featherPx);
      final i = (y * width + x) * 3;
      for (var c = 0; c < 3; c++) {
        frame[i + c] = _clampByte(frame[i + c] * (1 - alpha) + reference[i + c] * alpha);
      }
    }
  }
}

bool _isSkin(int r, int g, int b) {
  final maxC = math.max(r, math.max(g, b));
  final minC = math.min(r, math.min(g, b));
  return r > 95 && g > 40 && b > 20 && (maxC - minC) > 15 && (r - g) > 15 && r > b;
}

/// Classical face detector: skin-colour mask, connected components, then
/// area and aspect-ratio filters. Returns normalised boxes expanded by 10 %.
/// This is a heuristic, not a trained face detector.
List<MaskRect> detectFaces(Uint8List rgb, int width, int height) {
  final total = width * height;
  final skin = Uint8List(total);
  for (var i = 0; i < total; i++) {
    final o = i * 3;
    if (_isSkin(rgb[o], rgb[o + 1], rgb[o + 2])) skin[i] = 1;
  }
  final visited = Uint8List(total);
  final queue = Int32List(total);
  final boxes = <MaskRect>[];
  final minArea = (total * 0.01).round();
  for (var start = 0; start < total; start++) {
    if (skin[start] != 1 || visited[start] == 1) continue;
    var head = 0, tail = 0;
    queue[tail++] = start;
    visited[start] = 1;
    var minX = width, minY = height, maxX = 0, maxY = 0, area = 0;
    while (head < tail) {
      final idx = queue[head++];
      final x = idx % width;
      final y = idx ~/ width;
      area++;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      if (x > 0 && skin[idx - 1] == 1 && visited[idx - 1] == 0) {
        visited[idx - 1] = 1;
        queue[tail++] = idx - 1;
      }
      if (x < width - 1 && skin[idx + 1] == 1 && visited[idx + 1] == 0) {
        visited[idx + 1] = 1;
        queue[tail++] = idx + 1;
      }
      if (y > 0 && skin[idx - width] == 1 && visited[idx - width] == 0) {
        visited[idx - width] = 1;
        queue[tail++] = idx - width;
      }
      if (y < height - 1 && skin[idx + width] == 1 && visited[idx + width] == 0) {
        visited[idx + width] = 1;
        queue[tail++] = idx + width;
      }
    }
    if (area < minArea) continue;
    final bw = (maxX - minX + 1) / width;
    final bh = (maxY - minY + 1) / height;
    final aspect = (bw * width) / math.max(1, bh * height);
    if (aspect < 0.4 || aspect > 2.5) continue;
    final rect = MaskRect(minX / width, minY / height, bw, bh)
        .expandBy(0.1, width: width, height: height);
    boxes.add(rect.clampUnit());
  }
  return boxes;
}

// ---------------------------------------------------------------------------
// Video I/O
// ---------------------------------------------------------------------------

class MaskProbe {
  const MaskProbe({required this.width, required this.height, required this.fps, required this.durationMs});
  final int width;
  final int height;
  final double fps;
  final int durationMs;
}

String ffprobeSibling(String ffmpegPath) {
  final dir = p.dirname(ffmpegPath);
  final base = p.basename(ffmpegPath);
  final probe = base.replaceAll('ffmpeg', 'ffprobe');
  return base == probe ? p.join(dir, Platform.isWindows ? 'ffprobe.exe' : 'ffprobe') : p.join(dir, probe);
}

Future<MaskProbe> probeMaskVideo(String inputPath, String ffmpegPath) async {
  final ffprobe = ffprobeSibling(ffmpegPath);
  final stream = await Process.run(ffprobe, [
    '-v', 'error', '-select_streams', 'v:0',
    '-show_entries', 'stream=width,height,r_frame_rate:format=duration',
    '-of', 'default=noprint_wrappers=1', inputPath,
  ]);
  if (stream.exitCode != 0) {
    throw StateError('ffprobe failed: ${stream.stderr}');
  }
  final out = stream.stdout.toString();
  int readInt(String key) {
    final m = RegExp('$key=(\\d+)').firstMatch(out);
    return m == null ? 0 : int.parse(m.group(1)!);
  }

  final w = readInt('width');
  final h = readInt('height');
  var fps = 30.0;
  final rate = RegExp(r'r_frame_rate=(\d+)/(\d+)').firstMatch(out);
  if (rate != null) {
    final n = int.parse(rate.group(1)!);
    final d = int.parse(rate.group(2)!);
    if (d > 0 && n > 0) fps = n / d;
  }
  final dur = RegExp(r'duration=([\d.]+)').firstMatch(out);
  final durationMs = dur == null ? 0 : (double.parse(dur.group(1)!) * 1000).round();
  if (w <= 0 || h <= 0) {
    throw StateError('ffprobe returned no video size for $inputPath');
  }
  return MaskProbe(width: w, height: h, fps: fps, durationMs: durationMs);
}

/// Decodes one RGB24 frame at [timeMs].
Future<Uint8List> decodeRgbFrame(String inputPath, String ffmpegPath, int timeMs, int width, int height) async {
  final result = await Process.run(
    ffmpegPath,
    [
      '-v', 'error',
      '-ss', (timeMs / 1000).toStringAsFixed(3),
      '-i', inputPath,
      '-frames:v', '1',
      '-f', 'rawvideo', '-pix_fmt', 'rgb24',
      '-',
    ],
    stdoutEncoding: null,
  );
  final bytes = result.stdout as List<int>;
  if (result.exitCode != 0 || bytes.length < width * height * 3) {
    throw StateError('could not decode a frame at $timeMs ms: ${result.stderr}');
  }
  return Uint8List.fromList(bytes.sublist(0, width * height * 3));
}

/// Detects faces on the video frame at [timeMs] (used by the screen preview).
Future<List<MaskRect>> detectFacesAt(String inputPath, String ffmpegPath, int timeMs) async {
  final probe = await probeMaskVideo(inputPath, ffmpegPath);
  final frame = await decodeRgbFrame(inputPath, ffmpegPath, timeMs, probe.width, probe.height);
  return detectFaces(frame, probe.width, probe.height);
}

/// Options for [exportMasked].
class MaskExportOptions {
  const MaskExportOptions({
    required this.mode,
    this.track,
    this.startMs = 0,
    this.endMs = 0x7fffffff,
    this.referenceMs,
    this.fill = (0, 255, 0),
    this.backgroundThreshold = 60,
    this.blurRadius = 10,
  });

  final MaskMode mode;
  final MaskTrack? track;
  final int startMs;
  final int endMs;
  final int? referenceMs;
  final (int, int, int) fill;
  final double backgroundThreshold;
  final int blurRadius;
}

/// Applies a mask operation to the whole video and writes a new file.
///
/// The source is decoded by FFmpeg to raw RGB24, every frame is processed in
/// Dart, and the frames are encoded back to H.264 with the original audio.
/// The input file is only read. Progress is reported per frame. When
/// [isCancelled] returns true the child processes are killed, the partial
/// output is deleted and false is returned.
Future<bool> exportMasked({
  required String inputPath,
  required String outputPath,
  required String ffmpegPath,
  required MaskExportOptions options,
  void Function(double progress)? onProgress,
  bool Function()? isCancelled,
}) async {
  final probe = await probeMaskVideo(inputPath, ffmpegPath);
  final w = probe.width;
  final h = probe.height;
  final frameSize = w * h * 3;
  final track = options.track ?? MaskTrack.empty;
  Uint8List? reference;
  if (options.mode == MaskMode.erase) {
    reference = await decodeRgbFrame(
      inputPath, ffmpegPath, options.referenceMs ?? 0, w, h,
    );
  }
  final outFile = File(outputPath);
  if (await outFile.exists()) {
    await outFile.delete();
  }
  await outFile.parent.create(recursive: true);

  final decoder = await Process.start(ffmpegPath, [
    '-v', 'error', '-i', inputPath,
    '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-',
  ]);
  final encoder = await Process.start(ffmpegPath, [
    '-y', '-v', 'error',
    '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', '${w}x$h', '-r', probe.fps.toStringAsFixed(3),
    '-i', '-',
    '-i', inputPath,
    '-map', '0:v:0', '-map', '1:a?',
    '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '12', '-pix_fmt', 'yuv420p',
    '-c:a', 'aac', '-b:a', '96k', '-shortest',
    outputPath,
  ]);
  final encErr = StringBuffer();
  final decErr = StringBuffer();
  unawaited(encoder.stderr.transform(utf8.decoder).listen(encErr.write).asFuture<void>());
  unawaited(decoder.stderr.transform(utf8.decoder).listen(decErr.write).asFuture<void>());

  final totalFrames = math.max(1, (probe.durationMs * probe.fps / 1000).round());
  final buffer = BytesBuilder(copy: false);
  var frames = 0;
  var cancelled = false;

  Future<void> processAndWrite(Uint8List frame, int timeMs) async {
    switch (options.mode) {
      case MaskMode.erase:
        final rect = track.rectAt(timeMs);
        if (rect != null && reference != null && timeMs >= options.startMs && timeMs < options.endMs) {
          fillRectFromReference(frame, reference, w, h, rect, featherPx: 4);
        }
      case MaskMode.backgroundRemoval:
        final bg = estimateBorderColour(frame, w, h);
        removeBackgroundOnFrame(
          frame, w, h,
          bg: bg, fill: options.fill, threshold: options.backgroundThreshold,
        );
      case MaskMode.faceBlur:
        final boxes = detectFaces(frame, w, h);
        if (boxes.isNotEmpty) {
          final radius = math.max(6, (w * 0.03).round());
          blurRects(frame, w, h, boxes, radius: radius, feather: 0.12);
        }
      case MaskMode.magicMask:
        final rect = track.rectAt(timeMs);
        if (rect != null && timeMs >= options.startMs && timeMs <= options.endMs) {
          blurRects(frame, w, h, [rect], radius: options.blurRadius, feather: 0.15);
        }
    }
    encoder.stdin.add(frame);
    await encoder.stdin.flush();
  }

  try {
    await for (final chunk in decoder.stdout) {
      buffer.add(chunk);
      if (buffer.length < frameSize) continue;
      final bytes = buffer.takeBytes();
      var off = 0;
      while (bytes.length - off >= frameSize) {
        final frame = Uint8List.fromList(bytes.sublist(off, off + frameSize));
        off += frameSize;
        final timeMs = (frames * 1000 / probe.fps).round();
        await processAndWrite(frame, timeMs);
        frames++;
        onProgress?.call((frames / totalFrames).clamp(0.0, 1.0));
        if (isCancelled?.call() ?? false) {
          cancelled = true;
          break;
        }
      }
      if (off < bytes.length) buffer.add(bytes.sublist(off));
      if (cancelled) break;
    }
  } finally {
    try {
      await encoder.stdin.close();
    } catch (_) {}
    if (cancelled) {
      decoder.kill();
      encoder.kill();
      await decoder.exitCode;
      await encoder.exitCode;
      try {
        if (await outFile.exists()) await outFile.delete();
      } catch (_) {}
    } else {
      final decCode = await decoder.exitCode;
      final encCode = await encoder.exitCode;
      if (decCode != 0) {
        throw StateError('decode failed: ${decErr.toString().trim()}');
      }
      if (encCode != 0) {
        throw StateError('encode failed: ${encErr.toString().trim()}');
      }
    }
  }
  if (cancelled) return false;
  onProgress?.call(1.0);
  if (!await outFile.exists()) {
    throw StateError('export produced no file: $outputPath');
  }
  if (await outFile.length() == 0) {
    throw StateError('export produced an empty file: $outputPath');
  }
  return true;
}

/// Tracks the seed box over time by colour similarity.
///
/// The seed box colour is the mean RGB of its centre patch. At [sampleFps] the
/// video is decoded to RGB frames. For every frame, pixels inside a search
/// window around the previous box (35 % larger) that are within
/// [tolerance] RGB distance of the seed colour are collected. The new box is
/// the 5th..95th percentile range of those pixels, expanded by 10 %. Frames
/// with too few matching pixels keep the previous box. This is a colour
/// tracker: it works for a distinct object colour on a calm background and
/// fails when colours are similar or the scene lighting changes a lot.
Future<List<MaskKeyframe>> trackMask({
  required String videoPath,
  required String ffmpegPath,
  required MaskRect seed,
  int seedTimeMs = 0,
  double sampleFps = 5,
  double tolerance = 60,
  void Function(double progress)? onProgress,
  bool Function()? isCancelled,
}) async {
  final probe = await probeMaskVideo(videoPath, ffmpegPath);
  final w = probe.width;
  final h = probe.height;
  final frameSize = w * h * 3;
  final seedFrame = await decodeRgbFrame(videoPath, ffmpegPath, seedTimeMs, w, h);
  final (tr, tg, tb) = _patchMeanColour(seedFrame, w, h, seed);

  final decoder = await Process.start(ffmpegPath, [
    '-v', 'error', '-i', videoPath,
    '-vf', 'fps=${sampleFps.toStringAsFixed(3)}',
    '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-',
  ]);
  final decErr = StringBuffer();
  unawaited(decoder.stderr.transform(utf8.decoder).listen(decErr.write).asFuture<void>());

  final keyframes = <MaskKeyframe>[];
  final buffer = BytesBuilder(copy: false);
  var frames = 0;
  var previous = seed;
  final totalFrames = math.max(1, (probe.durationMs * sampleFps / 1000).round());
  try {
    await for (final chunk in decoder.stdout) {
      buffer.add(chunk);
      if (buffer.length < frameSize) continue;
      final bytes = buffer.takeBytes();
      var off = 0;
      while (bytes.length - off >= frameSize) {
        final frame = Uint8List.fromList(bytes.sublist(off, off + frameSize));
        off += frameSize;
        final timeMs = (frames * 1000 / sampleFps).round();
        final tracked = _trackOneFrame(frame, w, h, previous, tr, tg, tb, tolerance);
        if (tracked != null) previous = tracked;
        keyframes.add(MaskKeyframe(timeMs: timeMs, rect: previous));
        frames++;
        onProgress?.call((frames / totalFrames).clamp(0.0, 1.0));
        if (isCancelled?.call() ?? false) {
          decoder.kill();
          await decoder.exitCode;
          return const [];
        }
      }
      if (off < bytes.length) buffer.add(bytes.sublist(off));
    }
  } finally {
    try {
      await decoder.exitCode;
    } catch (_) {}
  }
  if (decErr.toString().trim().isNotEmpty && keyframes.isEmpty) {
    throw StateError('track decode failed: ${decErr.toString().trim()}');
  }
  return keyframes;
}

(int, int, int) _patchMeanColour(Uint8List frame, int w, int h, MaskRect seed) {
  final l = (seed.x * w).floor().clamp(0, w - 1);
  final r = (seed.right * w).ceil().clamp(l + 1, w);
  final t = (seed.y * h).floor().clamp(0, h - 1);
  final b = (seed.bottom * h).ceil().clamp(t + 1, h);
  final insetX = math.max(0, ((r - l) * 0.25).round());
  final insetY = math.max(0, ((b - t) * 0.25).round());
  var sr = 0, sg = 0, sb = 0, n = 0;
  for (var y = t + insetY; y < b - insetY; y++) {
    for (var x = l + insetX; x < r - insetX; x++) {
      final i = (y * w + x) * 3;
      sr += frame[i];
      sg += frame[i + 1];
      sb += frame[i + 2];
      n++;
    }
  }
  if (n == 0) {
    final i = ((t + (b - t) ~/ 2) * w + (l + (r - l) ~/ 2)) * 3;
    return (frame[i], frame[i + 1], frame[i + 2]);
  }
  return ((sr / n).round(), (sg / n).round(), (sb / n).round());
}

MaskRect? _trackOneFrame(
  Uint8List frame,
  int w,
  int h,
  MaskRect previous,
  int tr,
  int tg,
  int tb,
  double tolerance,
) {
  final win = previous.expandBy(0.35, minPx: 24, width: w, height: h);
  final l = (win.x * w).floor().clamp(0, w - 1);
  final r = (win.right * w).ceil().clamp(l + 1, w);
  final t = (win.y * h).floor().clamp(0, h - 1);
  final b = (win.bottom * h).ceil().clamp(t + 1, h);
  final xs = <int>[];
  final ys = <int>[];
  for (var y = t; y < b; y++) {
    for (var x = l; x < r; x++) {
      final i = (y * w + x) * 3;
      if (_colourDistance(frame[i], frame[i + 1], frame[i + 2], tr, tg, tb) <= tolerance) {
        xs.add(x);
        ys.add(y);
      }
    }
  }
  final minCount = math.max(12, (w * h * 0.001).round());
  if (xs.length < minCount) return null;
  xs.sort();
  ys.sort();
  final lo = (xs.length * 0.05).floor();
  final hi = math.min(xs.length - 1, (xs.length * 0.95).ceil());
  final x0 = xs[lo];
  final x1 = xs[hi];
  final y0 = ys[lo];
  final y1 = ys[hi];
  final rect = MaskRect(
    x0 / w,
    y0 / h,
    math.max(1, x1 - x0 + 1) / w,
    math.max(1, y1 - y0 + 1) / h,
  );
  return rect.expandBy(0.1, minPx: 4, width: w, height: h).clampUnit();
}
