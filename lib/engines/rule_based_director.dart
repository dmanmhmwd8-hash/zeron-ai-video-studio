import 'dart:math' as math;

import 'package:zeron_ai_video_studio/engines/ai_director.dart';
import 'package:zeron_ai_video_studio/engines/ai_director_mode.dart';
import 'package:zeron_ai_video_studio/engines/timecode_validator.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';

/// Deterministic director. Produces a plan from real media only; never
/// invents timecodes. Falls back to this when the local model is unavailable.
class RuleBasedDirector implements AiDirector {
  RuleBasedDirector({this.validator = const TimecodeValidator()});

  final TimecodeValidator validator;
  final DirectorMode mode = DirectorMode.ruleBased;

  @override
  Future<DirectorPlan> plan(Project project, DirectorBrief brief) async {
    final locale = brief.localeCode;
    final isAr = locale == 'ar';
    final videoMedia = project.mediaSources
        .where((m) => m.type == MediaType.video)
        .toList();
    // Order by duration ascending (shorter shots first ~ motion heuristic).
    videoMedia.sort((a, b) =>
        (a.durationMs ?? 0).compareTo(b.durationMs ?? 0));

    final steps = <DirectorStep>[];
    var timelineCursor = 0;
    var i = 0;
    for (final media in videoMedia) {
      final dur = media.durationMs;
      if (dur == null || dur <= 0) continue;
      // Cut leading/trailing silence placeholder: trim 5% head/tail when long.
      final trim = dur > 2000 ? (dur * 0.05).round() : 0;
      final inMs = trim;
      final outMs = dur - trim;
      if (outMs <= inMs) continue;
      final clipDur = outMs - inMs;
      final id = 'rb_cut_$i';
      steps.add(DirectorStep(
        id: id,
        kind: DirectorStepKind.cut,
        description: isAr
            ? 'قص ${media.name} من ${_fmt(inMs)} إلى ${_fmt(outMs)}'
            : 'Cut ${media.name} from ${_fmt(inMs)} to ${_fmt(outMs)}',
        startMs: inMs,
        endMs: outMs,
        parameters: {
          'mediaId': media.id,
          'inMs': inMs,
          'outMs': outMs,
          'timelineStartMs': timelineCursor,
          'durationMs': clipDur,
        },
      ));
      timelineCursor += clipDur;
      i++;
    }

    // Validate timecodes against real media.
    final filtered = validator.filterSteps(project, steps);
    final validSteps = filtered.valid;

    final title = isAr ? 'مونتاج تلقائي (قواعد)' : 'Auto montage (rules)';
    final summary = isAr
        ? 'تم إنشاء ${validSteps.length} قطع من ${videoMedia.length} مقاطع.'
        : 'Generated ${validSteps.length} cuts from ${videoMedia.length} clips.';

    return DirectorPlan(
      id: 'rb_plan_${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      summary: summary,
      steps: validSteps,
      createdAt: DateTime.now(),
      localeCode: locale,
      estimatedDurationMs: timelineCursor,
      directorMode: DirectorMode.ruleBased,
    );
  }

  @override
  Future<DirectorPlan> revise(
      Project project, DirectorPlan plan, String feedback) async {
    // Rule-based director does not revise; return the same plan.
    return plan;
  }

  @override
  Future<Project> applyPlan(
    Project project,
    DirectorPlan plan, {
    Set<String>? acceptedStepIds,
  }) async {
    final accepted = acceptedStepIds == null
        ? plan.steps
        : plan.steps.where((s) => acceptedStepIds.contains(s.id)).toList();

    // Ensure a video track exists.
    var working = project;
    String? videoTrackId;
    for (final t in working.tracks) {
      if (t.type == TrackType.video) {
        videoTrackId = t.id;
        break;
      }
    }
    if (videoTrackId == null) {
      final track = TimelineTrack(
        id: 'v_director',
        type: TrackType.video,
        name: 'فيديو',
      );
      working = addTrack(working, track);
      videoTrackId = track.id;
    }

    var clipIndex = working.allClips.length;
    var timelineCursor = 0;
    // Compute starting cursor from existing clips on track.
    final track = trackById(working, videoTrackId);
    if (track != null && track.clips.isNotEmpty) {
      timelineCursor = track.clips.map((c) => c.timelineEndMs).reduce(math.max);
    }

    for (final step in accepted) {
      if (step.kind != DirectorStepKind.cut) continue;
      final mediaId = step.parameters['mediaId'] as String?;
      if (mediaId == null) continue;
      final media = working.mediaById(mediaId);
      if (media == null) continue;
      final inMs = (step.parameters['inMs'] as int?) ?? step.startMs ?? 0;
      final outMs = (step.parameters['outMs'] as int?) ?? step.endMs ?? (media.durationMs ?? 0);
      if (outMs <= inMs) continue;
      final clipDur = outMs - inMs;
      // Validate against media duration.
      final duration = media.durationMs;
      if (duration != null && outMs > duration) continue;
      final clip = TimelineClip(
        id: 'dir_clip_${clipIndex++}',
        sourceRef: mediaId,
        label: media.name,
        startInSourceMs: inMs,
        timelineStartMs: (step.parameters['timelineStartMs'] as int?) ?? timelineCursor,
        durationMs: clipDur,
      );
      // Validate clip.
      if (!validator.isClipValid(working, clip)) continue;
      try {
        working = addClip(working, videoTrackId, clip);
      } catch (_) {
        // Skip clips that fail (overlap etc.).
        continue;
      }
      timelineCursor += clipDur;
    }
    return working;
  }

  static String _fmt(int ms) {
    final s = ms ~/ 1000;
    final m = s ~/ 60;
    final rem = s % 60;
    return '$m:${rem.toString().padLeft(2, '0')}';
  }
}