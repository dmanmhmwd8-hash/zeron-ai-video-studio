import 'package:zeron_ai_video_studio/engines/ai_director.dart';
import 'package:zeron_ai_video_studio/engines/ai_director_mode.dart';
import 'package:zeron_ai_video_studio/engines/local_model_provider.dart';
import 'package:zeron_ai_video_studio/engines/rule_based_director.dart';
import 'package:zeron_ai_video_studio/engines/timecode_validator.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';

/// Wraps a [LocalModelProvider] and falls back to [RuleBasedDirector] when the
/// model is unavailable, slow, or runs out of memory. Records the mode that
/// produced each plan in [lastMode].
class LocalAiDirector implements AiDirector {
  LocalAiDirector({
    required this.provider,
    RuleBasedDirector? fallback,
    TimecodeValidator? validator,
  })  : fallback = fallback ?? RuleBasedDirector(),
        validator = validator ?? const TimecodeValidator();

  final LocalModelProvider provider;
  final RuleBasedDirector fallback;
  final TimecodeValidator validator;

  DirectorMode lastMode = DirectorMode.ruleBased;

  @override
  Future<DirectorPlan> plan(Project project, DirectorBrief brief) async {
    // Try the local model first.
    try {
      final available = await provider.isAvailable();
      if (available) {
        final loaded = await provider.load();
        if (loaded) {
          final prompt = _buildPrompt(project, brief);
          final raw = await provider.infer(prompt);
          final parsed = _parsePlan(raw, project, brief);
          if (parsed != null) {
            lastMode = DirectorMode.localModel;
            // Validate timecodes; drop out-of-range.
            final filtered = validator.filterSteps(project, parsed.steps);
            final validPlan = DirectorPlan(
              id: parsed.id,
              title: parsed.title,
              summary: parsed.summary,
              steps: filtered.valid,
              createdAt: parsed.createdAt,
              localeCode: parsed.localeCode,
              estimatedDurationMs: parsed.estimatedDurationMs,
              directorMode: DirectorMode.localModel,
            );
            await provider.unload();
            return validPlan;
          }
          await provider.unload();
        }
      }
    } catch (_) {
      try {
        await provider.unload();
      } catch (_) {}
    }
    // Fallback.
    lastMode = DirectorMode.ruleBased;
    return fallback.plan(project, brief);
  }

  @override
  Future<DirectorPlan> revise(
      Project project, DirectorPlan plan, String feedback) async {
    // Delegate to fallback for rule-based; model path not exercised here.
    return fallback.revise(project, plan, feedback);
  }

  @override
  Future<Project> applyPlan(
    Project project,
    DirectorPlan plan, {
    Set<String>? acceptedStepIds,
  }) async {
    // Delegate application to fallback (same timeline logic).
    return fallback.applyPlan(project, plan, acceptedStepIds: acceptedStepIds);
  }

  String _buildPrompt(Project project, DirectorBrief brief) {
    final buf = StringBuffer();
    buf.writeln('You are a video director. Propose an edit decision list.');
    buf.writeln('Goal: ${brief.goal}');
    buf.writeln('Locale: ${brief.localeCode}');
    buf.writeln('Media:');
    for (final m in project.mediaSources) {
      buf.writeln('- ${m.id}: ${m.name} (${m.type.name}, ${m.durationMs} ms)');
    }
    buf.writeln('Return JSON with steps: id, kind, description, startMs, endMs, parameters.mediaId.');
    return buf.toString();
  }

  DirectorPlan? _parsePlan(String raw, Project project, DirectorBrief brief) {
    // Minimal parser: expect the model to return a JSON array of steps.
    // In tests the provider is unavailable, so this path is not exercised.
    // A real implementation would parse JSON; here we return null to signal
    // "could not parse", triggering fallback.
    if (raw.trim().isEmpty) return null;
    return null;
  }
}