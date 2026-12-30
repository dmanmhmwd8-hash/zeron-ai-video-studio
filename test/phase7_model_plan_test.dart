import 'package:flutter_test/flutter_test.dart';

import 'package:zeron_ai_video_studio/engines/ai_director.dart';
import 'package:zeron_ai_video_studio/engines/ai_director_mode.dart';
import 'package:zeron_ai_video_studio/engines/local_ai_director.dart';
import 'package:zeron_ai_video_studio/engines/local_model_provider.dart';
import 'package:zeron_ai_video_studio/engines/rule_based_director.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';

import 'support/timeline_fixtures.dart';

class _FakeModelProvider implements LocalModelProvider {
  _FakeModelProvider(this.response);
  final String response;
  @override
  String get modelName => 'Fake Qwen';
  @override
  int get modelSizeBytes => 1024;
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<bool> load() async => true;
  @override
  Future<void> unload() async {}
  @override
  Future<String> infer(String prompt, {int maxTokens = 1024}) async => response;
  @override
  Stream<ModelDownloadProgress> downloadModel() async* {}
  @override
  Future<void> cancelDownload() async {}
}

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
  group('LocalAiDirector with fake model', () {
    test('fake model plan flows to applied timeline with undo', () async {
      final project = _projectWithMedia();
      const json = '{"title":"AI plan","summary":"two cuts","steps":['
          '{"id":"a","kind":"cut","description":"cut m1","startMs":0,"endMs":4000,"parameters":{"mediaId":"m1","inMs":0,"outMs":4000,"durationMs":4000}},'
          '{"id":"b","kind":"cut","description":"cut m2","startMs":0,"endMs":2000,"parameters":{"mediaId":"m2","inMs":0,"outMs":2000,"durationMs":2000}}'
          ']}';
      final provider = _FakeModelProvider(json);
      final director = LocalAiDirector(provider: provider);
      final plan = await director.plan(
        project,
        const DirectorBrief(goal: 'auto', localeCode: 'ar'),
      );
      expect(director.lastMode, DirectorMode.localModel);
      expect(plan.steps.length, 2);
      final after = await director.applyPlan(project, plan);
      final clips = after.tracks.expand((t) => t.clips).toList();
      expect(clips.length, 2);
      expect(project.tracks.first.clips, isEmpty);
    });

    test('bad model timecodes are rejected', () async {
      final project = _projectWithMedia();
      const json = '{"title":"bad","summary":"bad","steps":['
          '{"id":"a","kind":"cut","description":"bad","startMs":0,"endMs":99999,"parameters":{"mediaId":"m1","inMs":0,"outMs":99999,"durationMs":99999}}'
          ']}';
      final provider = _FakeModelProvider(json);
      final director = LocalAiDirector(provider: provider);
      final plan = await director.plan(
        project,
        const DirectorBrief(goal: 'auto', localeCode: 'ar'),
      );
      expect(plan.steps, isEmpty);
    });

    test('unparseable model response falls back to rule-based', () async {
      final project = _projectWithMedia();
      final provider = _FakeModelProvider('not json at all');
      final director = LocalAiDirector(provider: provider);
      final plan = await director.plan(
        project,
        const DirectorBrief(goal: 'auto', localeCode: 'ar'),
      );
      expect(director.lastMode, DirectorMode.ruleBased);
      expect(plan.steps, isNotEmpty);
    });
  });
}
