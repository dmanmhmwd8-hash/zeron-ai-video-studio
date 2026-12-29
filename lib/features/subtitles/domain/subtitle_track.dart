import 'package:zeron_ai_video_studio/features/editor/domain/editor_models.dart';

/// A subtitle track: the subtitle clips placed on the timeline.
///
/// Phase 3: subtitles are stored as a dedicated track type so they can be
/// moved, trimmed and toggled like any other clip. The subtitle editor writes
/// into this track; the render engine burns it in.
class SubtitleTrack {
  const SubtitleTrack({required this.id, required this.clips});

  final String id;
  final List<SubtitleClip> clips;

  SubtitleTrack copyWith({String? id, List<SubtitleClip>? clips}) {
    return SubtitleTrack(id: id ?? this.id, clips: clips ?? this.clips);
  }
}

class SubtitleClip {
  const SubtitleClip({
    required this.id,
    required this.startMs,
    required this.endMs,
    required this.text,
    this.style,
  });

  final String id;
  final int startMs;
  final int endMs;
  final String text;
  final SubtitleStyle? style;

  SubtitleClip copyWith({
    String? id,
    int? startMs,
    int? endMs,
    String? text,
    SubtitleStyle? style,
  }) {
    return SubtitleClip(
      id: id ?? this.id,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      text: text ?? this.text,
      style: style ?? this.style,
    );
  }
}

class SubtitleStyle {
  const SubtitleStyle({
    this.fontFamily,
    this.fontSize = 24,
    this.color = 0xFFFFFFFF,
    this.backgroundColor = 0x80000000,
    this.bold = false,
    this.italic = false,
    this.alignment = 2,
  });

  final String? fontFamily;
  final double fontSize;
  final int color;
  final int backgroundColor;
  final bool bold;
  final bool italic;
  final int alignment;
}
