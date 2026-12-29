import 'dart:math' as math;

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/features/editor/application/editor_media_cache.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/editor_labels.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/timeline/timeline_geometry.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart' show clipText;

/// Colours the timeline painters need, passed explicitly so painting never
/// reads a [BuildContext].
class TimelinePalette {
  const TimelinePalette({
    required this.accent,
    required this.background,
    required this.surface,
    required this.surfaceHigh,
    required this.surfaceHighest,
    required this.outline,
    required this.outlineSoft,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.warning,
    required this.error,
    required this.playhead,
  });

  factory TimelinePalette.of(ColorScheme scheme, {Color accent = AppColors.playhead}) {
    return TimelinePalette(
      accent: scheme.primary,
      background: AppColors.background,
      surface: AppColors.surface,
      surfaceHigh: AppColors.surfaceHigh,
      surfaceHighest: AppColors.surfaceHighest,
      outline: AppColors.outline,
      outlineSoft: AppColors.outlineSoft,
      textPrimary: AppColors.textPrimary,
      textSecondary: AppColors.textSecondary,
      textTertiary: AppColors.textTertiary,
      warning: AppColors.warning,
      error: AppColors.error,
      playhead: accent,
    );
  }

  final Color accent;
  final Color background;
  final Color surface;
  final Color surfaceHigh;
  final Color surfaceHighest;
  final Color outline;
  final Color outlineSoft;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color warning;
  final Color error;
  final Color playhead;
}

/// Ghost of a clip being dragged to a new position or track.
class ClipMovePreview {
  const ClipMovePreview({
    required this.clipId,
    required this.targetTrackIndex,
    required this.timelineStartMs,
    required this.valid,
  });

  final String clipId;
  final int targetTrackIndex;
  final int timelineStartMs;

  /// False when dropping here would be rejected (overlap on the main track).
  final bool valid;
}

/// Edge being dragged while trimming a clip.
class ClipTrimPreview {
  const ClipTrimPreview({required this.clipId, this.newStartMs, this.newEndMs});

  final String clipId;
  final int? newStartMs;
  final int? newEndMs;
}

/// Paints the lanes, clip blocks (with filmstrip tiles and waveforms), track
/// headers with their buttons, drag previews and the playhead.
///
/// One canvas draws every lane and clip: there is no widget per clip or per
/// video frame. Newly decoded tiles and computed waveforms arrive through the
/// `repaint` listenable ([EditorMediaCache]), so the canvas repaints without
/// rebuilding the widget tree.
class TimelinePainter extends CustomPainter {
  TimelinePainter({
    required this.project,
    required this.pixelsPerMs,
    required this.scrollMs,
    required this.viewportWidth,
    required this.headerWidth,
    required this.playheadMs,
    required this.selectedClipIds,
    required this.palette,
    required this.cache,
    required this.mediaMap,
    this.movePreview,
    this.trimPreview,
    this.snapMs,
  }) : super(repaint: cache);

  static const double _tileWidth = 72;

  final Project project;
  final double pixelsPerMs;
  final int scrollMs;
  final double viewportWidth;
  final double headerWidth;
  final int playheadMs;
  final Set<String> selectedClipIds;
  final TimelinePalette palette;
  final EditorMediaCache cache;
  final Map<String, MediaSource> mediaMap;
  final ClipMovePreview? movePreview;
  final ClipTrimPreview? trimPreview;
  final int? snapMs;

  @override
  void paint(Canvas canvas, Size size) {
    final geo = TimelineGeometry(
      project: project,
      pixelsPerMs: pixelsPerMs,
      scrollMs: scrollMs,
      viewportWidth: viewportWidth,
      viewportHeight: size.height,
      headerWidth: headerWidth,
    );
    final clipArea = Rect.fromLTRB(headerWidth, 0, viewportWidth, size.height);
    canvas.drawRect(Offset.zero & Size(viewportWidth, size.height), Paint()..color = palette.background);

    // Lane backgrounds.
    for (final lane in geo.lanes) {
      final rect = Rect.fromLTWH(headerWidth, lane.top, viewportWidth - headerWidth, lane.height);
      canvas.drawRect(
        rect,
        Paint()..color = lane.index.isEven ? palette.surface : palette.surfaceHighest.withValues(alpha: 0.55),
      );
      canvas.drawRect(
        Rect.fromLTWH(headerWidth, lane.bottom, viewportWidth - headerWidth, TimelineGeometry.trackGap),
        Paint()..color = palette.background,
      );
    }

    // Grid lines at major ruler ticks.
    final ticks = geo.rulerTicks().ticks.where((t) => t.major);
    final gridPaint = Paint()
      ..color = palette.outlineSoft.withValues(alpha: 0.8)
      ..strokeWidth = 1;
    for (final tick in ticks) {
      canvas.drawLine(Offset(tick.x, 0), Offset(tick.x, geo.contentHeight), gridPaint);
    }

    // Clips.
    canvas.save();
    canvas.clipRect(clipArea);
    for (final lane in geo.lanes) {
      for (final clip in lane.track.clips) {
        _paintClip(canvas, geo, lane, clip, mediaMap[clip.sourceRef]);
      }
    }

    // Move ghost.
    final move = movePreview;
    if (move != null && geo.lanes.isNotEmpty) {
      final clip = _findClip(move.clipId);
      if (clip != null) {
        final lane = geo.lanes[move.targetTrackIndex.clamp(0, geo.lanes.length - 1).toInt()];
        final left = geo.xForTime(move.timelineStartMs);
        final right = geo.xForTime(move.timelineStartMs + clip.timelineDurationMs);
        final rect = Rect.fromLTRB(left, lane.top + TimelineGeometry.clipVerticalInset, math.max(left + 3, right), lane.bottom - TimelineGeometry.clipVerticalInset);
        final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(7));
        final color = move.valid ? palette.accent : palette.error;
        canvas.drawRRect(rrect, Paint()..color = color.withValues(alpha: 0.3));
        canvas.drawRRect(
          rrect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = color,
        );
      }
    }

    // Trim edge.
    final trim = trimPreview;
    if (trim != null) {
      final lane = _laneOfClip(geo, trim.clipId);
      final edgeMs = trim.newStartMs ?? trim.newEndMs;
      if (lane != null && edgeMs != null) {
        final x = geo.xForTime(edgeMs);
        canvas.drawRect(
          Rect.fromLTWH(x - 1.25, lane.top + TimelineGeometry.clipVerticalInset, 2.5, lane.height - TimelineGeometry.clipVerticalInset * 2),
          Paint()..color = palette.accent,
        );
      }
    }

    // Snap indicator.
    final snap = snapMs;
    if (snap != null) {
      final x = geo.xForTime(snap);
      canvas.drawRect(Rect.fromLTWH(x - 0.75, 0, 1.5, size.height), Paint()..color = palette.warning.withValues(alpha: 0.9));
    }
    canvas.restore();

    // Track headers (drawn after clips so blocks scrolled left stay behind).
    for (final lane in geo.lanes) {
      _paintTrackHeader(canvas, geo, lane);
    }
    canvas.drawRect(Rect.fromLTWH(headerWidth - 1, 0, 1, geo.contentHeight), Paint()..color = palette.outline);

    // Playhead line.
    final px = geo.playheadX(playheadMs);
    if (px >= headerWidth - 1 && px <= viewportWidth + 1) {
      canvas.drawRect(Rect.fromLTWH(px - 1, 0, 2, size.height), Paint()..color = palette.playhead);
    }
  }

  TimelineClip? _findClip(String clipId) {
    for (final track in project.tracks) {
      final clip = track.clipById(clipId);
      if (clip != null) return clip;
    }
    return null;
  }

  TimelineTrackLayout? _laneOfClip(TimelineGeometry geo, String clipId) {
    for (final lane in geo.lanes) {
      if (lane.track.clipById(clipId) != null) return lane;
    }
    return null;
  }

  void _paintClip(Canvas canvas, TimelineGeometry geo, TimelineTrackLayout lane, TimelineClip clip, MediaSource? media) {
    final rect = geo.clipRectFor(lane, clip);
    final visible = rect.intersect(Rect.fromLTRB(headerWidth, rect.top, viewportWidth, rect.bottom));
    if (visible.width <= 0.5 || visible.height <= 0.5) return;

    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(7));
    canvas.save();
    canvas.clipRRect(rrect);
    canvas.drawRect(rect, Paint()..color = _baseColor(lane.track.type, clip, media));

    if (media != null && media.isVisual) {
      _paintTiles(canvas, geo, rect, visible, clip, media);
    }
    if (lane.track.type == TrackType.audio && media != null && media.hasAudio && rect.width > 12) {
      _paintWaveform(canvas, geo, rect, visible, clip, media);
    }

    // Label strip.
    final stripHeight = math.min(18.0, rect.height);
    canvas.drawRect(
      Rect.fromLTWH(rect.left, rect.top, rect.width, stripHeight),
      Paint()..color = const Color(0x8C000000),
    );
    final String label;
    final text = clipText(clip);
    if (text.isNotEmpty) {
      label = text.replaceAll('\n', ' ');
    } else if (clip.label != null && clip.label!.isNotEmpty) {
      label = clip.label!;
    } else {
      label = media?.name ?? '';
    }
    final hasSpeed = (clip.speed - 1).abs() > 0.001 && rect.width > 46;
    final labelMaxWidth = rect.width - 12 - (hasSpeed ? 34 : 0);
    if (label.isNotEmpty && labelMaxWidth > 8 || (rect.width > 40 && hasSpeed)) {
      _paintText(
        canvas,
        label,
        Offset(rect.left + 6, rect.top + 3),
        style: TextStyle(color: palette.textPrimary, fontSize: 10.5, fontWeight: FontWeight.w600, height: 1.1),
        maxWidth: math.max(0, labelMaxWidth),
        align: _alignFor(label, rect, visible, headerWidth),
      );
    }
    if (hasSpeed) {
      _paintText(
        canvas,
        '${formatSpeed(clip.speed)}×',
        Offset(rect.right - 34, rect.top + 3),
        style: TextStyle(color: palette.warning, fontSize: 10.5, fontWeight: FontWeight.w700, height: 1.1),
        maxWidth: 30,
        align: TextAlign.right,
      );
    }

    if (!clip.enabled) {
      canvas.drawRect(rect, Paint()..color = palette.background.withValues(alpha: 0.55));
    }
    canvas.restore();

    final selected = selectedClipIds.contains(clip.id);
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = selected ? 2 : 1
        ..color = selected ? palette.accent : palette.textPrimary.withValues(alpha: 0.16),
    );

    // Trim handles on the selected clip.
    if (selected && rect.width >= 26) {
      final handlePaint = Paint()..color = palette.accent;
      final top = rect.top + 10;
      final bottom = rect.bottom - 10;
      if (bottom > top) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTRB(rect.left + 2, top, rect.left + 5.5, bottom), const Radius.circular(2)),
          handlePaint,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTRB(rect.right - 5.5, top, rect.right - 2, bottom), const Radius.circular(2)),
          handlePaint,
        );
      }
    }
  }

  TextAlign _alignFor(String label, Rect rect, Rect visible, double headerWidth) {
    // Clip labels follow their own script; right-aligned when the label is
    // right-to-left so its start stays readable at the clip edge.
    if (textDirectionFor(label) == TextDirection.rtl) {
      return rect.left < headerWidth || visible.width < rect.width ? TextAlign.left : TextAlign.right;
    }
    return TextAlign.left;
  }

  void _paintTiles(Canvas canvas, TimelineGeometry geo, Rect rect, Rect visible, TimelineClip clip, MediaSource media) {
    final still = media.type == MediaType.image;
    final maxSource = clip.startInSourceMs + clip.durationMs - 1;
    final firstTile = math.max(0, ((visible.left - rect.left) / _tileWidth).floor());
    final lastTile = ((visible.right - rect.left) / _tileWidth).ceil();
    for (var k = firstTile; k <= lastTile; k++) {
      final tileLeft = rect.left + k * _tileWidth;
      if (tileLeft >= rect.right) break;
      final centerMs = clip.timelineStartMs + (((k + 0.5) * _tileWidth) / geo.pixelsPerMs).round();
      final rawSource = clip.startInSourceMs + ((centerMs - clip.timelineStartMs) * clip.speed).round();
      final bucket = tileSourceBucket(rawSource, stillImage: still, maxSourceMs: maxSource);
      final key = tileKeyFor(mediaId: media.id, sourceBucketMs: bucket, width: tileRequestWidth, height: tileRequestHeight);
      final image = cache.imageFor(key);
      if (image != null) {
        paintImage(
          canvas: canvas,
          rect: Rect.fromLTWH(tileLeft, rect.top, _tileWidth, rect.height),
          image: image,
          fit: BoxFit.cover,
          alignment: Alignment.center,
          filterQuality: FilterQuality.low,
        );
      }
      canvas.drawRect(
        Rect.fromLTWH(tileLeft + _tileWidth - 1, rect.top, 1, rect.height),
        Paint()..color = palette.background.withValues(alpha: 0.35),
      );
    }
  }

  void _paintWaveform(Canvas canvas, TimelineGeometry geo, Rect rect, Rect visible, TimelineClip clip, MediaSource media) {
    final peaks = cache.waveformFor(media.id);
    final waveDuration = cache.waveformDurationMsFor(media.id) ?? (media.durationMs ?? 0);
    if (peaks == null || peaks.isEmpty || waveDuration <= 0) return;
    final paint = Paint()
      ..color = palette.textPrimary.withValues(alpha: 0.6)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    final xStart = math.max(visible.left + 2, rect.left + 2);
    final xEnd = math.min(visible.right - 2, rect.right - 2);
    if (xEnd <= xStart) return;
    final waveformTop = rect.top + math.min(20.0, rect.height * 0.42);
    final midY = (waveformTop + rect.bottom) / 2;
    final half = math.max(2.0, (rect.bottom - waveformTop - 4) / 2);
    const stepPx = 2.0;
    for (var x = xStart; x <= xEnd; x += stepPx) {
      final timelineMs = clip.timelineStartMs + ((x - rect.left) / geo.pixelsPerMs);
      final local = timelineMs - clip.timelineStartMs;
      final sourceMs = clip.startInSourceMs + local * clip.speed;
      final index = ((sourceMs / waveDuration) * peaks.length).floor().clamp(0, peaks.length - 1).toInt();
      final amp = peaks[index] * half;
      if (amp < 0.3) continue;
      canvas.drawLine(Offset(x, midY - amp), Offset(x, midY + amp), paint);
    }
  }

  void _paintTrackHeader(Canvas canvas, TimelineGeometry geo, TimelineTrackLayout lane) {
    final track = lane.track;
    final rect = Rect.fromLTWH(0, lane.top, headerWidth - 1, lane.height);
    canvas.drawRect(rect, Paint()..color = palette.surfaceHigh);
    canvas.drawRect(
      Rect.fromLTWH(0, lane.top, 3, lane.height),
      Paint()..color = _trackAccent(track.type).withValues(alpha: track.enabled ? 0.9 : 0.35),
    );

    // Type icon at the top-right of the header cell.
    final icon = trackTypeIcon(track.type);
    _paintIcon(canvas, icon, Offset(headerWidth - 24, lane.top + 7), size: 14, color: palette.textSecondary);

    // Name.
    _paintText(
      canvas,
      track.name,
      Offset(10, lane.top + 6),
      style: TextStyle(
        color: track.enabled ? palette.textPrimary : palette.textTertiary,
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
        height: 1.2,
      ),
      maxWidth: math.max(10, headerWidth - 30),
      align: _alignFor(track.name, rect, rect, 0),
    );

    // Buttons: mute, solo, lock.
    for (final button in geo.headerButtons(lane)) {
      final bool active;
      final Color activeColor;
      final IconData iconData;
      switch (button.kind) {
        case TrackButtonKind.mute:
          active = track.muted;
          activeColor = palette.warning;
          iconData = track.muted ? Symbols.volume_off_rounded : Symbols.volume_up_rounded;
        case TrackButtonKind.solo:
          active = track.solo;
          activeColor = palette.accent;
          iconData = Symbols.headphones_rounded;
        case TrackButtonKind.lock:
          active = track.locked;
          activeColor = palette.warning;
          iconData = track.locked ? Symbols.lock_rounded : Symbols.lock_open_rounded;
      }
      final rrect = RRect.fromRectAndRadius(button.rect, const Radius.circular(6));
      canvas.drawRRect(
        rrect,
        Paint()..color = active ? activeColor.withValues(alpha: 0.24) : palette.surfaceHighest.withValues(alpha: 0.85),
      );
      _paintIcon(
        canvas,
        iconData,
        button.rect.center,
        size: 14,
        color: active ? activeColor : palette.textSecondary,
        centered: true,
      );
    }
  }

  Color _trackAccent(TrackType type) => switch (type) {
    TrackType.video => const Color(0xFF7C6BFF),
    TrackType.audio => const Color(0xFF34D399),
    TrackType.image => const Color(0xFF60A5FA),
    TrackType.text => const Color(0xFFFBBF24),
    TrackType.subtitle => const Color(0xFFF472B6),
    TrackType.overlay => const Color(0xFF22D3EE),
    TrackType.effect => const Color(0xFFA78BFA),
    TrackType.pictureInPicture => const Color(0xFFFB923C),
  };

  Color _baseColor(TrackType type, TimelineClip clip, MediaSource? media) {
    final accent = _trackAccent(type);
    if (media != null && media.isVisual) {
      return Color.lerp(palette.surfaceHighest, accent, 0.28)!.withValues(alpha: 1);
    }
    return Color.lerp(palette.surfaceHighest, accent, 0.42)!.withValues(alpha: 1);
  }

  void _paintText(
    Canvas canvas,
    String text,
    Offset offset, {
    required TextStyle style,
    required double maxWidth,
    TextAlign align = TextAlign.left,
  }) {
    if (text.isEmpty || maxWidth <= 4) return;
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: textDirectionFor(text),
      textAlign: align,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    painter.paint(canvas, offset);
  }

  void _paintIcon(Canvas canvas, IconData icon, Offset position, {required double size, required Color color, bool centered = false}) {
    final painter = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          fontSize: size,
          color: color,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = centered ? position.dx - painter.width / 2 : position.dx;
    final dy = centered ? position.dy - painter.height / 2 : position.dy;
    painter.paint(canvas, Offset(dx, dy));
  }

  @override
  bool shouldRepaint(covariant TimelinePainter old) {
    return old.project != project ||
        old.pixelsPerMs != pixelsPerMs ||
        old.scrollMs != scrollMs ||
        old.viewportWidth != viewportWidth ||
        old.headerWidth != headerWidth ||
        old.playheadMs != playheadMs ||
        old.selectedClipIds != selectedClipIds ||
        old.movePreview != movePreview ||
        old.trimPreview != trimPreview ||
        old.snapMs != snapMs ||
        old.palette != palette ||
        old.cache != cache ||
        old.mediaMap != mediaMap;
  }
}

/// Paints the fixed time ruler above the lanes: ticks, time labels and the
/// playhead handle.
class TimelineRulerPainter extends CustomPainter {
  TimelineRulerPainter({
    required this.pixelsPerMs,
    required this.scrollMs,
    required this.viewportWidth,
    required this.headerWidth,
    required this.playheadMs,
    required this.palette,
  });

  final double pixelsPerMs;
  final int scrollMs;
  final double viewportWidth;
  final double headerWidth;
  final int playheadMs;
  final TimelinePalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    canvas.drawRect(Rect.fromLTWH(0, 0, viewportWidth, h), Paint()..color = palette.surface);
    canvas.drawRect(Rect.fromLTWH(0, 0, headerWidth, h), Paint()..color = palette.surfaceHigh);
    canvas.drawRect(Rect.fromLTWH(0, h - 1, viewportWidth, 1), Paint()..color = palette.outline);

    final ruler = TimelineRuler(
      pixelsPerMs: pixelsPerMs,
      scrollMs: scrollMs,
      viewportWidth: viewportWidth,
      headerWidth: headerWidth,
    );
    final result = ruler.ticks();
    final majorPaint = Paint()
      ..color = palette.textTertiary
      ..strokeWidth = 1;
    final minorPaint = Paint()
      ..color = palette.outline
      ..strokeWidth = 1;

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(headerWidth, 0, math.max(0, viewportWidth - headerWidth), h));
    for (final tick in result.ticks) {
      if (tick.major) {
        canvas.drawLine(Offset(tick.x, h - 10), Offset(tick.x, h), majorPaint);
        final label = formatRulerLabel(tick.timeMs, result.majorStepMs);
        final painter = TextPainter(
          text: TextSpan(text: label, style: TextStyle(color: palette.textSecondary, fontSize: 10, fontWeight: FontWeight.w500, height: 1.1)),
          textDirection: TextDirection.ltr,
        )..layout();
        if (tick.x + 4 + painter.width <= viewportWidth) {
          painter.paint(canvas, Offset(tick.x + 4, 4));
        }
      } else {
        canvas.drawLine(Offset(tick.x, h - 5), Offset(tick.x, h), minorPaint);
      }
    }

    // Playhead handle.
    final px = ruler.xForTime(playheadMs);
    if (px >= headerWidth - 8 && px <= viewportWidth + 8) {
      final handle = RRect.fromRectAndRadius(Rect.fromLTWH(px - 7, 4, 14, 18), const Radius.circular(4));
      canvas.drawRRect(handle, Paint()..color = palette.playhead);
      canvas.drawRect(Rect.fromLTWH(px - 1, 20, 2, h - 20), Paint()..color = palette.playhead);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant TimelineRulerPainter old) {
    return old.pixelsPerMs != pixelsPerMs ||
        old.scrollMs != scrollMs ||
        old.viewportWidth != viewportWidth ||
        old.headerWidth != headerWidth ||
        old.playheadMs != playheadMs ||
        old.palette != palette;
  }
}
