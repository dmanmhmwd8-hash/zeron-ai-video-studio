import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_operations.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';

List<SubtitleCue> _allCuesWithStyle(Project project, String styleId) {
  return [
    for (final cue in readSubtitleCues(project)) cue.copyWith(styleId: styleId),
  ];
}

/// Adds one subtitle cue.
class AddSubtitleCueCommand extends TimelineCommand {
  const AddSubtitleCueCommand({required this.cue});

  final SubtitleCue cue;

  @override
  String get labelKey => 'editAddClip';

  @override
  Project apply(Project project) {
    validateSubtitleCue(cue);
    final cues = readSubtitleCues(project);
    if (cues.any((c) => c.id == cue.id)) {
      throw EngineException('duplicate_clip_id', 'A subtitle cue with id "${cue.id}" already exists.');
    }
    return writeSubtitleCues(project, [...cues, cue]);
  }
}

/// Changes the text, timing, style or word timings of one cue.
///
/// Timing changes snap to the nearest word boundary when the words are close.
/// Throws `invalid_subtitle_cue` when the new range is empty or overlaps a
/// neighbouring cue.
class UpdateSubtitleCueCommand extends TimelineCommand {
  const UpdateSubtitleCueCommand({
    required this.cueId,
    this.text,
    this.startMs,
    this.endMs,
    this.styleId,
    this.words,
    this.snapToWords = true,
  });

  final String cueId;
  final String? text;
  final int? startMs;
  final int? endMs;
  final String? styleId;
  final List<SubtitleWord>? words;
  final bool snapToWords;

  @override
  String get labelKey => 'editText';

  @override
  Project apply(Project project) {
    final cues = readSubtitleCues(project);
    final index = cues.indexWhere((c) => c.id == cueId);
    if (index < 0) {
      throw EngineException('subtitle_not_found', 'Subtitle cue "$cueId" does not exist.');
    }
    final current = cues[index];
    final prevEnd = index > 0 ? cues[index - 1].endMs : 0;
    final nextStart = index + 1 < cues.length ? cues[index + 1].startMs : null;
    var start = startMs ?? current.startMs;
    var end = endMs ?? current.endMs;
    if (snapToWords && current.words.isNotEmpty) {
      if (startMs != null) {
        start = snapToWordBoundary(current.words, start, toleranceMs: 300, minMs: prevEnd - 1, maxMs: nextStart ?? end);
        if (start < prevEnd) start = startMs!;
      }
      if (endMs != null) {
        end = snapToWordBoundary(current.words, end, toleranceMs: 300, minMs: prevEnd - 1, maxMs: nextStart ?? end + 1);
        if (nextStart != null && end > nextStart) end = endMs!;
      }
    }
    if (end <= start) {
      throw EngineException('invalid_subtitle_cue', 'Subtitle cue "$cueId" must end after it starts.');
    }
    if (start < prevEnd) {
      throw EngineException('subtitle_overlap', 'The cue would overlap the cue before it.');
    }
    if (nextStart != null && end > nextStart) {
      throw EngineException('subtitle_overlap', 'The cue would overlap the cue after it.');
    }
    final updated = current.copyWith(
      text: text,
      startMs: start,
      endMs: end,
      styleId: styleId,
      words: words,
    );
    final next = [...cues]..[index] = updated;
    return writeSubtitleCues(project, next);
  }
}

/// Deletes one subtitle cue.
class RemoveSubtitleCueCommand extends TimelineCommand {
  const RemoveSubtitleCueCommand({required this.cueId});

  final String cueId;

  @override
  String get labelKey => 'editRemoveClip';

  @override
  Project apply(Project project) {
    final cues = readSubtitleCues(project);
    if (!cues.any((c) => c.id == cueId)) {
      throw EngineException('subtitle_not_found', 'Subtitle cue "$cueId" does not exist.');
    }
    return writeSubtitleCues(project, [
      for (final cue in cues)
        if (cue.id != cueId) cue,
    ]);
  }
}

/// Splits one cue at [atMs] (snapped to the nearest word boundary).
class SplitSubtitleCueCommand extends TimelineCommand {
  const SplitSubtitleCueCommand({required this.cueId, required this.atMs, required this.newId});

  final String cueId;
  final int atMs;
  final String Function() newId;

  @override
  String get labelKey => 'editSplit';

  @override
  Project apply(Project project) {
    final cues = readSubtitleCues(project);
    final index = cues.indexWhere((c) => c.id == cueId);
    if (index < 0) {
      throw EngineException('subtitle_not_found', 'Subtitle cue "$cueId" does not exist.');
    }
    final (left, right) = splitSubtitleCue(cues[index], atMs, newId: newId());
    final next = [...cues]..[index] = left;
    next.insert(index + 1, right);
    return writeSubtitleCues(project, next);
  }
}

/// Merges the cue [firstId] with the cue that follows it in timeline order.
class MergeSubtitleCuesCommand extends TimelineCommand {
  const MergeSubtitleCuesCommand({required this.firstId});

  final String firstId;

  @override
  String get labelKey => 'editSubtitleMerge';

  @override
  Project apply(Project project) {
    final cues = readSubtitleCues(project);
    final index = cues.indexWhere((c) => c.id == firstId);
    if (index < 0) {
      throw EngineException('subtitle_not_found', 'Subtitle cue "$firstId" does not exist.');
    }
    if (index + 1 >= cues.length) {
      throw const EngineException('cannot_merge', 'There is no next subtitle cue to merge with.');
    }
    final merged = mergeSubtitleCues(cues[index], cues[index + 1]);
    final next = [...cues];
    next.removeAt(index + 1);
    next[index] = merged;
    return writeSubtitleCues(project, next);
  }
}

/// Replaces all cues (import, transcription, clear).
class ReplaceSubtitleCuesCommand extends TimelineCommand {
  const ReplaceSubtitleCuesCommand({required this.cues, required this.labelKeyValue});

  final List<SubtitleCue> cues;
  final String labelKeyValue;

  @override
  String get labelKey => labelKeyValue;

  @override
  Project apply(Project project) => writeSubtitleCues(project, cues);
}

/// Points every cue at [styleId], creating the style from [presetId] when the
/// style does not exist yet.
class ApplySubtitleStyleCommand extends TimelineCommand {
  const ApplySubtitleStyleCommand({required this.styleId, this.presetId});

  final String styleId;
  final String? presetId;

  @override
  String get labelKey => 'editSubtitleStyle';

  @override
  Project apply(Project project) {
    var next = project;
    if (presetId != null) {
      final preset = SubtitleStylePresets.byId(presetId);
      if (preset == null) {
        throw EngineException('style_not_found', 'Subtitle style "$presetId" does not exist.');
      }
      next = writeSubtitleStyle(next, styleId, preset.style);
    } else if (!next.extensions.subtitleStyles.containsKey(styleId)) {
      final preset = SubtitleStylePresets.byId(styleId);
      if (preset == null) {
        throw EngineException('style_not_found', 'Subtitle style "$styleId" does not exist.');
      }
      next = writeSubtitleStyle(next, styleId, preset.style);
    }
    return writeSubtitleCues(next, _allCuesWithStyle(next, styleId));
  }
}

/// Edits the named style sheet (the style all cues with that name use).
class SetSubtitleStyleCommand extends TimelineCommand {
  const SetSubtitleStyleCommand({required this.styleId, required this.style});

  final String styleId;
  final SubtitleStyleSpec style;

  @override
  String get labelKey => 'editSubtitleStyle';

  @override
  Project apply(Project project) => writeSubtitleStyle(project, styleId, style);
}

/// Turns subtitle burn-in on the export on or off.
class SetSubtitleBurnInCommand extends TimelineCommand {
  const SetSubtitleBurnInCommand({required this.enabled});

  final bool enabled;

  @override
  String get labelKey => 'editSubtitleStyle';

  @override
  Project apply(Project project) => setSubtitleBurnIn(project, enabled);
}
