import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/features/audio/domain/audio_models.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_extensions.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/keyframe_eval.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_resolver.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_transitions.dart';

/// What draws a visual layer.
enum PlanVisualKind { video, image, text }

/// One constant stretch of a visual clip. A clip without keyframes has one
/// segment covering the whole clip. A keyframed clip is split at its keyframe
/// times and each segment carries the values resolved at the segment midpoint
/// (same resolver the preview uses).
class PlanSegment {
  const PlanSegment({
    required this.startMs,
    required this.endMs,
    required this.transform,
    required this.opacity,
    required this.color,
  });

  final int startMs;
  final int endMs;
  final ClipTransform transform;
  final double opacity;
  final ColorAdjustments? color;
}

/// A transition leaving a clip towards the next clip on the same track.
class PlanTransition {
  const PlanTransition({
    required this.kind,
    required this.fromClipId,
    required this.toClipId,
    required this.durationMs,
  });

  final TransitionKind kind;
  final String fromClipId;
  final String toClipId;
  final int durationMs;
}

/// One visual layer of the export (a clip, or a keyframe segment of a clip).
class PlanVisualLayer {
  const PlanVisualLayer({
    required this.clipId,
    required this.trackId,
    required this.trackIndex,
    required this.kind,
    required this.timelineStartMs,
    required this.timelineDurationMs,
    required this.sourceStartMs,
    required this.sourceDurationMs,
    required this.speed,
    required this.segments,
    this.path,
    this.outTransition,
    this.text,
    this.textStyle,
    this.subtitleStyle,
    this.subtitlePosition,
    this.isSubtitle = false,
    this.effects = const [],
  });

  final String clipId;
  final String trackId;
  final int trackIndex;
  final PlanVisualKind kind;

  /// Media file for video and image layers; null for text layers.
  final String? path;
  final int timelineStartMs;
  final int timelineDurationMs;

  /// Source range in the media (video) in milliseconds.
  final int sourceStartMs;
  final int sourceDurationMs;
  final double speed;

  /// Constant-value segments in clip-local time, covering `0..timelineDurationMs`.
  final List<PlanSegment> segments;

  /// Transition from this clip to the next clip on the same track, if any.
  final PlanTransition? outTransition;

  /// Text content for text and subtitle layers.
  final String? text;
  final TextStyleSpec? textStyle;
  final SubtitleStyleSpec? subtitleStyle;
  final SubtitlePosition? subtitlePosition;
  final bool isSubtitle;

  /// Track effects followed by clip effects (visual effects engine, Phase 6).
  final List<EffectInstance> effects;

  int get timelineEndMs => timelineStartMs + timelineDurationMs;
}

/// One volume segment of an audio layer, in clip-local time.
class PlanVolumeSegment {
  const PlanVolumeSegment({
    required this.startMs,
    required this.endMs,
    required this.volume,
  });

  final int startMs;
  final int endMs;
  final double volume;
}

/// One audio layer of the export: a clip on an audio or video track that
/// carries sound. Mute, solo and track/clip enable are already applied.
class PlanAudioLayer {
  const PlanAudioLayer({
    required this.clipId,
    required this.trackId,
    required this.path,
    required this.timelineStartMs,
    required this.timelineDurationMs,
    required this.sourceStartMs,
    required this.sourceDurationMs,
    required this.speed,
    required this.pitchMode,
    required this.volumeSegments,
    required this.fromVideo,
    this.trackIndex = 0,
    this.role = TrackAudioRole.none,
    this.process = AudioProcessSettings.none,
  });

  final String clipId;
  final String trackId;
  final String path;
  final int timelineStartMs;
  final int timelineDurationMs;
  final int sourceStartMs;
  final int sourceDurationMs;
  final double speed;

  /// `preserve` keeps the pitch, `change` shifts it with the speed.
  final String pitchMode;
  final List<PlanVolumeSegment> volumeSegments;
  final bool fromVideo;

  /// Index of the track in the project (for debugging and tests).
  final int trackIndex;

  /// Ducking role of the track: speech tracks drive the sidechain, music
  /// tracks are ducked under them.
  final TrackAudioRole role;

  /// Merged audio processing of the track and the clip (noise reduction, EQ,
  /// compressor / limiter).
  final AudioProcessSettings process;

  int get timelineEndMs => timelineStartMs + timelineDurationMs;
}

/// Everything the export needs, built from the finished timeline.
class RenderPlan {
  const RenderPlan({
    required this.settings,
    required this.width,
    required this.height,
    required this.fps,
    required this.durationMs,
    required this.outputPath,
    required this.visuals,
    required this.audios,
    required this.warnings,
    this.audioSettings = const ProjectAudioSettings(),
  });

  final ExportSettings settings;
  final int width;
  final int height;
  final int fps;
  final int durationMs;
  final String outputPath;
  final List<PlanVisualLayer> visuals;
  final List<PlanAudioLayer> audios;

  /// Project-wide audio settings: ducking, normalisation and master volume.
  final ProjectAudioSettings audioSettings;

  /// Human-readable notes about parts that were skipped (for example a
  /// missing media file or an empty text clip).
  final List<String> warnings;

  bool get hasAudio => settings.includeAudio && audios.isNotEmpty;
  bool get hasVisuals => visuals.isNotEmpty;
}

/// Builds the render plan of [project] for [settings].
///
/// [pathFor] resolves the file of a media source. Throws [EngineException]
/// with code `empty_timeline` when the timeline has no length, and
/// `unsupported_export` when the settings cannot be encoded.
RenderPlan buildRenderPlan(
  Project project,
  ExportSettings settings, {
  required String outputPath,
  required String? Function(MediaSource media) pathFor,
}) {
  final duration = timelineDurationMs(project);
  if (duration <= 0) {
    throw const EngineException(
      'empty_timeline',
      'The timeline is empty. Add clips before exporting.',
    );
  }
  final warnings = <String>[];
  final anySolo = project.tracks.any((t) => t.solo && isAudioTrackType(t.type));

  final visuals = <PlanVisualLayer>[];
  final audios = <PlanAudioLayer>[];

  for (var trackIndex = 0; trackIndex < project.tracks.length; trackIndex++) {
    final track = project.tracks[trackIndex];
    if (!track.enabled) continue;
    final isVisualTrack = isVisualTrackType(track.type);
    final isAudioTrack = isAudioTrackType(track.type);
    if (!isVisualTrack && !isAudioTrack) continue;

    if (isVisualTrack) {
      final transitions = resolvedTransitions(track);
      for (final clip in track.clips) {
        final dur = clip.timelineDurationMs;
        if (dur <= 0 || !clip.enabled || clip.opacity <= 0) continue;
        final isText =
            track.type == TrackType.text ||
            track.type == TrackType.subtitle ||
            clip.sourceRef == null ||
            clip.textStyle != null ||
            clip.subtitleStyle != null;
        if (isText) {
          final raw = clipText(clip);
          final text = raw.isNotEmpty ? raw : (clip.label ?? '');
          if (text.trim().isEmpty) {
            warnings.add('Text clip ${clip.id} has no text and was skipped.');
            continue;
          }
          visuals.add(
            PlanVisualLayer(
              clipId: clip.id,
              trackId: track.id,
              trackIndex: trackIndex,
              kind: PlanVisualKind.text,
              timelineStartMs: clip.timelineStartMs,
              timelineDurationMs: dur,
              sourceStartMs: 0,
              sourceDurationMs: dur,
              speed: 1,
              segments: _segmentsFor(clip, dur),
              text: text,
              textStyle: clip.textStyle,
              subtitleStyle: clip.subtitleStyle,
              subtitlePosition: clip.subtitleStyle?.position,
              isSubtitle:
                  track.type == TrackType.subtitle ||
                  clip.subtitleStyle != null,
              effects: [...track.effects, ...clip.effects],
            ),
          );
          continue;
        }
        final ref = clip.sourceRef;
        final media = ref == null ? null : project.mediaById(ref);
        if (media == null) {
          warnings.add(
            'Clip ${clip.id} points at a media source that no longer exists.',
          );
          continue;
        }
        if (media.type == MediaType.audio) continue;
        final path = pathFor(media);
        if (path == null) {
          warnings.add(
            'Media "${media.name}" has no file on disk and was skipped.',
          );
          continue;
        }
        final isImage = media.type == MediaType.image;
        PlanTransition? outTransition;
        for (final t in transitions) {
          if (t.from.id == clip.id) {
            outTransition = PlanTransition(
              kind: t.kind,
              fromClipId: t.from.id,
              toClipId: t.to.id,
              durationMs: t.durationMs,
            );
            break;
          }
        }
        visuals.add(
          PlanVisualLayer(
            clipId: clip.id,
            trackId: track.id,
            trackIndex: trackIndex,
            kind: isImage ? PlanVisualKind.image : PlanVisualKind.video,
            path: path,
            timelineStartMs: clip.timelineStartMs,
            timelineDurationMs: dur,
            sourceStartMs: isImage ? 0 : clip.startInSourceMs,
            sourceDurationMs: isImage ? dur : clip.durationMs,
            speed: isImage ? 1 : clip.speed,
            segments: _segmentsFor(clip, dur),
            outTransition: outTransition,
            effects: [...track.effects, ...clip.effects],
          ),
        );
      }
    }

    if (isAudioTrack) {
      final soloAllows = !anySolo || track.solo;
      final trackAudible = soloAllows && !track.muted && track.volume > 0;
      if (!trackAudible) continue;
      final fromVideo = track.type == TrackType.video;
      final trackAudio = trackAudioSettingsOf(track);
      for (final clip in track.clips) {
        final dur = clip.timelineDurationMs;
        if (dur <= 0 || !clip.enabled) continue;
        final ref = clip.sourceRef;
        if (ref == null) continue;
        final media = project.mediaById(ref);
        if (media == null) continue;
        if (media.type == MediaType.image) continue;
        final hasSound = media.type == MediaType.audio || media.hasAudio;
        if (!hasSound) continue;
        final path = pathFor(media);
        if (path == null) continue;
        if (clip.volume <= 0 &&
            keyframesForProperty(
              clip.keyframes,
              KeyframeProperties.volume,
            ).isEmpty) {
            continue;
        }
        audios.add(
          PlanAudioLayer(
            clipId: clip.id,
            trackId: track.id,
            path: path,
            timelineStartMs: clip.timelineStartMs,
            timelineDurationMs: dur,
            sourceStartMs: clip.startInSourceMs,
            sourceDurationMs: clip.durationMs,
            speed: clip.speed,
            pitchMode: clipPitchMode(clip),
            volumeSegments: _volumeSegmentsFor(clip, dur, track.volume),
            fromVideo: fromVideo,
            trackIndex: trackIndex,
            role: trackAudio.role,
            process: AudioProcessSettings.merge(trackAudio.process, clipAudioSettingsOf(clip)),
          ),
        );
      }
    }
  }

  visuals.sort((a, b) {
    final byTrack = a.trackIndex.compareTo(b.trackIndex);
    if (byTrack != 0) return byTrack;
    final byStart = a.timelineStartMs.compareTo(b.timelineStartMs);
    if (byStart != 0) return byStart;
    return a.clipId.compareTo(b.clipId);
  });
  audios.sort((a, b) {
    final byStart = a.timelineStartMs.compareTo(b.timelineStartMs);
    return byStart != 0 ? byStart : a.clipId.compareTo(b.clipId);
  });

  if (settings.includeAudio && audios.isEmpty) {
    warnings.add(
      'The timeline has no audible clips; the export has no audio stream.',
    );
  }

  return RenderPlan(
    settings: settings,
    width: settings.width,
    height: settings.height,
    fps: settings.fps,
    durationMs: duration,
    outputPath: outputPath,
    visuals: visuals,
    audios: audios,
    warnings: warnings,
    audioSettings: project.extensions.audio,
  );
}

/// Keyframe boundaries of every animated visual property of [clip], plus the
/// clip ends, sorted and de-duplicated.
List<int> visualKeyframeBoundaries(TimelineClip clip, int dur) {
  final points = <int>{0, dur};
  for (final k in clip.keyframes) {
    if (k.property == KeyframeProperties.opacity ||
        k.property == KeyframeProperties.positionX ||
        k.property == KeyframeProperties.positionY ||
        k.property == KeyframeProperties.scaleX ||
        k.property == KeyframeProperties.scaleY ||
        k.property == KeyframeProperties.rotation ||
        KeyframeProperties.color.contains(k.property)) {
      points.add(k.timeMs.clamp(0, dur).toInt());
    }
  }
  final sorted = points.toList()..sort();
  return sorted;
}

List<PlanSegment> _segmentsFor(TimelineClip clip, int dur) {
  final bounds = visualKeyframeBoundaries(clip, dur);
  final result = <PlanSegment>[];
  for (var i = 0; i < bounds.length - 1; i++) {
    final a = bounds[i];
    final b = bounds[i + 1];
    if (b <= a) continue;
    final mid = (a + b) ~/ 2;
    result.add(
      PlanSegment(
        startMs: a,
        endMs: b,
        transform: resolvedTransformAt(clip, mid),
        opacity: resolvedOpacityAt(clip, mid),
        color: resolvedColorAt(clip, mid),
      ),
    );
  }
  if (result.isEmpty) {
    result.add(
      PlanSegment(
        startMs: 0,
        endMs: dur,
        transform: resolvedTransformAt(clip, 0),
        opacity: resolvedOpacityAt(clip, 0),
        color: resolvedColorAt(clip, 0),
      ),
    );
  }
  return result;
}

List<PlanVolumeSegment> _volumeSegmentsFor(
  TimelineClip clip,
  int dur,
  double trackVolume,
) {
  final bounds = <int>{0, dur};
  for (final k in clip.keyframes) {
    if (k.property == KeyframeProperties.volume) {
        bounds.add(k.timeMs.clamp(0, dur).toInt());
    }
  }
  final sorted = bounds.toList()..sort();
  final result = <PlanVolumeSegment>[];
  for (var i = 0; i < sorted.length - 1; i++) {
    final a = sorted[i];
    final b = sorted[i + 1];
    if (b <= a) continue;
    final mid = (a + b) ~/ 2;
    final vol = (resolvedVolumeAt(clip, mid) * trackVolume)
        .clamp(0.0, 4.0)
        .toDouble();
    result.add(PlanVolumeSegment(startMs: a, endMs: b, volume: vol));
  }
  if (result.isEmpty) {
    result.add(
      PlanVolumeSegment(
        startMs: 0,
        endMs: dur,
        volume: (clip.volume * trackVolume).clamp(0.0, 4.0).toDouble(),
      ),
    );
  }
  return result;
}
