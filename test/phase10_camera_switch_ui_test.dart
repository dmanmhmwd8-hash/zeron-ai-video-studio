import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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
      name: 'Camera demo',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 30,
      resolutionPreset: ResolutionPreset.p1080,
    ),
    now: DateTime(2026, 1, 1),
  );
  return base.copyWith(mediaSources: const [], tracks: const []);
}

void main() {
  testWidgets('camera switch screen is Arabic RTL with ARB labels', (tester) async {
    final harness = (await tester.runAsync(
      () => buildEditorHarness(
        settings: const AppSettings(onboardingSeen: true, language: AppLanguage.ar),
      ),
    ))!;
    addTearDown(harness.dispose);
    late Project project;
    await tester.runAsync(() async {
      project = await harness.repository.save(_project('p_camera_ui'));
    });
    await tester.pumpWidget(
      ZeronAppScope(
        dependencies: harness.dependencies,
        initialLocation: AppRoutes.cameraSwitchFor(project.id),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const ValueKey('cameraSwitchDetectButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('cameraSwitchExportButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('cameraSwitchApplyButton')), findsOneWidget);
    expect(find.text('تبديل الكاميرا حسب المتحدث'), findsOneWidget);
    expect(find.text('كشف المتحدثين'), findsOneWidget);
    expect(find.text('أضف فيديو واحدًا على الأقل إلى المشروع أولًا.'), findsOneWidget);
    final direction = Directionality.of(
      tester.element(find.byKey(const ValueKey('cameraSwitchDetectButton'))),
    );
    expect(direction, TextDirection.rtl);
  });
}
