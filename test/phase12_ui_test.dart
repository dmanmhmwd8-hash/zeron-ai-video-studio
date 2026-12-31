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
      name: 'Entries demo',
      aspectRatio: AspectRatioSpec.landscape16x9,
      fps: 30,
      resolutionPreset: ResolutionPreset.p1080,
    ),
    now: DateTime(2026, 1, 1),
  );
  return base.copyWith(mediaSources: const [], tracks: const []);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<EditorHarness> _openEditor(WidgetTester tester, String projectId) async {
  final harness = (await tester.runAsync(
    () => buildEditorHarness(
      settings: const AppSettings(onboardingSeen: true, language: AppLanguage.ar),
    ),
  ))!;
  addTearDown(harness.dispose);
  await tester.runAsync(() => harness.repository.save(_project(projectId)));
  await tester.pumpWidget(
    ZeronAppScope(
      dependencies: harness.dependencies,
      initialLocation: AppRoutes.editorWorkspaceFor(projectId),
    ),
  );
  await _settle(tester);
  return harness;
}

void main() {
  testWidgets('editor AppBar quality button opens the Arabic RTL quality screen', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _openEditor(tester, 'p_entry_quality');

    final button = find.byKey(const ValueKey('editorOpenQuality'));
    expect(button, findsOneWidget);
    expect(tester.widget<IconButton>(button).tooltip, 'اللون والجودة');
    await tester.tap(button);
    await _settle(tester);

    expect(find.byKey(const ValueKey('qualityToolDropdown')), findsOneWidget);
    expect(find.byKey(const ValueKey('qualityPreviewButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('qualityExportButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('qualityModelNote')), findsOneWidget);
    expect(find.text('تصحيح اللون وجودة الصورة والصوت'), findsOneWidget);
    expect(find.text('أضف فيديو واحدًا على الأقل إلى المشروع أولًا.'), findsOneWidget);
    expect(
      find.textContaining('لا يُنزَّل نموذج Real-ESRGAN تلقائيًا'),
      findsOneWidget,
    );
    // Colour grading controls are visible for the default tool.
    for (final k in ['qualityExposure', 'qualityTemperature', 'qualityTint', 'qualityHighlights', 'qualityShadows', 'qualityWbRed', 'qualityLutPath']) {
      expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
    }
    expect(
      Directionality.of(tester.element(find.byKey(const ValueKey('qualityToolDropdown')))),
      TextDirection.rtl,
    );

    // Switching to slow motion shows the interpolated/duplicate mode selector.
    await tester.tap(find.byKey(const ValueKey('qualityToolDropdown')));
    await _settle(tester);
    await tester.tap(find.text('الحركة البطيئة').last);
    await _settle(tester);
    expect(find.byKey(const ValueKey('qualitySlowMode')), findsOneWidget);
    expect(find.byKey(const ValueKey('qualitySlowFactor')), findsOneWidget);
  });
}
