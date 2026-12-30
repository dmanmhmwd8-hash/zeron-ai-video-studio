import 'package:zeron_ai_video_studio/engines/ai_director_mode.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';

/// What the user wants the director to do. Free-text wishes from the owner go
/// into [goal] and [notes]; structured wishes use the other fields.
class DirectorBrief {
  const DirectorBrief({
    required this.goal,
    required this.localeCode,
    this.style,
    this.targetDurationMs,
    this.notes,
    this.allowMusic = false,
  });

  /// The main instruction, for example "make a 30 second teaser from this
  /// footage".
  final String goal;

  /// Language of the brief and of the plan text (`ar` or `en`).
  final String localeCode;

  /// Optional style hint, for example `cinematic`, `fast`, `calm`.
  final String? style;

  /// Desired length of the result in milliseconds.
  final int? targetDurationMs;

  /// Extra constraints from the user.
  final String? notes;

  /// Whether the plan may add music from the project's audio sources.
  final bool allowMusic;
}

/// Kinds of steps a director plan can contain.
enum DirectorStepKind {
  cut,
  trim,
  reorder,
  addTransition,
  addEffect,
  addTitle,
  addSubtitle,
  addMusic,
  colorGrade,
  custom,
}

/// One proposed edit in a director plan.
class DirectorStep {
  const DirectorStep({
    required this.id,
    required this.kind,
    required this.description,
    this.trackId,
    this.clipId,
    this.startMs,
    this.endMs,
    this.parameters = const {},
  });

  final String id;
  final DirectorStepKind kind;

  /// Short explanation in the language of the brief, shown before applying.
  final String description;
  final String? trackId;
  final String? clipId;
  final int? startMs;
  final int? endMs;

  /// Machine-readable values for the step kind, applied through the timeline,
  /// effects, subtitle and audio engines.
  final Map<String, dynamic> parameters;
}

/// A reviewable, ordered set of edits proposed by the AI director.
///
/// A plan never changes the project by itself. The UI shows it, the owner
/// accepts all steps or a subset, and only then does the director build the
/// new project.
class DirectorPlan {
  const DirectorPlan({
    required this.id,
    required this.title,
    required this.summary,
    required this.steps,
    required this.createdAt,
    required this.localeCode,
    this.estimatedDurationMs,
    this.directorMode,
  });

  /// Which engine produced this plan (local model or rule-based fallback).
  /// Null for plans created before Phase 7 or by unknown providers.
  final DirectorMode? directorMode;

  final String id;
  final String title;
  final String summary;
  final List<DirectorStep> steps;
  final DateTime createdAt;

  /// Language of [title], [summary] and step descriptions.
  final String localeCode;
  final int? estimatedDurationMs;
}

/// The AI Director: proposes a complete edit plan from a brief and applies
/// the steps the owner accepts. Phase 1 defines the contract only.
abstract interface class AiDirector {
  /// Builds a plan for [brief] against the current [project]. Never modifies
  /// the project.
  Future<DirectorPlan> plan(Project project, DirectorBrief brief);

  /// Asks for a revised plan after [feedback] from the owner.
  Future<DirectorPlan> revise(Project project, DirectorPlan plan, String feedback);

  /// Applies the accepted steps of [plan] and returns the new project. Steps
  /// whose ids are not in [acceptedStepIds] are ignored. When
  /// [acceptedStepIds] is null, every step is applied.
  Future<Project> applyPlan(Project project, DirectorPlan plan, {Set<String>? acceptedStepIds});
}
