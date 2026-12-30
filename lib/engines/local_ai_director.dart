import 'dart:convert';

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
    lastMode = DirectorMode.ruleBased;
    return fallback.plan(project, brief);
  }

  @override
  Future<DirectorPlan> revise(
      Project project, DirectorPlan plan, String feedback) async {
    return fallback.revise(project, plan, feedback);
  }

  @override
  Future<Project> applyPlan(
    Project project,
    DirectorPlan plan, {
    Set<String>? acceptedStepIds,
  }) async {
    return fallback.applyPlan(project, plan, acceptedStepIds: acceptedStepIds);
  }

  String _buildPrompt(Project project, DirectorBrief brief) {
    final buf = StringBuffer();
    buf.writeln('You are a video director. Propose an edit decision list as JSON.');
    buf.writeln('Goal: ${brief.goal}');
    buf.writeln('Locale: ${brief.localeCode}');
    buf.writeln('Media (id: name, type, durationMs):');
    for (final m in project.mediaSources) {
      buf.writeln('- ${m.id}: ${m.name} (${m.type.name}, ${m.durationMs ?? 0} ms)');
    }
    buf.writeln('Return a JSON object: {"title":..., "summary":..., "steps":[{');
    buf.writeln('  "id":..., "kind": "cut|trim|reorder|addTransition|addEffect|addTitle|addSubtitle|addMusic|colorGrade|custom",');
    buf.writeln('  "description":..., "startMs":..., "endMs":..., "parameters": {"mediaId":...}');
    buf.writeln('}]}. Only use timecodes within each media duration. Never invent media.');
    return buf.toString();
  }

  DirectorPlan? _parsePlan(String raw, Project project, DirectorBrief brief) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    // Strip markdown fences if present.
    var body = text;
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false).firstMatch(body);
    if (fence != null) body = fence.group(1)!.trim();
    // Try to find a JSON object/array.
    final firstBrace = body.indexOf('{');
    final firstBracket = body.indexOf('[');
    int start = -1;
    if (firstBrace >= 0 && (firstBracket < 0 || firstBrace < firstBracket)) {
      start = firstBrace;
    } else if (firstBracket >= 0) {
      start = firstBracket;
    }
    if (start < 0) return null;
    // Find matching end.
    final lastBrace = body.lastIndexOf('}');
    final lastBracket = body.lastIndexOf(']');
    int end = -1;
    if (lastBrace >= 0 && (lastBracket < 0 || lastBrace > lastBracket)) {
      end = lastBrace;
    } else if (lastBracket >= 0) {
      end = lastBracket;
    }
    if (end < start) return null;
    final slice = body.substring(start, end + 1);

    dynamic decoded;
    try {
      decoded = jsonDecode(slice);
    } catch (_) {
      return null;
    }

    List<dynamic> rawSteps = const [];
    String title = brief.goal.isEmpty ? 'AI plan' : brief.goal;
    String summary = '';
    String locale = brief.localeCode;
    int? estimated;

    if (decoded is List) {
      rawSteps = decoded;
    } else if (decoded is Map) {
      final m = decoded as Map<String, dynamic>;
      if (m['steps'] is List) {
        rawSteps = m['steps'] as List;
      } else if (m['edits'] is List) {
        rawSteps = m['edits'] as List;
      } else if (m['plan'] is List) {
        rawSteps = m['plan'] as List;
      } else if (m['cuts'] is List) {
        rawSteps = m['cuts'] as List;
      }
      if (m['title'] is String) title = m['title'] as String;
      if (m['summary'] is String) summary = m['summary'] as String;
      if (m['localeCode'] is String) locale = m['localeCode'] as String;
      if (m['locale'] is String) locale = m['locale'] as String;
      if (m['estimatedDurationMs'] is num) {
        estimated = (m['estimatedDurationMs'] as num).toInt();
      }
    } else {
      return null;
    }

    final steps = <DirectorStep>[];
    for (var i = 0; i < rawSteps.length; i++) {
      final item = rawSteps[i];
      if (item is! Map) continue;
      final j = item.map((k, v) => MapEntry(k.toString(), v));
      final id = (j['id'] is String && (j['id'] as String).trim().isNotEmpty)
          ? j['id'] as String
          : 'model_step_$i';
      final kind = _parseKind(j['kind'] ?? j['type']);
      final description = (j['description'] is String)
          ? j['description'] as String
          : (j['reason'] is String ? j['reason'] as String : '');
      final startMs = _toInt(j['startMs'] ?? j['start_ms'] ?? j['start'] ?? j['inMs'] ?? j['in_ms']);
      final endMs = _toInt(j['endMs'] ?? j['end_ms'] ?? j['end'] ?? j['outMs'] ?? j['out_ms']);
      final trackId = j['trackId'] is String ? j['trackId'] as String : (j['track_id'] is String ? j['track_id'] as String : null);
      final clipId = j['clipId'] is String ? j['clipId'] as String : (j['clip_id'] is String ? j['clip_id'] as String : null);

      final params = <String, dynamic>{};
      if (j['parameters'] is Map) {
        params.addAll((j['parameters'] as Map).map((k, v) => MapEntry(k.toString(), v)));
      }
      if (j['params'] is Map) {
        params.addAll((j['params'] as Map).map((k, v) => MapEntry(k.toString(), v)));
      }
      if (j['mediaId'] is String) params.putIfAbsent('mediaId', () => j['mediaId']);
      if (j['media_id'] is String) params.putIfAbsent('mediaId', () => j['media_id']);
      if (j['media'] is String) params.putIfAbsent('mediaId', () => j['media']);
      if (j['inMs'] is num) params.putIfAbsent('inMs', () => (j['inMs'] as num).toInt());
      if (j['in_ms'] is num) params.putIfAbsent('inMs', () => (j['in_ms'] as num).toInt());
      if (j['outMs'] is num) params.putIfAbsent('outMs', () => (j['outMs'] as num).toInt());
      if (j['out_ms'] is num) params.putIfAbsent('outMs', () => (j['out_ms'] as num).toInt());
      if (j['durationMs'] is num) params.putIfAbsent('durationMs', () => (j['durationMs'] as num).toInt());
      if (params['inMs'] == null && startMs != null) params['inMs'] = startMs;
      if (params['outMs'] == null && endMs != null) params['outMs'] = endMs;

      steps.add(DirectorStep(
        id: id,
        kind: kind,
        description: description,
        trackId: trackId,
        clipId: clipId,
        startMs: startMs,
        endMs: endMs,
        parameters: params,
      ));
    }

    if (steps.isEmpty && rawSteps.isNotEmpty) {
      // Parsed but produced no usable steps: treat as unparseable → fallback.
      return null;
    }

    return DirectorPlan(
      id: 'model_plan_${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      summary: summary.isEmpty ? 'AI director plan' : summary,
      steps: steps,
      createdAt: DateTime.now(),
      localeCode: locale,
      estimatedDurationMs: estimated,
      directorMode: DirectorMode.localModel,
    );
  }

  DirectorStepKind _parseKind(dynamic raw) {
    final s = (raw is String ? raw : '').trim().toLowerCase();
    switch (s) {
      case 'cut':
      case 'cut_clip':
        return DirectorStepKind.cut;
      case 'trim':
      case 'trim_clip':
        return DirectorStepKind.trim;
      case 'reorder':
      case 'reorder_clips':
        return DirectorStepKind.reorder;
      case 'addtransition':
      case 'add_transition':
      case 'transition':
        return DirectorStepKind.addTransition;
      case 'addeffect':
      case 'add_effect':
      case 'effect':
        return DirectorStepKind.addEffect;
      case 'addtitle':
      case 'add_title':
      case 'title':
        return DirectorStepKind.addTitle;
      case 'addsubtitle':
      case 'add_subtitle':
      case 'subtitle':
        return DirectorStepKind.addSubtitle;
      case 'addmusic':
      case 'add_music':
      case 'music':
        return DirectorStepKind.addMusic;
      case 'colorgrade':
      case 'color_grade':
      case 'color':
        return DirectorStepKind.colorGrade;
      default:
        return DirectorStepKind.custom;
    }
  }

  int? _toInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim());
    return null;
  }
}
