import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_extensions.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// Small builders shared by the Phase 2 tests. They create valid projects,
/// media, tracks and clips without touching the disk.

final DateTime testEpoch = DateTime.utc(2026, 5, 1, 10);

Project buildProject({
  List<MediaSource> media = const [],
  List<TimelineTrack> tracks = const [],
  int fps = 30,
  String id = 'p_timeline',
}) {
  const aspect = AspectRatioSpec.landscape16x9;
  final settings = ProjectSettings(
    aspectRatio: aspect,
    fps: fps,
    resolution: ResolutionSpec.forRatio(aspect, ResolutionPreset.p1080),
  );
  return Project(
    id: id,
    name: 'Timeline test',
    createdAt: testEpoch,
    updatedAt: testEpoch,
    settings: settings,
    exportSettings: ExportSettings.defaultsFor(settings),
    mediaSources: media,
    tracks: tracks,
    extensions: const ProjectExtensions(),
  );
}

MediaSource videoMedia(String id, {int? durationMs = 10000, bool hasAudio = true}) {
  return MediaSource(
    id: id,
    name: '$id.mp4',
    type: MediaType.video,
    storageMode: MediaStorageMode.copy,
    relativePath: 'media/$id.mp4',
    sizeBytes: 1024,
    durationMs: durationMs,
    width: 1920,
    height: 1080,
    fps: 30,
    hasAudio: hasAudio,
    importedAt: testEpoch,
  );
}

MediaSource imageMedia(String id) {
  return MediaSource(
    id: id,
    name: '$id.jpg',
    type: MediaType.image,
    storageMode: MediaStorageMode.copy,
    relativePath: 'media/$id.jpg',
    sizeBytes: 512,
    width: 1280,
    height: 720,
    hasAudio: false,
    importedAt: testEpoch,
  );
}

MediaSource audioMedia(String id, {int? durationMs = 10000}) {
  return MediaSource(
    id: id,
    name: '$id.mp3',
    type: MediaType.audio,
    storageMode: MediaStorageMode.copy,
    relativePath: 'media/$id.mp3',
    sizeBytes: 2048,
    durationMs: durationMs,
    hasAudio: true,
    importedAt: testEpoch,
  );
}

TimelineTrack buildTrack(
  String id,
  TrackType type, {
  String? name,
  bool enabled = true,
  bool locked = false,
  bool muted = false,
  bool solo = false,
  double volume = 1,
  List<TimelineClip> clips = const [],
  List<TransitionInstance> transitions = const [],
}) {
  return TimelineTrack(
    id: id,
    type: type,
    name: name ?? id,
    enabled: enabled,
    locked: locked,
    muted: muted,
    solo: solo,
    volume: volume,
    clips: clips,
    transitions: transitions,
  );
}

TimelineClip buildClip(
  String id, {
  String? sourceRef,
  String? label,
  int timelineStartMs = 0,
  int startInSourceMs = 0,
  int durationMs = 1000,
  double speed = 1,
  double volume = 1,
  double opacity = 1,
  bool enabled = true,
  ClipTransform transform = ClipTransform.identity,
  List<Keyframe> keyframes = const [],
  List<EffectInstance> effects = const [],
  TextStyleSpec? textStyle,
  SubtitleStyleSpec? subtitleStyle,
  Map<String, dynamic> extensions = const {},
}) {
  return TimelineClip(
    id: id,
    sourceRef: sourceRef,
    label: label,
    timelineStartMs: timelineStartMs,
    startInSourceMs: startInSourceMs,
    durationMs: durationMs,
    speed: speed,
    volume: volume,
    opacity: opacity,
    enabled: enabled,
    transform: transform,
    keyframes: keyframes,
    effects: effects,
    textStyle: textStyle,
    subtitleStyle: subtitleStyle,
    extensions: extensions,
  );
}

/// A text clip as the editor creates it (no media source, text in extensions).
TimelineClip textClip(
  String id, {
  String text = 'Hello',
  int timelineStartMs = 0,
  int durationMs = 3000,
}) {
  return TimelineClip(
    id: id,
    label: text,
    timelineStartMs: timelineStartMs,
    durationMs: durationMs,
    textStyle: TextStyleSpec.standard,
    extensions: {'text': text},
  );
}

/// A subtitle clip as the editor creates it.
TimelineClip subtitleClip(
  String id, {
  String text = 'Caption',
  int timelineStartMs = 0,
  int durationMs = 2000,
}) {
  return TimelineClip(
    id: id,
    label: text,
    timelineStartMs: timelineStartMs,
    durationMs: durationMs,
    subtitleStyle: SubtitleStyleSpec.standard,
    extensions: {'text': text},
  );
}

/// Stable serialized form used to compare projects in tests.
String projectJsonFingerprint(Project project) {
  return project.toJson().toString();
}
