import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Track kinds that draw pixels on the frame.
bool isVisualTrackType(TrackType type) => switch (type) {
  TrackType.video ||
  TrackType.image ||
  TrackType.text ||
  TrackType.subtitle ||
  TrackType.overlay ||
  TrackType.pictureInPicture => true,
  TrackType.audio || TrackType.effect => false,
};

/// Track kinds whose clips can produce sound. Video clips may carry audio.
bool isAudioTrackType(TrackType type) =>
    type == TrackType.audio || type == TrackType.video;

/// One clip that is active at a timeline time, with its mapped source time.
class ResolvedClip {
  const ResolvedClip({
    required this.track,
    required this.clip,
    required this.layerIndex,
    required this.clipIndex,
    required this.localMs,
    required this.sourceTimeMs,
    required this.visible,
    required this.audible,
    required this.effectiveVolume,
  });

  final TimelineTrack track;
  final TimelineClip clip;

  /// Index of the track in `project.tracks`. Higher is on top for visuals.
  final int layerIndex;

  /// Index of the clip inside its track list, used as a stable tie-breaker.
  final int clipIndex;

  /// Time since the clip started on the timeline (`0 .. timelineDurationMs - 1`).
  final int localMs;

  /// Source time in milliseconds: `startInSourceMs + localMs * speed`.
  final double sourceTimeMs;

  /// The clip is on an enabled visual track and is itself visible.
  final bool visible;

  /// The clip is audible: enabled audio source, unlocked audio path (track not
  /// muted and solo rules respected) and a non-zero volume.
  final bool audible;

  /// `clip.volume * track.volume`.
  final double effectiveVolume;

  /// Source time rounded to whole milliseconds.
  int get sourceMs => sourceTimeMs.round();

  /// Track is locked against edits. Locking does not change playback.
  bool get locked => track.locked;

  /// Progress through the clip, `0 .. 1`.
  double get progress =>
      clip.timelineDurationMs <= 0 ? 0 : localMs / clip.timelineDurationMs;

  @override
  String toString() =>
      'ResolvedClip(${clip.id} on ${track.id} @ $localMs ms -> source ${sourceTimeMs.toStringAsFixed(1)} ms, '
      'visible: $visible, audible: $audible)';
}

/// Everything the preview and the audio path need to know at one timeline time.
class TimelineResolution {
  const TimelineResolution({
    required this.timelineMs,
    required this.visibleClips,
    required this.audibleClips,
  });

  static const TimelineResolution empty = TimelineResolution(
    timelineMs: 0,
    visibleClips: [],
    audibleClips: [],
  );

  final int timelineMs;

  /// Visible clips ordered from the bottom layer to the top layer, then by
  /// start time and clip order inside a track. Overlapping clips on the same
  /// track all appear here.
  final List<ResolvedClip> visibleClips;

  /// Audible clips in the same bottom-to-top order.
  final List<ResolvedClip> audibleClips;

  bool get isEmpty => visibleClips.isEmpty && audibleClips.isEmpty;

  /// Topmost visible clip, or null when nothing is visible.
  ResolvedClip? get topVisual =>
      visibleClips.isEmpty ? null : visibleClips.last;

  /// Visible clips on one track, bottom to top.
  List<ResolvedClip> visibleOnTrack(String trackId) => [
    for (final r in visibleClips)
      if (r.track.id == trackId) r,
  ];

  /// Audible clips on one track.
  List<ResolvedClip> audibleOnTrack(String trackId) => [
    for (final r in audibleClips)
      if (r.track.id == trackId) r,
  ];
}

/// Resolves which clips are visible and audible at [timelineMs], and what
/// their source time is.
///
/// Rules, in one place so preview, audio and export agree:
///
/// * A clip is active when `timelineStartMs <= t < timelineEndMs` and its
///   timeline duration (`round(durationMs / speed)`) is greater than zero.
///   Zero-length clips are never active. Clips that end before or start after
///   `t` are ignored; `t` beyond the end of the timeline resolves to nothing.
/// * Source time is `startInSourceMs + (t - timelineStartMs) * speed`.
/// * Visibility: visual track (`video`, `image`, `text`, `subtitle`,
///   `overlay`, `pictureInPicture`), track enabled, clip enabled and
///   `opacity > 0`. Solo and mute only affect sound; a locked track still
///   plays, it only rejects edits.
/// * Audibility: `audio` or `video` track, track enabled, not muted, solo
///   rules respected (when any audio-capable track is solo, only solo tracks
///   are audible), clip enabled and `clip.volume * track.volume > 0`.
/// * Gaps produce no clips. Overlaps on one track return every active clip;
///   layers are ordered bottom to top by track order in the project.
/// * `effect` tracks carry no clips of their own and never resolve.
TimelineResolution resolveTimeline(Project project, int timelineMs) {
  final tracks = project.tracks;
  var anySolo = false;
  for (final track in tracks) {
    if (track.solo && isAudioTrackType(track.type)) {
      anySolo = true;
      break;
    }
  }

  final visible = <_Sortable>[];
  final audible = <_Sortable>[];

  for (var layer = 0; layer < tracks.length; layer++) {
    final track = tracks[layer];
    if (!track.enabled) continue;
    final isVisualTrack = isVisualTrackType(track.type);
    final isAudioTrack = isAudioTrackType(track.type);
    if (!isVisualTrack && !isAudioTrack) continue;

    final soloAllowsAudio = !anySolo || track.solo;
    final trackAudible =
        isAudioTrack && soloAllowsAudio && !track.muted && track.volume > 0;

    for (var index = 0; index < track.clips.length; index++) {
      final clip = track.clips[index];
      final duration = clip.timelineDurationMs;
      if (duration <= 0) continue;
      if (timelineMs < clip.timelineStartMs || timelineMs >= clip.timelineEndMs) {
          continue;
      }

      final clipVisible = isVisualTrack && clip.enabled && clip.opacity > 0;
      final clipAudible = trackAudible && clip.enabled && clip.volume > 0;
      if (!clipVisible && !clipAudible) continue;

      final local = timelineMs - clip.timelineStartMs;
      final resolved = ResolvedClip(
        track: track,
        clip: clip,
        layerIndex: layer,
        clipIndex: index,
        localMs: local,
        sourceTimeMs: clip.startInSourceMs + local * clip.speed,
        visible: clipVisible,
        audible: clipAudible,
        effectiveVolume: clip.volume * track.volume,
      );
      final entry = _Sortable(resolved);
      if (clipVisible) visible.add(entry);
      if (clipAudible) audible.add(entry);
    }
  }

  visible.sort(_compare);
  audible.sort(_compare);

  return TimelineResolution(
    timelineMs: timelineMs,
    visibleClips: [for (final entry in visible) entry.resolved],
    audibleClips: [for (final entry in audible) entry.resolved],
  );
}

int _compare(_Sortable a, _Sortable b) {
  final byLayer = a.resolved.layerIndex.compareTo(b.resolved.layerIndex);
  if (byLayer != 0) return byLayer;
  final byStart = a.resolved.clip.timelineStartMs.compareTo(
    b.resolved.clip.timelineStartMs,
  );
  if (byStart != 0) return byStart;
  return a.resolved.clipIndex.compareTo(b.resolved.clipIndex);
}

class _Sortable {
  _Sortable(this.resolved);

  final ResolvedClip resolved;
}
