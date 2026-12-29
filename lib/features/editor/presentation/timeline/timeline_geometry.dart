import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Which part of a clip a pointer hits.
enum ClipHitPart { body, startHandle, endHandle }

/// One clip under a pointer.
class TimelineClipHit {
  const TimelineClipHit({
    required this.trackIndex,
    required this.clip,
    required this.rect,
    required this.part,
  });

  final int trackIndex;
  final TimelineClip clip;
  final Rect rect;
  final ClipHitPart part;
}

/// Buttons in a track header.
enum TrackButtonKind { mute, solo, lock }

/// One track header button under a pointer.
class TrackButtonHit {
  const TrackButtonHit({required this.trackIndex, required this.trackId, required this.kind, required this.rect});

  final int trackIndex;
  final String trackId;
  final TrackButtonKind kind;
  final Rect rect;
}

/// Vertical placement of one track lane.
class TimelineTrackLayout {
  const TimelineTrackLayout({required this.index, required this.track, required this.top, required this.height});

  final int index;
  final TimelineTrack track;

  /// Top of the lane in content coordinates (0 = first lane).
  final double top;
  final double height;

  double get bottom => top + height;
}

/// One tick of the time ruler.
class TimelineTick {
  const TimelineTick({required this.timeMs, required this.major, required this.x});

  final int timeMs;
  final bool major;

  /// X position relative to the timeline canvas.
  final double x;
}

/// Pure layout math for the timeline canvas: where every lane, clip, handle,
/// track header button, ruler tick and the playhead sit for a given zoom and
/// scroll offset. Used by the painter, the gesture handler and the tests, so
/// drawn pixels and hit areas can never drift apart.
///
/// The time axis always runs left to right, in both left-to-right and
/// right-to-left app locales; the canvas is wrapped in an explicit LTR
/// direction by the view.
class TimelineGeometry {
  TimelineGeometry({
    required this.project,
    required this.pixelsPerMs,
    required this.scrollMs,
    required this.viewportWidth,
    required this.viewportHeight,
    required this.headerWidth,
  }) : lanes = _buildLanes(project);

  static const double rulerHeight = 30;
  static const double trackGap = 2;
  static const double clipVerticalInset = 4;
  static const double handleWidth = 16;
  static const double minLaneHeight = 52;
  static const double maxLaneHeight = 96;
  static const double defaultLaneHeight = 68;
  static const double headerButtonSize = 24;
  static const double _headerPadX = 8;
  static const double _headerButtonGap = 4;

  final Project project;
  final double pixelsPerMs;
  final int scrollMs;
  final double viewportWidth;
  final double viewportHeight;
  final double headerWidth;
  final List<TimelineTrackLayout> lanes;

  static List<TimelineTrackLayout> _buildLanes(Project project) {
    final result = <TimelineTrackLayout>[];
    var y = 0.0;
    for (var i = 0; i < project.tracks.length; i++) {
      final track = project.tracks[i];
      final height = (track.height ?? defaultLaneHeight).clamp(minLaneHeight, maxLaneHeight).toDouble();
      result.add(TimelineTrackLayout(index: i, track: track, top: y, height: height));
      y += height + trackGap;
    }
    return result;
  }

  /// Header width that fits a phone screen and a tablet.
  static double headerWidthFor(double viewportWidth) => viewportWidth < 480 ? 112 : 148;

  /// Total height of all lanes (content coordinates).
  double get contentHeight => lanes.isEmpty ? 0 : lanes.last.bottom;

  /// X position of a timeline time.
  double xForTime(num ms) => headerWidth + (ms - scrollMs) * pixelsPerMs;

  /// Timeline time under an X position (rounded to milliseconds).
  int timeForX(double x) => (scrollMs + (x - headerWidth) / pixelsPerMs).round();

  /// First visible timeline time.
  double get visibleStartMs => scrollMs.toDouble();

  /// Last visible timeline time.
  double get visibleEndMs => scrollMs + math.max(0, viewportWidth - headerWidth) / pixelsPerMs;

  /// Paint area of the lanes (right of the headers).
  Rect get clipArea => Rect.fromLTRB(headerWidth, 0, viewportWidth, contentHeight);

  /// Lane rectangle in content coordinates.
  Rect laneRect(TimelineTrackLayout lane) => Rect.fromLTWH(0, lane.top, viewportWidth, lane.height);

  /// Lane rectangle in viewport coordinates of the lanes scroll view.
  Rect laneViewportRect(TimelineTrackLayout lane, double verticalOffset) =>
      Rect.fromLTWH(0, lane.top - verticalOffset, viewportWidth, lane.height);

  /// Clip block in content coordinates.
  Rect clipRectFor(TimelineTrackLayout lane, TimelineClip clip) {
    final left = xForTime(clip.timelineStartMs);
    final right = xForTime(clip.timelineEndMs);
    return Rect.fromLTRB(left, lane.top + clipVerticalInset, math.max(left + 2, right), lane.bottom - clipVerticalInset);
  }

  /// Clip block in viewport coordinates of the lanes scroll view.
  Rect clipViewportRect(TimelineTrackLayout lane, TimelineClip clip, double verticalOffset) {
    final left = xForTime(clip.timelineStartMs);
    final right = xForTime(clip.timelineEndMs);
    return Rect.fromLTRB(
      left,
      lane.top - verticalOffset + clipVerticalInset,
      math.max(left + 2, right),
      lane.bottom - verticalOffset - clipVerticalInset,
    );
  }

  /// X position of the playhead.
  double playheadX(int playheadMs) => xForTime(playheadMs);

  /// Clip under [p] (viewport coordinates of the lanes area). Clips later in
  /// the list are drawn on top, so they are tested first.
  TimelineClipHit? hitClip(Offset p, {double verticalOffset = 0}) {
    if (p.dx < headerWidth) {
      // Clip blocks never extend under the header, but a block scrolled
      // partly behind the header is still visible from headerWidth on.
      p = Offset(headerWidth + 0.001, p.dy);
    }
    for (var i = lanes.length - 1; i >= 0; i--) {
      final lane = lanes[i];
      final top = lane.top - verticalOffset;
      if (p.dy < top || p.dy > top + lane.height) continue;
      for (var c = lane.track.clips.length - 1; c >= 0; c--) {
        final clip = lane.track.clips[c];
        final rect = clipViewportRect(lane, clip, verticalOffset);
        final visible = rect.left < headerWidth ? Rect.fromLTRB(headerWidth, rect.top, rect.right, rect.bottom) : rect;
        if (visible.right <= headerWidth || !visible.contains(p)) continue;
        final ClipHitPart part;
        final handle = math.min(handleWidth, visible.width / 3);
        if (visible.width >= 30 && p.dx <= visible.left + handle) {
          part = ClipHitPart.startHandle;
        } else if (visible.width >= 30 && p.dx >= visible.right - handle) {
          part = ClipHitPart.endHandle;
        } else {
          part = ClipHitPart.body;
        }
        return TimelineClipHit(trackIndex: i, clip: clip, rect: rect, part: part);
      }
    }
    return null;
  }

  /// Lane whose row contains viewport Y [y], or null.
  TimelineTrackLayout? laneAtViewportY(double y, {double verticalOffset = 0}) {
    for (final lane in lanes) {
      final top = lane.top - verticalOffset;
      if (y >= top && y < top + lane.height) return lane;
    }
    return null;
  }

  /// Header buttons of [lane] in viewport coordinates.
  List<TrackButtonHit> headerButtons(TimelineTrackLayout lane, {double verticalOffset = 0}) {
    final top = lane.top - verticalOffset;
    const size = headerButtonSize;
    final y = top + lane.height - size - 6;
    final hits = <TrackButtonHit>[];
    var x = _headerPadX;
    for (final kind in TrackButtonKind.values) {
      hits.add(
        TrackButtonHit(
          trackIndex: lane.index,
          trackId: lane.track.id,
          kind: kind,
          rect: Rect.fromLTWH(x, y, size, size),
        ),
      );
      x += size + _headerButtonGap;
    }
    return hits;
  }

  /// Header button under [p], or null.
  TrackButtonHit? hitHeaderButton(Offset p, {double verticalOffset = 0}) {
    if (p.dx >= headerWidth) return null;
    for (final lane in lanes) {
      final top = lane.top - verticalOffset;
      if (p.dy < top || p.dy >= top + lane.height) continue;
      for (final button in headerButtons(lane, verticalOffset: verticalOffset)) {
        if (button.rect.contains(p)) return button;
      }
      return null;
    }
    return null;
  }

  /// True when [p] is inside the header column.
  bool isInHeader(Offset p) => p.dx < headerWidth;

  /// Major ruler ticks and the offset of minor ticks for the current zoom.
  ({List<TimelineTick> ticks, int majorStepMs}) rulerTicks() => TimelineRuler(
    pixelsPerMs: pixelsPerMs,
    scrollMs: scrollMs,
    viewportWidth: viewportWidth,
    headerWidth: headerWidth,
  ).ticks();
}

/// Tick math for the fixed time ruler. Depends only on zoom, scroll and width.
class TimelineRuler {
  const TimelineRuler({
    required this.pixelsPerMs,
    required this.scrollMs,
    required this.viewportWidth,
    required this.headerWidth,
  });

  final double pixelsPerMs;
  final int scrollMs;
  final double viewportWidth;
  final double headerWidth;

  double xForTime(num ms) => headerWidth + (ms - scrollMs) * pixelsPerMs;

  double get visibleEndMs => scrollMs + math.max(0, viewportWidth - headerWidth) / pixelsPerMs;

  ({List<TimelineTick> ticks, int majorStepMs}) ticks() {
    const steps = <int>[100, 250, 500, 1000, 2000, 5000, 10000, 15000, 30000, 60000, 120000, 300000, 600000];
    var majorStep = steps.last;
    for (final step in steps) {
      if (step * pixelsPerMs >= 72) {
        majorStep = step;
        break;
      }
    }
    final minorStep = majorStep >= 500 ? majorStep ~/ 5 : 0;
    final step = minorStep > 0 ? minorStep : majorStep;
    final endMs = visibleEndMs + step;
    final start = math.max(0, (scrollMs ~/ step) * step);
    final ticks = <TimelineTick>[];
    for (var t = start; t <= endMs; t += step) {
      final isMajor = t % majorStep == 0;
      final x = xForTime(t);
      if (x < headerWidth - 1) continue;
      ticks.add(TimelineTick(timeMs: t, major: isMajor, x: x));
    }
    return (ticks: ticks, majorStepMs: majorStep);
  }
}
