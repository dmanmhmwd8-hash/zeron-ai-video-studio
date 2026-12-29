import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/engines/ai_command_interpreter.dart';
import 'package:zeron_ai_video_studio/engines/ai_director.dart';
import 'package:zeron_ai_video_studio/engines/ai_director_mode.dart';
import 'package:zeron_ai_video_studio/engines/arabic_command_interpreter.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/local_ai_director.dart';
import 'package:zeron_ai_video_studio/engines/local_model_provider.dart';
import 'package:zeron_ai_video_studio/engines/rule_based_director.dart';
import 'package:zeron_ai_video_studio/engines/timecode_validator.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';

import 'support/timeline_fixtures.dart';

Project _projectWithMedia() {
  return buildProject(
    media: [
      videoMedia('m1', durationMs: 10000),
      videoMedia('m2', durationMs: 5000),
    ],
    tracks: [buildTrack('v1', TrackType.video)],
  );
}

void main() {
  group('RuleBasedDirector', () {
    test('produces a plan with cuts for each video media', () async {
      final project = _projectWithMedia();
      final director = RuleBasedDirector();
      final plan = await director.plan(
        project,
        const DirectorBrief(goal: 'auto', localeCode: 'ar'),
      );
      expect(plan.steps, isNotEmpty);
      expect(plan.steps.length, 2);
      expect(plan.directorMode, DirectorMode.ruleBased);
      for (final s in plan.steps) {
        expect(s.kind, DirectorStepKind.cut);
        expect(s.startMs, isNotNull);
        expect(s.endMs, isNotNull);
      }
    });

    test('timecodes stay within media duration', () async {
      final project = _projectWithMedia();
      final director = RuleBasedDirector();
      final plan = await director.plan(
        project,
        const DirectorBrief(goal: 'auto', localeCode: 'ar'),
      );
      final validator = const TimecodeValidator();
      for (final s in plan.steps) {
        final mediaId = s.parameters['mediaId'] as String;
        expect(validator.isRangeValid(project, mediaId, s.startMs, s.endMs), isTrue);
      }
    });

    test('applyPlan adds clips to the timeline', () async {
      final project = _projectWithMedia();
      final director = RuleBasedDirector();
      final plan = await director.plan(
        project,
        const DirectorBrief(goal: 'auto', localeCode: 'ar'),
      );
      final after = await director.applyPlan(project, plan);
      final clips = after.tracks.expand((t) => t.clips).toList();
      expect(clips.length, plan.steps.length);
    });

    test('applyPlan with acceptedStepIds subset applies only accepted', () async {
      final project = _projectWithMedia();
      final director = RuleBasedDirector();
      final plan = await director.plan(
        project,
        const DirectorBrief(goal: 'auto', localeCode: 'ar'),
      );
      final after = await director.applyPlan(
        project,
        plan,
        acceptedStepIds: {plan.steps.first.id},
      );
      final clips = after.tracks.expand((t) => t.clips).toList();
      expect(clips.length, 1);
    });
  });

  group('TimecodeValidator', () {
    test('rejects out-of-range timecodes', () {
      final project = _projectWithMedia();
      final v = const TimecodeValidator();
      expect(v.isRangeValid(project, 'm1', 0, 20000), isFalse);
      expect(v.isRangeValid(project, 'm1', 0, 5000), isTrue);
      expect(v.isRangeValid(project, 'm1', -1, 100), isFalse);
      expect(v.isTimecodeValid(project, 'm1', 15000), isFalse);
      expect(v.isTimecodeValid(project, 'm1', 5000), isTrue);
    });

    test('filterSteps drops out-of-range steps', () {
      final project = _projectWithMedia();
      final v = const TimecodeValidator();
      final steps = [
        DirectorStep(
          id: 's1',
          kind: DirectorStepKind.cut,
          description: 'ok',
          startMs: 0,
          endMs: 5000,
          parameters: const {'mediaId': 'm1'},
        ),
        DirectorStep(
          id: 's2',
          kind: DirectorStepKind.cut,
          description: 'bad',
          startMs: 0,
          endMs: 99999,
          parameters: const {'mediaId': 'm1'},
        ),
      ];
      final result = v.filterSteps(project, steps);
      expect(result.valid.length, 1);
      expect(result.dropped, 1);
      expect(result.valid.first.id, 's1');
    });

    test('isClipValid checks source range', () {
      final project = _projectWithMedia();
      final v = const TimecodeValidator();
      final ok = buildClip('c_ok', sourceRef: 'm1', startInSourceMs: 0, durationMs: 5000);
      final bad = buildClip('c_bad', sourceRef: 'm1', startInSourceMs: 9000, durationMs: 5000);
      expect(v.isClipValid(project, ok), isTrue);
      expect(v.isClipValid(project, bad), isFalse);
    });
  });

  group('LocalAiDirector fallback', () {
    test('falls back to rule-based when model unavailable', () async {
      final project = _projectWithMedia();
      const provider = UnavailableModelProvider();
      final director = LocalAiDirector(provider: provider);
      final plan = await director.plan(
        project,
        const DirectorBrief(goal: 'auto', localeCode: 'ar'),
      );
      expect(director.lastMode, DirectorMode.ruleBased);
      expect(plan.directorMode, DirectorMode.ruleBased);
      expect(plan.steps, isNotEmpty);
    });
  });

  group('ArabicCommandInterpreter', () {
    test('maps delete silence command', () async {
      final interp = ArabicCommandInterpreter();
      final cmd = await interp.parse('احذف كل السكتات', localeCode: 'ar');
      expect(cmd.intent, 'delete_silence');
    });

    test('maps trim command with seconds', () async {
      final interp = ArabicCommandInterpreter();
      final cmd = await interp.parse('قص أول 10 ثواني', localeCode: 'ar');
      expect(cmd.intent, 'trim_head');
      expect(cmd.parameters['seconds'], 10);
    });

    test('maps speed command', () async {
      final interp = ArabicCommandInterpreter();
      final cmd = await interp.parse('خلي اللقطات أسرع', localeCode: 'ar');
      expect(cmd.intent, 'set_speed');
      expect((cmd.parameters['factor'] as double), greaterThan(1));
    });

    test('ambiguous command returns question', () async {
      final project = _projectWithMedia();
      final withClips = addClip(project, 'v1', buildClip('c1', sourceRef: 'm1', durationMs: 1000));
      final p2 = addClip(withClips, 'v1', buildClip('c2', sourceRef: 'm2', timelineStartMs: 2000, durationMs: 1000));
      final interp = ArabicCommandInterpreter();
      final cmd = await interp.parse('احذف', localeCode: 'ar', project: p2);
      expect(cmd.intent, 'ambiguous');
      expect(cmd.parameters['question'], isNotNull);
      final outcome = await interp.execute(cmd, p2);
      expect(outcome.applied, isFalse);
      expect(outcome.message, isNotEmpty);
    });

    test('unknown command throws not_understood', () async {
      final interp = ArabicCommandInterpreter();
      expect(
        () => interp.parse('xyzzy frobnicate', localeCode: 'ar'),
        throwsA(isA<EngineException>().having((e) => e.code, 'code', 'not_understood')),
      );
    });

    test('execute trim_head applies to project', () async {
      final project = _projectWithMedia();
      final withClip = addClip(project, 'v1', buildClip('c1', sourceRef: 'm1', durationMs: 5000));
      final interp = ArabicCommandInterpreter();
      final cmd = await interp.parse('قص أول 2 ثواني', localeCode: 'ar');
      final outcome = await interp.execute(cmd, withClip);
      expect(outcome.applied, isTrue);
    });
  });

  group('Undo after apply', () {
    test('original project unchanged after applyPlan', () async {
      final project = _projectWithMedia();
      final director = RuleBasedDirector();
      final plan = await director.plan(
        project,
        const DirectorBrief(goal: 'auto', localeCode: 'ar'),
      );
      final after = await director.applyPlan(project, plan);
      expect(project.tracks.first.clips, isEmpty);
      expect(after.tracks.expand((t) => t.clips).length, plan.steps.length);
    });
  });
}
