import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';

import 'package:zeron_ai_video_studio/app.dart';
import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/settings/domain/app_settings.dart';

import 'support/editor_fakes.dart';

Project _project(String id) {
  final base = Project.fromDraft(
    id: id,
    draft: const ProjectDraft(
      name: 'Scenes demo',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 30,
      resolutionPreset: ResolutionPreset.p1080,
    ),
    now: DateTime(2026, 1, 1),
  );
  return base.copyWith(mediaSources: const [], tracks: const []);
}

void main() {
  testWidgets('scenes screen renders run button', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.en))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await harness.repository.save(_project('p_scenes'));
    });
    await tester.pumpWidget(ZeronAppScope(dependencies: harness.dependencies, initialLocation: AppRoutes.scenesFor(project.id)));
    for (var i = 0; i < 20; i++) { await tester.pump(const Duration(milliseconds: 50)); }
    expect(find.byKey(const ValueKey('scenesRunButton')), findsOneWidget);
  });

  testWidgets('shorts screen renders export button and slider', (tester) async {
    final harness = (await tester.runAsync(() => buildEditorHarness(settings: const AppSettings(onboardingSeen: true, language: AppLanguage.en))))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await harness.repository.save(_project('p_shorts'));
    });
    await tester.pumpWidget(ZeronAppScope(dependencies: harness.dependencies, initialLocation: AppRoutes.shortsFor(project.id)));
    for (var i = 0; i < 20; i++) { await tester.pump(const Duration(milliseconds: 50)); }
    expect(find.byKey(const ValueKey('shortsExportButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('shortsCountSlider')), findsOneWidget);
  });
}
