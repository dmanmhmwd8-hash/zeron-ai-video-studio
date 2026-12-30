import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

/// Removes subtitle cues whose text is a filler word.
class CutFillerCuesCommand extends TimelineCommand {
  const CutFillerCuesCommand({this.fillerWords = const {}});

  final Set<String> fillerWords;

  static const _defaultFillers = <String>{
    'أه', 'أمم', 'يعني', 'مثل', 'كذا', 'ها', 'أو', 'uh', 'um', 'like',
  };

  @override
  String get labelKey => 'editRemoveClip';

  @override
  Project apply(Project project) {
    final cues = readSubtitleCues(project);
    final fillers = fillerWords.isEmpty ? _defaultFillers : fillerWords;
    final filtered = <SubtitleCue>[];
    for (final cue in cues) {
      if (!_isFiller(cue.text, fillers)) {
        filtered.add(cue);
      }
    }
    return writeSubtitleCues(project, filtered);
  }

  bool _isFiller(String text, Set<String> fillers) {
    final normalized = text.trim().toLowerCase();
    return fillers.contains(normalized);
  }
}

/// Removes duplicate consecutive subtitle cues (repeats).
class RemoveRepeatCuesCommand extends TimelineCommand {
  const RemoveRepeatCuesCommand();

  @override
  String get labelKey => 'editRemoveClip';

  @override
  Project apply(Project project) {
    final cues = readSubtitleCues(project);
    final result = <SubtitleCue>[];
    for (final cue in cues) {
      if (result.isNotEmpty && result.last.text.trim().toLowerCase() == cue.text.trim().toLowerCase()) {
        continue;
      }
      result.add(cue);
    }
    return writeSubtitleCues(project, result);
  }
}

/// Removes subtitle cues that fall entirely within a silence gap longer than
/// [minSilenceMs] between the previous and next cue.
class CutSilenceCuesCommand extends TimelineCommand {
  const CutSilenceCuesCommand({this.minSilenceMs = 500});

  final int minSilenceMs;

  @override
  String get labelKey => 'editTrim';

  @override
  Project apply(Project project) {
    final cues = readSubtitleCues(project);
    if (cues.length < 2) return project;
    final sorted = [...cues];
    sorted.sort((a, b) => a.startMs.compareTo(b.startMs));
    final result = <SubtitleCue>[sorted.first];
    for (var i = 1; i < sorted.length; i++) {
      final prev = sorted[i - 1];
      final curr = sorted[i];
      final gap = curr.startMs - prev.endMs;
      if (gap < minSilenceMs) {
        result.add(curr);
      }
    }
    return writeSubtitleCues(project, result);
  }
}
