import 'package:zeron_ai_video_studio/engines/ai_director.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart' show findClip;

/// Validates timecodes against the real duration of the source media.
///
/// A director plan may only reference cuts and timecodes that the media
/// analysis actually produced. Every step that references a source clip or
/// media must have its timecodes within `[0, mediaDuration]`. Anything out
/// of range is rejected (dropped), never clamped, so the user sees that the
/// model invented a number.
class TimecodeValidator {
  const TimecodeValidator();

  /// Returns true when [startMs]..[endMs] fit inside the duration of the media
  /// referenced by [mediaId] in [project]. When [mediaId] is null or the media
  /// has no duration, the range is accepted (no media to validate against).
  bool isRangeValid(
    Project project,
    String? mediaId,
    int? startMs,
    int? endMs,
  ) {
    if (startMs == null || endMs == null) return true;
    if (startMs < 0 || endMs < startMs) return false;
    if (mediaId == null) return true;
    final media = project.mediaById(mediaId);
    if (media == null) return false;
    final duration = media.durationMs;
    if (duration == null) return true;
    return endMs <= duration && startMs <= duration;
  }

  /// Returns true when a single timecode fits inside the media duration.
  bool isTimecodeValid(Project project, String? mediaId, int? timeMs) {
    if (timeMs == null) return true;
    if (timeMs < 0) return false;
    if (mediaId == null) return true;
    final media = project.mediaById(mediaId);
    if (media == null) return false;
    final duration = media.durationMs;
    if (duration == null) return true;
    return timeMs <= duration;
  }

  /// Validates a single [TimelineClip] against its source media duration.
  bool isClipValid(Project project, TimelineClip clip) {
    if (clip.sourceRef == null) return true;
    final media = project.mediaById(clip.sourceRef!);
    if (media == null) return false;
    final duration = media.durationMs;
    if (duration == null) return true;
    return clip.startInSourceMs >= 0 &&
        clip.durationMs > 0 &&
        clip.startInSourceMs + clip.durationMs <= duration;
  }

  /// Filters [steps] keeping only those whose timecodes are in range for the
  /// referenced media. Returns the surviving steps and the count dropped.
  ({List<DirectorStep> valid, int dropped}) filterSteps(
    Project project,
    List<DirectorStep> steps,
  ) {
    final valid = <DirectorStep>[];
    var dropped = 0;
    for (final step in steps) {
      String? resolvedMediaId;
      if (step.clipId != null) {
        final loc = findClip(project, step.clipId!);
        if (loc != null) resolvedMediaId = loc.clip.sourceRef;
      }
      resolvedMediaId ??= step.parameters['mediaId'] as String?;

      final rangeOk = isRangeValid(
        project,
        resolvedMediaId,
        step.startMs,
        step.endMs,
      );
      if (!rangeOk) {
        dropped++;
        continue;
      }
      final inMs = step.parameters['inMs'] as int?;
      final outMs = step.parameters['outMs'] as int?;
      if (inMs != null || outMs != null) {
        if (!isRangeValid(project, resolvedMediaId, inMs, outMs)) {
          dropped++;
          continue;
        }
      }
      valid.add(step);
    }
    return (valid: valid, dropped: dropped);
  }
}