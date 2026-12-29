import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';

/// One spoken word with its timing on the timeline.
class SubtitleWord {
  const SubtitleWord({required this.text, required this.startMs, required this.endMs});

  final String text;
  final int startMs;
  final int endMs;

  int get durationMs => endMs - startMs;

  SubtitleWord shift(int deltaMs) => SubtitleWord(text: text, startMs: startMs + deltaMs, endMs: endMs + deltaMs);

  factory SubtitleWord.fromJson(JsonMap json, {String path = 'word'}) {
    return SubtitleWord(
      text: JsonRead.string(json, 'text', path),
      startMs: JsonRead.integer(json, 'startMs', path),
      endMs: JsonRead.integer(json, 'endMs', path),
    );
  }

  JsonMap toJson() => {'text': text, 'startMs': startMs, 'endMs': endMs};
}

/// One subtitle line range.
class SubtitleCue {
  const SubtitleCue({
    required this.id,
    required this.startMs,
    required this.endMs,
    required this.text,
    this.styleId,
    this.words = const [],
  });

  final String id;
  final int startMs;
  final int endMs;
  final String text;

  /// Name of a style in `project.extensions.subtitleStyles`, or null for the
  /// default style.
  final String? styleId;

  /// Word timings used for karaoke highlight and word-boundary snapping.
  final List<SubtitleWord> words;

  SubtitleCue copyWith({
    String? id,
    int? startMs,
    int? endMs,
    String? text,
    String? styleId,
    bool clearStyleId = false,
    List<SubtitleWord>? words,
  }) {
    return SubtitleCue(
      id: id ?? this.id,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      text: text ?? this.text,
      styleId: clearStyleId ? null : (styleId ?? this.styleId),
      words: words ?? this.words,
    );
  }
}

/// Text subtitle file formats the engine can read and write.
enum SubtitleFormat { srt, vtt, ass }

/// Subtitles: storing cues in the project, importing and exporting subtitle
/// files, and (in a later phase) speech-to-text transcription.
///
/// Storage convention: cues are clips on tracks of type
/// [TrackType.subtitle]. The clip text lives in `clip.extensions['text']`,
/// the optional style name in `clip.extensions['styleId']`, and the cue time
/// range maps to `timelineStartMs` and `durationMs` at speed 1.
abstract interface class SubtitleEngine {
  /// All cues of the project in timeline order.
  List<SubtitleCue> readCues(Project project);

  /// Returns a new project with the subtitle tracks replaced by [cues].
  Project writeCues(Project project, List<SubtitleCue> cues);

  /// Serializes the project's cues into [format].
  String export(Project project, {SubtitleFormat format = SubtitleFormat.srt});

  /// Parses [content] and returns a new project with the cues added or
  /// replaced. Throws [EngineException] with code `invalid_subtitle_file`
  /// when the file cannot be parsed.
  Project import(
    Project project, {
    required String content,
    required SubtitleFormat format,
    bool replaceExisting = false,
  });

  /// Generates cues from the speech in [mediaId]. Implemented in the AI phase.
  Future<List<SubtitleCue>> transcribe(
    Project project, {
    required String mediaId,
    required String filePath,
    String? languageCode,
  });
}
