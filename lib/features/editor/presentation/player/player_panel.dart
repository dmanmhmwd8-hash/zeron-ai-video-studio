import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/features/editor/application/editor_playback_controller.dart';
import 'package:zeron_ai_video_studio/features/editor/application/editor_workspace_controller.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/editor_labels.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/player/preview_style.dart';
import 'package:zeron_ai_video_studio/features/effects/domain/effect_catalog.dart';
import 'package:zeron_ai_video_studio/features/effects/presentation/effects_preview.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';
import 'package:zeron_ai_video_studio/features/subtitles/presentation/subtitle_overlay.dart';
import 'package:zeron_ai_video_studio/timeline/keyframe_eval.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart' show clipText, findClip;
import 'package:zeron_ai_video_studio/timeline/timeline_resolver.dart';

/// The preview panel: the timeline frame with its live layers on top, the
/// transport controls (frame step, play/pause, seek bar, mute, fullscreen) and
/// the time readout.
class EditorPlayerPanel extends StatelessWidget {
  const EditorPlayerPanel({
    super.key,
    required this.controller,
    required this.playback,
    required this.onTogglePlay,
    required this.onStepFrame,
    required this.onSeek,
    required this.onToggleMute,
    this.fullscreen = false,
    this.onToggleFullscreen,
  });

  final EditorWorkspaceController controller;
  final EditorPlaybackController playback;
  final VoidCallback onTogglePlay;
  final ValueChanged<int> onStepFrame;
  final ValueChanged<int> onSeek;
  final VoidCallback onToggleMute;
  final bool fullscreen;
  final VoidCallback? onToggleFullscreen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final project = controller.project;
    if (project == null) return const SizedBox.shrink();
    final ratio = project.settings.aspectRatio.ratio;
    final duration = controller.timelineDurationMs;
    final playhead = controller.playheadMs;

    final frame = AspectRatio(
      aspectRatio: ratio > 0 ? ratio : 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(fullscreen ? 0 : AppRadius.md),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: Colors.black,
              child: PreviewCompositor(controller: controller, playback: playback),
            ),
            if (playback.isProxyActive || playback.isProxyPending)
              PositionedDirectional(
                top: 8,
                start: 8,
                child: playback.isProxyActive
                    ? _PreviewBadge(
                        key: const ValueKey('editorProxyBadge'),
                        icon: Symbols.speed_rounded,
                        label: l10n.editorPreviewProxy,
                      )
                    : _PreviewBadge(
                        key: const ValueKey('editorProxyPendingBadge'),
                        label: l10n.editorProxyPending,
                        busy: true,
                      ),
              ),
            if (fullscreen && onToggleFullscreen != null)
              PositionedDirectional(
                top: 8,
                end: 8,
                child: IconButton.filledTonal(
                  key: const ValueKey('editorExitFullscreenButton'),
                  tooltip: l10n.editorExitFullscreen,
                  onPressed: onToggleFullscreen,
                  icon: const Icon(Symbols.fullscreen_exit_rounded),
                ),
              ),
          ],
        ),
      ),
    );

    final selectionCount = controller.selectedClipIds.length;
    final bottomInfo = Row(
      children: [
        Text(
          '${formatEditorTime(playhead)} / ${formatEditorTime(duration)}',
          key: const ValueKey('editorTimeReadout'),
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        if (selectionCount > 1)
          Expanded(
            child: Text(
              l10n.editorSelectedCount(selectionCount),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppColors.textSecondary),
            ),
          )
        else
          const Spacer(),
      ],
    );

    final transport = Padding(
      padding: EdgeInsets.fromLTRB(fullscreen ? AppSpacing.md : AppSpacing.xs, 0, fullscreen ? AppSpacing.md : AppSpacing.xs, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconButton(
                key: const ValueKey('editorStepBack'),
                tooltip: l10n.editorStepBack,
                onPressed: () => onStepFrame(-1),
                icon: const Icon(Symbols.skip_previous_rounded),
              ),
              IconButton(
                key: const ValueKey('editorPlayPause'),
                tooltip: controller.isPlaying ? l10n.editorPause : l10n.editorPlay,
                onPressed: duration > 0 ? onTogglePlay : null,
                icon: Icon(controller.isPlaying ? Symbols.pause_rounded : Symbols.play_arrow_rounded, size: 30),
                color: Theme.of(context).colorScheme.primary,
              ),
              IconButton(
                key: const ValueKey('editorStepForward'),
                tooltip: l10n.editorStepForward,
                onPressed: () => onStepFrame(1),
                icon: const Icon(Symbols.skip_next_rounded),
              ),
              Expanded(
                child: Slider(
                  key: const ValueKey('editorSeekSlider'),
                  value: duration > 0 ? (playhead / duration).clamp(0.0, 1.0).toDouble() : 0,
                  onChanged: duration > 0 ? (v) => onSeek((v * duration).round()) : null,
                ),
              ),
              IconButton(
                key: const ValueKey('editorMute'),
                tooltip: playback.isMuted ? l10n.editorUnmute : l10n.editorMute,
                onPressed: onToggleMute,
                icon: Icon(playback.isMuted ? Symbols.volume_off_rounded : Symbols.volume_up_rounded),
              ),
              if (onToggleFullscreen != null)
                IconButton(
                  key: const ValueKey('editorFullscreen'),
                  tooltip: fullscreen ? l10n.editorExitFullscreen : l10n.editorFullscreen,
                  onPressed: onToggleFullscreen,
                  icon: Icon(fullscreen ? Symbols.fullscreen_exit_rounded : Symbols.fullscreen_rounded),
                ),
            ],
          ),
          bottomInfo,
        ],
      ),
    );

    if (fullscreen) {
      return Column(
        children: [
          Expanded(child: Center(child: frame)),
          transport,
          const SizedBox(height: AppSpacing.xs),
        ],
      );
    }

    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.md, AppSpacing.xs),
            child: Center(child: frame),
          ),
        ),
        transport,
      ],
    );
  }
}

class _PreviewBadge extends StatelessWidget {
  const _PreviewBadge({super.key, required this.label, this.icon, this.busy = false});

  final String label;
  final IconData? icon;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xCC000000),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.55)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy)
            const SizedBox(
              width: 11,
              height: 11,
              child: CircularProgressIndicator(strokeWidth: 1.6, color: AppColors.warning),
            )
          else
            Icon(icon ?? Symbols.speed_rounded, size: 13, color: AppColors.warning),
          const SizedBox(width: 5),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Builds the live preview frame at the playhead.
///
/// What it composites live:
/// * the base video clip decoded by the player, fitted to the frame
/// * image clips (image and overlay tracks) with their transform, crop and
///   opacity, using Flutter's image decoding of the local file
/// * text and subtitle clips, rendered with their style specs
///
/// What it does not composite live (export-only for now):
/// * video clips on secondary tracks (PiP / overlay / second video track):
///   only one video file is decoded at a time
/// * audio from music/audio tracks: only the base video clip's own audio
///   plays through the player
/// * color adjustments and keyframes
/// * the exact FFmpeg effects: Phase 6 effects show a live approximation for
///   blur, vignette and light leak (and a hard mask); sharpen, film grain,
///   glitch, chromatic aberration and speed ramps are export-only and are
///   badged in the preview (see `applyPreviewEffects`)
class PreviewCompositor extends StatelessWidget {
  const PreviewCompositor({super.key, required this.controller, required this.playback});

  final EditorWorkspaceController controller;
  final EditorPlaybackController playback;

  @override
  Widget build(BuildContext context) {
    final project = controller.project;
    if (project == null) return const SizedBox.shrink();
    final playhead = controller.playheadMs;
    final resolution = resolveTimeline(project, playhead);
    final activeClipId = playback.activeClipId;

    return LayoutBuilder(
      builder: (context, constraints) {
        final frame = Size(constraints.maxWidth, constraints.maxHeight);
        final layers = <Widget>[];
        TimelineClip? baseClip;
        for (final resolved in resolution.visibleClips) {
          if (resolved.clip.id == activeClipId) baseClip = resolved.clip;
        }
        if (playback.hasActiveVideo && baseClip != null) {
          layers.add(_transformed(baseClip, frame, playback.player.buildView(), localMs: (playhead - baseClip.timelineStartMs).round()));
        } else if (playback.hasActiveVideo) {
          layers.add(Positioned.fill(child: playback.player.buildView()));
        }
        for (final resolved in resolution.visibleClips) {
          final clip = resolved.clip;
          if (clip.id == activeClipId) continue;
          final ref = clip.sourceRef;
          final media = ref == null ? null : project.mediaById(ref);
          final localMs = (playhead - clip.timelineStartMs).round();
          if (media != null && media.type == MediaType.image) {
            layers.add(_imageLayer(clip, media, frame, localMs));
          } else if (clip.subtitleStyle != null) {
            layers.add(_subtitleLayer(clip, frame, playhead));
          } else if (clip.textStyle != null || (media == null && clipText(clip).isNotEmpty)) {
            layers.add(_textLayer(clip, frame));
          }
          // Video clips on other tracks are not decoded live (see class doc).
        }
        // Plain notes about what the live preview does and does not show.
        final l10n = AppLocalizations.of(context);
        final badges = <Widget>[];
        final inTransition = project.tracks.any((track) {
          for (final t in track.transitions) {
            TimelineClip? to;
            for (final c in track.clips) {
              if (c.id == t.toClipId) to = c;
            }
            if (to == null) continue;
            if (playhead >= to.timelineStartMs && playhead < to.timelineStartMs + t.durationMs) return true;
          }
          return false;
        });
        if (inTransition) badges.add(_previewBadge(context, l10n.editorTransitionBadge));
        var simplified = false;
        for (final resolved in resolution.visibleClips) {
          final localMs = (playhead - resolved.clip.timelineStartMs).round();
          if (hasExportOnlyColor(resolvedColorAt(resolved.clip, localMs.round()))) simplified = true;
          if (resolved.clip.effects.any((e) => e.enabled && effectPreviewSupportFor(e.effectType) != EffectPreviewSupport.full)) {
            simplified = true;
          }
        }
        if (simplified) badges.add(_previewBadge(context, l10n.editorPreviewSimplified));
        final selected = controller.singleSelectedClip;
        final selectedLocation = selected == null ? null : findClip(project, selected.id);
        final overlays = <Widget>[];
        if (selectedLocation != null) {
          final selectedClip = selectedLocation.clip;
          if (selectedClip.sourceRef != null || selectedClip.textStyle != null) {
            overlays.add(
              _TransformDragBox(
                key: const ValueKey('editorTransformBox'),
                clip: selectedClip,
                localMs: (playhead - selectedClip.timelineStartMs).round(),
                frame: frame,
                onChanged: (t) => controller.setClipTransform(selectedClip.id, t),
              ),
            );
          }
        }
        return Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            ...layers,
            ...overlays,
            if (badges.isNotEmpty)
              PositionedDirectional(
                top: 8,
                start: 8,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: badges),
              ),
          ],
        );
      },
    );
  }

  /// Applies the clip transform (position in frame units, scale, rotation)
  /// around the frame centre, then opacity.
  Widget _previewBadge(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: DecoratedBox(
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.66), borderRadius: BorderRadius.circular(6)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(text, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.white)),
      ),
    ),
  );

  Widget _transformed(TimelineClip clip, Size frame, Widget child, {int? localMs}) {
    final t = localMs == null ? clip.transform : resolvedTransformAt(clip, localMs);
    final opacity = localMs == null ? clip.opacity : resolvedOpacityAt(clip, localMs);
    final color = localMs == null ? clip.color : resolvedColorAt(clip, localMs);
    Widget result = child;
    if (!t.crop.isIdentity) {
      result = ClipRect(clipper: _CropClipper(t.crop), child: result);
    }
    if (t.scaleX != 1 || t.scaleY != 1) {
      result = Transform.scale(scaleX: t.scaleX, scaleY: t.scaleY, child: result);
    }
    if (t.rotationDeg != 0) {
      result = Transform.rotate(angle: t.rotationDeg * math.pi / 180, child: result);
    }
    if (t.positionX != 0 || t.positionY != 0) {
      result = Transform.translate(offset: Offset(t.positionX * frame.width, t.positionY * frame.height), child: result);
    }
    // Phase 6 visual effects: live approximation for the preview (the export
    // applies the exact FFmpeg filters).
    result = applyPreviewEffects(result, clip.effects);
    return Positioned.fill(
      child: Opacity(opacity: opacity.clamp(0.0, 1.0).toDouble(), child: applyPreviewColor(result, color)),
    );
  }

  Widget _imageLayer(TimelineClip clip, MediaSource media, Size frame, [int? localMs]) {
    final path = controller.pathFor(media);
    if (path == null) return const SizedBox.shrink();
    final image = Image.file(
      File(path),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
    );
    // Images fill the frame with BoxFit.cover unless scaled by the transform.
    return _transformed(clip, frame, SizedBox.expand(child: image), localMs: localMs);
  }

  TextStyle _baseTextStyle({
    required double fontSize,
    required int fontWeight,
    required Color color,
    required double lineHeight,
    bool italic = false,
    double letterSpacing = 0,
    Paint? foreground,
  }) {
    return TextStyle(
      fontFamily: 'IBMPlexSansArabic',
      fontSize: fontSize,
      fontWeight: FontWeight.values[(fontWeight ~/ 100).clamp(1, 9)],
      color: foreground == null ? color : null,
      foreground: foreground,
      height: lineHeight,
      fontStyle: italic ? FontStyle.italic : FontStyle.normal,
      letterSpacing: letterSpacing,
    );
  }

  Widget _textLayer(TimelineClip clip, Size frame) {
    final raw = clipText(clip);
    if (raw.isEmpty || frame.height <= 0) return const SizedBox.shrink();
    final spec = clip.textStyle ?? TextStyleSpec.standard;
    final text = spec.uppercase ? raw.toUpperCase() : raw;
    final scale = math.max(0.5, frame.height / 720);
    final fontSize = (spec.fontSize * scale).clamp(9.0, 160.0).toDouble();
    final color = parseSpecColor(spec.color) ?? Colors.white;
    final strokeColor = parseSpecColor(spec.strokeColor);
    final align = switch (spec.alignment) {
      TextAlignment.start => TextAlign.start,
      TextAlignment.center => TextAlign.center,
      TextAlignment.end => TextAlign.end,
    };
    final textAlign = align;
    final style = _baseTextStyle(
      fontSize: fontSize,
      fontWeight: spec.fontWeight,
      color: color,
      lineHeight: spec.lineHeight,
      italic: spec.italic,
      letterSpacing: spec.letterSpacing * scale,
    );
    Widget content;
    if (strokeColor != null && spec.strokeWidth > 0) {
      final strokePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = spec.strokeWidth * scale
        ..strokeJoin = StrokeJoin.round
        ..color = strokeColor;
      content = Stack(
        alignment: Alignment.center,
        children: [
          Text(text, textAlign: textAlign, style: _baseTextStyle(
            fontSize: fontSize,
            fontWeight: spec.fontWeight,
            color: color,
            lineHeight: spec.lineHeight,
            italic: spec.italic,
            letterSpacing: spec.letterSpacing * scale,
            foreground: strokePaint,
          )),
          Text(text, textAlign: textAlign, style: style),
        ],
      );
    } else {
      content = Text(text, textAlign: textAlign, style: style);
    }
    final background = parseSpecColor(spec.backgroundColor);
    final boxed = background == null
        ? content
        : DecoratedBox(
            decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(6)),
            child: Padding(padding: EdgeInsets.symmetric(horizontal: 8 * scale, vertical: 4 * scale), child: content),
          );
    final alignment = switch (spec.alignment) {
      TextAlignment.start => AlignmentDirectional.centerStart,
      TextAlignment.center => Alignment.center,
      TextAlignment.end => AlignmentDirectional.centerEnd,
    };
    final t = clip.transform;
    final positionAlignment = Alignment(
      (t.positionX * 2).clamp(-1.0, 1.0).toDouble(),
      (t.positionY * 2).clamp(-1.0, 1.0).toDouble(),
    );
    return Positioned.fill(
      child: Opacity(
        opacity: clip.opacity.clamp(0.0, 1.0).toDouble(),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: math.max(8, frame.height * 0.06)),
          child: Align(
            alignment: positionAlignment,
            child: Align(alignment: alignment, child: boxed),
          ),
        ),
      ),
    );
  }

  Widget _subtitleLayer(TimelineClip clip, Size frame, int playheadMs) {
    final raw = clipText(clip);
    final spec = clip.subtitleStyle;
    if (raw.isEmpty || spec == null || frame.height <= 0) return const SizedBox.shrink();
    return Positioned.fill(
      child: SubtitleOverlay(
        text: raw,
        style: spec,
        words: wordsFromClip(clip),
        timeMs: playheadMs,
        opacity: clip.opacity.clamp(0.0, 1.0).toDouble(),
      ),
    );
  }
}

class _CropClipper extends CustomClipper<Rect> {
  _CropClipper(this.crop);

  final ClipCrop crop;

  @override
  Rect getClip(Size size) {
    return Rect.fromLTRB(
      crop.left.clamp(0.0, 1.0) * size.width,
      crop.top.clamp(0.0, 1.0) * size.height,
      size.width * (1 - crop.right.clamp(0.0, 1.0)),
      size.height * (1 - crop.bottom.clamp(0.0, 1.0)),
    );
  }

  @override
  bool shouldReclip(covariant _CropClipper oldClipper) {
    return oldClipper.crop.left != crop.left ||
        oldClipper.crop.top != crop.top ||
        oldClipper.crop.right != crop.right ||
        oldClipper.crop.bottom != crop.bottom;
  }
}


/// Draggable on-canvas box for the selected visual clip. Dragging moves the
/// clip by updating its transform position (one undoable command on release).
class _TransformDragBox extends StatefulWidget {
  const _TransformDragBox({super.key, required this.clip, required this.localMs, required this.frame, required this.onChanged});

  final TimelineClip clip;
  final int localMs;
  final Size frame;
  final ValueChanged<ClipTransform> onChanged;

  @override
  State<_TransformDragBox> createState() => _TransformDragBoxState();
}

class _TransformDragBoxState extends State<_TransformDragBox> {
  Offset _dragDelta = Offset.zero;
  ClipTransform? _draft;

  @override
  Widget build(BuildContext context) {
    final frame = widget.frame;
    if (frame.width <= 0 || frame.height <= 0) return const SizedBox.shrink();
    final base = resolvedTransformAt(widget.clip, widget.localMs);
    final t = _draft ?? base;
    final w = (frame.width * 0.5 * t.scaleX.abs()).clamp(40.0, frame.width * 1.5).toDouble();
    final h = (frame.height * 0.5 * t.scaleY.abs()).clamp(40.0, frame.height * 1.5).toDouble();
    final cx = frame.width / 2 + t.positionX * frame.width + _dragDelta.dx;
    final cy = frame.height / 2 + t.positionY * frame.height + _dragDelta.dy;
    return Positioned(
      left: cx - w / 2,
      top: cy - h / 2,
      width: w,
      height: h,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => setState(() {
          _draft = base;
          _dragDelta = Offset.zero;
        }),
        onPanUpdate: (details) => setState(() => _dragDelta += details.delta),
        onPanEnd: (_) {
          final current = _draft ?? base;
          final moved = _dragDelta;
          final next = current.copyWith(
            positionX: (current.positionX + moved.dx / frame.width).clamp(-1.0, 1.0).toDouble(),
            positionY: (current.positionY + moved.dy / frame.height).clamp(-1.0, 1.0).toDouble(),
          );
          setState(() {
            _draft = null;
            _dragDelta = Offset.zero;
          });
          if (moved != Offset.zero) widget.onChanged(next);
        },
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.textPrimary.withValues(alpha: 0.9), width: 1.5),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Align(
            alignment: AlignmentDirectional.topStart,
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Icon(Symbols.open_with_rounded, size: 16, color: AppColors.textPrimary.withValues(alpha: 0.9)),
            ),
          ),
        ),
      ),
    );
  }
}
