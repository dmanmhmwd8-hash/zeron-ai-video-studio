import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/features/editor/application/editor_workspace_controller.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/timeline/timeline_geometry.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/timeline/timeline_painter.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart' as ops;
import 'package:zeron_ai_video_studio/timeline/timeline_snapping.dart';

typedef ClipMoveCallback = void Function(
  String clipId,
  String toTrackId,
  int timelineStartMs,
);
typedef ClipTrimCallback = void Function(
  String clipId, {
  int? newStartMs,
  int? newEndMs,
});
typedef TrackButtonCallback = void Function(
  String trackId,
  TrackButtonKind kind,
);

enum _DragMode { none, pan, pinch, move, trimStart, trimEnd }

/// The interactive timeline: a fixed time ruler on top and one custom-painted
/// lane area below, inside a vertical scroll view. One canvas draws every
/// lane, clip, filmstrip tile and waveform — never a widget per clip or per
/// video frame.
///
/// Gestures (the canvas is always left-to-right, also in right-to-left app
/// locales):
/// * drag the ruler or the playhead handle: scrub the playhead
/// * drag a clip body: move it in time and onto compatible tracks, with
///   snapping to clip edges, the playhead and the frame grid
/// * drag a clip edge (handle): trim head or tail, also snapped
/// * pinch with two fingers: zoom around the focal point
/// * drag empty space: scroll horizontally; scroll vertically for more lanes
/// * tap a clip: select it; long-press: add/remove it from the selection
/// * tap a track header button: mute / solo / lock
class TimelineView extends StatefulWidget {
  const TimelineView({
    super.key,
    required this.controller,
    required this.onSeek,
    required this.onMoveClip,
    required this.onTrimClip,
    required this.onTrackButton,
  });

  final EditorWorkspaceController controller;
  final ValueChanged<int> onSeek;
  final ClipMoveCallback onMoveClip;
  final ClipTrimCallback onTrimClip;
  final TrackButtonCallback onTrackButton;

  @override
  State<TimelineView> createState() => _TimelineViewState();
}

class _TimelineViewState extends State<TimelineView> {
  final ValueNotifier<int> _scrollMs = ValueNotifier<int>(0);
  final ScrollController _vertical = ScrollController();

  Size _viewport = Size.zero;
  double _lastPpm = 0;
  bool _tileRequestScheduled = false;

  _DragMode _mode = _DragMode.none;
  double _startScrollMs = 0;
  double _startPpm = 0;
  Offset _startFocal = Offset.zero;
  Offset? _downLocal;
  TimelineClipHit? _dragHit;
  ClipMovePreview? _movePreview;
  ClipTrimPreview? _trimPreview;
  int? _snapMs;

  @override
  void dispose() {
    _scrollMs.dispose();
    _vertical.dispose();
    super.dispose();
  }

  EditorWorkspaceController get _controller => widget.controller;

  double _lanesWidth(Size size) =>
      math.max(0, size.width - TimelineGeometry.headerWidthFor(size.width));

  TimelineGeometry _geo(Size size) {
    return TimelineGeometry(
      project: _controller.project!,
      pixelsPerMs: _controller.pixelsPerMs,
      scrollMs: _scrollMs.value,
      viewportWidth: size.width,
      viewportHeight: math.max(0, size.height - TimelineGeometry.rulerHeight),
      headerWidth: TimelineGeometry.headerWidthFor(size.width),
    );
  }

  int _maxScrollMs(Size size, double pixelsPerSecond) {
    final ppm = pixelsPerSecond / 1000.0;
    final visibleMs = _lanesWidth(size) / ppm;
    final contentMs = _controller.timelineDurationMs + 2000;
    return math.max(0, (contentMs - visibleMs).ceil());
  }

  int _clampScroll(Size size, int ms, [double? pixelsPerSecond]) {
    final max = _maxScrollMs(
      size,
      pixelsPerSecond ?? _controller.pixelsPerSecond,
    );
    return ms.clamp(0, max).toInt();
  }

  void _scheduleTileRequest() {
    if (_tileRequestScheduled) return;
    _tileRequestScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tileRequestScheduled = false;
      if (mounted) _requestVisibleTiles();
    });
  }

  /// Asks the media cache for every filmstrip tile and waveform that is
  /// visible right now. Cached, loading and failed keys return immediately.
  void _requestVisibleTiles() {
    final controller = _controller;
    final project = controller.project;
    if (project == null ||
        _viewport.width <= 0 ||
        _viewport.height <= TimelineGeometry.rulerHeight) {
      return;
    }
    final geo = _geo(_viewport);
    final vOffset = _vertical.hasClients ? _vertical.offset : 0.0;
    final visL = geo.headerWidth;
    final visR = geo.viewportWidth;
    final lanesHeight = _viewport.height - TimelineGeometry.rulerHeight;
    final cache = controller.mediaCache;
    const tileW = 72.0;

    for (final lane in geo.lanes) {
      final top = lane.top - vOffset;
      final inView = top + lane.height > 0 && top < lanesHeight;
      if (!inView) continue;
      for (final clip in lane.track.clips) {
        final ref = clip.sourceRef;
        final media = ref == null ? null : project.mediaById(ref);
        if (media == null) continue;
        final path = controller.pathFor(media);
        if (path == null) continue;
        if (media.isVisual) {
          final left = geo.xForTime(clip.timelineStartMs);
          final right = geo.xForTime(clip.timelineEndMs);
          if (right >= visL && left <= visR) {
            final still = media.type == MediaType.image;
            final maxSource = clip.startInSourceMs + clip.durationMs - 1;
            final firstK = math.max(0, ((visL - left) / tileW).floor());
            final lastK = math.min(600, ((visR - left) / tileW).ceil());
            for (var k = firstK; k <= lastK; k++) {
              if (left + k * tileW >= right) break;
              final centerMs =
                  clip.timelineStartMs +
                  (((k + 0.5) * tileW) / geo.pixelsPerMs).round();
              final rawSource =
                  clip.startInSourceMs +
                  ((centerMs - clip.timelineStartMs) * clip.speed).round();
              unawaited(
                cache.requestTile(
                  mediaId: media.id,
                  filePath: path,
                  rawSourceMs: rawSource,
                  maxSourceMs: maxSource,
                  stillImage: still,
                ),
              );
            }
          }
        }
        if (lane.track.type == TrackType.audio && media.hasAudio) {
          unawaited(
            cache.requestWaveform(
              mediaId: media.id,
              filePath: path,
              durationMs: media.durationMs,
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return ListenableBuilder(
      listenable: Listenable.merge([controller, _scrollMs]),
      builder: (context, _) {
        final project = controller.project;
        if (project == null) return const SizedBox.shrink();
        final palette = TimelinePalette.of(
          Theme.of(context).colorScheme,
          accent: AppColors.playhead,
        );
        return LayoutBuilder(
          builder: (context, constraints) {
            final size = Size(constraints.maxWidth, constraints.maxHeight);
            _viewport = size;
            // Keep the centre of the visible lanes fixed when the zoom changed
            // from the toolbar buttons (pinch zoom sets _lastPpm itself).
            final ppm = controller.pixelsPerSecond;
            if (_lastPpm > 0 &&
                (ppm - _lastPpm).abs() > 0.001 &&
                size.width > 0) {
              final header = TimelineGeometry.headerWidthFor(size.width);
              final centerOffset = math.max(0.0, size.width - header) / 2;
              final centerTime =
                  _scrollMs.value + centerOffset / (_lastPpm / 1000);
              final newScroll = centerTime - centerOffset / (ppm / 1000);
              _lastPpm = ppm;
              final target = _clampScroll(size, newScroll.round(), ppm);
              // Notify after the frame: setting the notifier during layout is
              // not allowed, and zoom changes now come from desktop shortcuts.
              if (target != _scrollMs.value) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) _scrollMs.value = target;
                });
              }
            } else {
              _lastPpm = ppm;
            }
            _scheduleTileRequest();
            return _buildBody(context, size, project, palette);
          },
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    Size size,
    Project project,
    TimelinePalette palette,
  ) {
    final controller = _controller;
    final headerWidth = TimelineGeometry.headerWidthFor(size.width);
    final mediaMap = <String, MediaSource>{
      for (final media in project.mediaSources) media.id: media,
    };
    final lanesHeight = math.max(
      0.0,
      size.height - TimelineGeometry.rulerHeight,
    );
    final geo = _geo(size);
    final contentHeight = math.max(lanesHeight, geo.contentHeight);

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          SizedBox(
            height: TimelineGeometry.rulerHeight,
            child: GestureDetector(
              key: const ValueKey('editorTimelineRuler'),
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) => _scrubTo(size, details.localPosition.dx),
              onPanStart: (details) => _scrubTo(size, details.localPosition.dx),
              onPanUpdate: (details) =>
                  _scrubTo(size, details.localPosition.dx),
              child: ValueListenableBuilder<int>(
                valueListenable: _scrollMs,
                builder: (context, scroll, _) => CustomPaint(
                  size: Size(size.width, TimelineGeometry.rulerHeight),
                  painter: TimelineRulerPainter(
                    pixelsPerMs: controller.pixelsPerMs,
                    scrollMs: scroll,
                    viewportWidth: size.width,
                    headerWidth: headerWidth,
                    playheadMs: controller.playheadMs,
                    palette: palette,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Listener(
              // Remembers where the finger went down: the scale gesture only
              // starts after the pan slop, so its first focal point is already
              // a few pixels away from the touch. Hit testing and drag deltas
              // use the touch-down point instead, so grabbing a trim handle
              // trims even when the slop is wider than the handle.
              onPointerDown: (event) => _downLocal = event.localPosition,
              child: GestureDetector(
                key: const ValueKey('editorTimelineLanes'),
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) => _handleTap(size, details.localPosition),
                onLongPressStart: (details) =>
                    _handleLongPress(size, details.localPosition),
                onScaleStart: (details) => _onScaleStart(size, details),
                onScaleUpdate: (details) => _onScaleUpdate(size, details),
                onScaleEnd: (details) => _onScaleEnd(size),
                child: SingleChildScrollView(
                  controller: _vertical,
                  child: ValueListenableBuilder<int>(
                    valueListenable: _scrollMs,
                    builder: (context, scroll, _) {
                      return CustomPaint(
                        key: const ValueKey('editorTimelineCanvas'),
                        size: Size(size.width, contentHeight),
                        painter: TimelinePainter(
                          project: project,
                          pixelsPerMs: controller.pixelsPerMs,
                          scrollMs: scroll,
                          viewportWidth: size.width,
                          headerWidth: headerWidth,
                          playheadMs: controller.playheadMs,
                          selectedClipIds: controller.selectedClipIds,
                          palette: palette,
                          cache: controller.mediaCache,
                          mediaMap: mediaMap,
                          movePreview: _movePreview,
                          trimPreview: _trimPreview,
                          snapMs: _snapMs,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Ruler scrub
  // ---------------------------------------------------------------------------

  void _scrubTo(Size size, double x) {
    final controller = _controller;
    if (controller.project == null) return;
    final geo = _geo(size);
    final ms = geo.timeForX(x.clamp(geo.headerWidth, size.width));
    widget.onSeek(
      ms.clamp(0, math.max(0, controller.timelineDurationMs)).toInt(),
    );
  }

  // ---------------------------------------------------------------------------
  // Tap and long-press
  // ---------------------------------------------------------------------------

  void _handleTap(Size size, Offset p) {
    final controller = _controller;
    if (controller.project == null) return;
    final geo = _geo(size);
    final vOffset = _vertical.hasClients ? _vertical.offset : 0.0;
    final button = geo.hitHeaderButton(p, verticalOffset: vOffset);
    if (button != null) {
      widget.onTrackButton(button.trackId, button.kind);
      return;
    }
    final hit = geo.hitClip(p, verticalOffset: vOffset);
    if (hit != null) {
      controller.selectClip(hit.clip.id);
      return;
    }
    if (!geo.isInHeader(p)) controller.clearSelection();
  }

  void _handleLongPress(Size size, Offset p) {
    final controller = _controller;
    if (controller.project == null) return;
    final geo = _geo(size);
    final vOffset = _vertical.hasClients ? _vertical.offset : 0.0;
    final hit = geo.hitClip(p, verticalOffset: vOffset);
    if (hit == null) return;
    HapticFeedback.selectionClick();
    controller.toggleSelection(hit.clip.id);
  }

  // ---------------------------------------------------------------------------
  // Scale gestures: pan, move, trim, pinch zoom
  // ---------------------------------------------------------------------------

  void _onScaleStart(Size size, ScaleStartDetails details) {
    final controller = _controller;
    _movePreview = null;
    _trimPreview = null;
    _snapMs = null;
    _dragHit = null;
    _mode = _DragMode.none;
    if (controller.project == null) return;

    final geo = _geo(size);
    final vOffset = _vertical.hasClients ? _vertical.offset : 0.0;
    _startScrollMs = _scrollMs.value.toDouble();
    _startPpm = controller.pixelsPerSecond;
    final down = details.pointerCount >= 2
        ? details.localFocalPoint
        : (_downLocal ?? details.localFocalPoint);
    _startFocal = down;

    if (details.pointerCount >= 2) {
      _mode = _DragMode.pinch;
      return;
    }
    if (geo.isInHeader(down)) return;
    final hit = geo.hitClip(down, verticalOffset: vOffset);
    if (hit == null) {
      _mode = _DragMode.pan;
      return;
    }
    final track = geo.lanes[hit.trackIndex].track;
    if (!controller.selectedClipIds.contains(hit.clip.id)) {
      controller.selectClip(hit.clip.id);
    }
    if (track.locked) return;
    _dragHit = hit;
    if (hit.part == ClipHitPart.startHandle) {
      _mode = _DragMode.trimStart;
    } else if (hit.part == ClipHitPart.endHandle) {
      _mode = _DragMode.trimEnd;
    } else {
      _mode = _DragMode.move;
    }
    setState(() {});
  }

  void _onScaleUpdate(Size size, ScaleUpdateDetails details) {
    final controller = _controller;
    final project = controller.project;
    if (project == null) return;

    if (details.pointerCount >= 2 || _mode == _DragMode.pinch) {
      if (_mode != _DragMode.pinch) {
        _mode = _DragMode.pinch;
        _startScrollMs = _scrollMs.value.toDouble();
        _startPpm = controller.pixelsPerSecond;
        _startFocal = details.localFocalPoint;
      }
      final geo = _geo(size);
      final newPpm = (_startPpm * details.scale).clamp(
        EditorWorkspaceController.minPixelsPerSecond,
        EditorWorkspaceController.maxPixelsPerSecond,
      );
      final focalTime =
          _startScrollMs +
          (_startFocal.dx - geo.headerWidth) / (_startPpm / 1000);
      final newScroll =
          focalTime -
          (details.localFocalPoint.dx - geo.headerWidth) / (newPpm / 1000);
      _lastPpm = newPpm;
      _scrollMs.value = _clampScroll(size, newScroll.round(), newPpm);
      controller.setPixelsPerSecond(newPpm);
      return;
    }

    final geo = _geo(size);
    final ppm = controller.pixelsPerMs;
    final dxFromStart = details.localFocalPoint.dx - _startFocal.dx;

    switch (_mode) {
      case _DragMode.pan:
        _scrollMs.value = _clampScroll(
          size,
          (_startScrollMs - dxFromStart / ppm).round(),
        );
      case _DragMode.move:
        _updateMovePreview(geo, details.localFocalPoint, dxFromStart, ppm);
      case _DragMode.trimStart:
      case _DragMode.trimEnd:
        _updateTrimPreview(geo, details.localFocalPoint.dx);
      case _DragMode.none:
      case _DragMode.pinch:
        break;
    }
  }

  void _updateMovePreview(
    TimelineGeometry geo,
    Offset focal,
    double dxFromStart,
    double ppm,
  ) {
    final controller = _controller;
    final project = controller.project!;
    final hit = _dragHit;
    if (hit == null) return;
    final clip = hit.clip;
    final rawStart = math.max(
      0,
      clip.timelineStartMs + (dxFromStart / ppm).round(),
    );
    final snapContext = TimelineSnapContext.forProject(
      project,
      playheadMs: controller.playheadMs,
      excludeClipIds: {clip.id},
    );
    final snapped = snapContext.snapClipMove(
      rawStartMs: rawStart,
      durationMs: clip.timelineDurationMs,
    );
    final start = math.max(0, snapped.timeMs);

    // Target lane under the pointer, or the source lane when the pointer is
    // over a lane that does not take this clip type (or is locked).
    var targetIndex = hit.trackIndex;
    final vOffset = _vertical.hasClients ? _vertical.offset : 0.0;
    final hovered = geo.laneAtViewportY(focal.dy, verticalOffset: vOffset);
    if (hovered != null) {
      final candidate = hovered.track;
      if (!candidate.locked && ops.trackAcceptsClip(project, candidate, clip)) {
        targetIndex = hovered.index;
      }
    }
    final targetTrack = geo.lanes[targetIndex].track;
    final valid = _isPlacementValid(
      project,
      targetTrack,
      clip,
      start,
      ignoreClipId: clip.id,
    );
    final snap = snapped.snapped && snapped.kind != SnapKind.frameGrid
        ? snapped.timeMs
        : null;
    if (_movePreview?.targetTrackIndex == targetIndex &&
        _movePreview?.timelineStartMs == start &&
        _movePreview?.valid == valid &&
        _snapMs == snap) {
      return;
    }
    setState(() {
      _movePreview = ClipMovePreview(
        clipId: clip.id,
        targetTrackIndex: targetIndex,
        timelineStartMs: start,
        valid: valid,
      );
      _snapMs = snap;
    });
  }

  bool _isPlacementValid(
    Project project,
    TimelineTrack target,
    TimelineClip clip,
    int start, {
    required String ignoreClipId,
  }) {
    if (!ops.trackAcceptsClip(project, target, clip)) return false;
    if (ops.isPrimaryVideoTrack(project, target)) {
      final end = start + clip.timelineDurationMs;
      for (final other in target.clips) {
        if (other.id == ignoreClipId) continue;
        if (start < other.timelineEndMs && end > other.timelineStartMs) {
          return false;
        }
      }
    }
    return true;
  }

  void _updateTrimPreview(TimelineGeometry geo, double focalX) {
    final controller = _controller;
    final project = controller.project!;
    final hit = _dragHit;
    if (hit == null) return;
    final clip = hit.clip;
    final frame = frameDurationMs(project.settings.fps);
    final frameStep = frame <= 0 ? 33 : frame;
    final rawEdge = geo.timeForX(focalX);
    final ref = clip.sourceRef;
    final media = ref == null ? null : project.mediaById(ref);

    late final SnapResult snapped;
    if (_mode == _DragMode.trimStart) {
      final maxBySource = clip.startInSourceMs / clip.speed;
      final minMs = math.max(0, (clip.timelineStartMs - maxBySource).floor());
      final maxMs = clip.timelineEndMs - frameStep;
      snapped = snapTrimEdge(
        project,
        rawEdgeMs: rawEdge,
        trimmedClipId: clip.id,
        playheadMs: controller.playheadMs,
        minMs: math.min(minMs, maxMs),
        maxMs: maxMs,
      );
      final value = snapped.timeMs;
      if (_trimPreview?.newStartMs == value) return;
      setState(() {
        _trimPreview = ClipTrimPreview(clipId: clip.id, newStartMs: value);
        _snapMs = snapped.snapped && snapped.kind != SnapKind.frameGrid
            ? snapped.timeMs
            : null;
      });
    } else {
      final minMs = clip.timelineStartMs + frameStep;
      int? maxMs;
      final mediaDuration = media?.durationMs;
      if (mediaDuration != null && mediaDuration > clip.startInSourceMs) {
        maxMs =
            clip.timelineStartMs +
            ((mediaDuration - clip.startInSourceMs) / clip.speed).floor();
      }
      snapped = snapTrimEdge(
        project,
        rawEdgeMs: rawEdge,
        trimmedClipId: clip.id,
        playheadMs: controller.playheadMs,
        minMs: minMs,
        maxMs: maxMs,
      );
      final value = snapped.timeMs;
      if (_trimPreview?.newEndMs == value) return;
      setState(() {
        _trimPreview = ClipTrimPreview(clipId: clip.id, newEndMs: value);
        _snapMs = snapped.snapped && snapped.kind != SnapKind.frameGrid
            ? snapped.timeMs
            : null;
      });
    }
  }

  void _onScaleEnd(Size size) {
    final controller = _controller;
    final project = controller.project;
    final mode = _mode;
    final move = _movePreview;
    final trim = _trimPreview;
    _mode = _DragMode.none;
    _downLocal = null;
    if (project != null) {
      if (mode == _DragMode.move && move != null) {
        final location = ops.findClip(project, move.clipId);
        if (location != null && move.valid && project.tracks.isNotEmpty) {
          final targetIndex = move.targetTrackIndex
              .clamp(0, project.tracks.length - 1)
              .toInt();
          final targetTrack = project.tracks[targetIndex];
          final changed =
              location.clip.timelineStartMs != move.timelineStartMs ||
              location.track.id != targetTrack.id;
          if (changed) {
            widget.onMoveClip(
              move.clipId,
              targetTrack.id,
              move.timelineStartMs,
            );
          }
        }
      } else if (mode == _DragMode.trimStart && trim?.newStartMs != null) {
        final location = ops.findClip(project, trim!.clipId);
        if (location != null &&
            location.clip.timelineStartMs != trim.newStartMs) {
          widget.onTrimClip(trim.clipId, newStartMs: trim.newStartMs);
        }
      } else if (mode == _DragMode.trimEnd && trim?.newEndMs != null) {
        final location = ops.findClip(project, trim!.clipId);
        if (location != null && location.clip.timelineEndMs != trim.newEndMs) {
          widget.onTrimClip(trim.clipId, newEndMs: trim.newEndMs);
        }
      }
    }
    if (_movePreview != null ||
        _trimPreview != null ||
        _snapMs != null ||
        _dragHit != null) {
      setState(() {
        _movePreview = null;
        _trimPreview = null;
        _snapMs = null;
        _dragHit = null;
      });
    }
  }
}
