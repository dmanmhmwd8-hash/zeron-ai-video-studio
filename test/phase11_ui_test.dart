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
  testWidgets('editor AppBar masks button opens the Arabic RTL masks screen', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _openEditor(tester, 'p_entry_masks');

    final button = find.byKey(const ValueKey('editorOpenMasks'));
    expect(button, findsOneWidget);
    expect(tester.widget<IconButton>(button).tooltip, 'الأقنعة');
    await tester.tap(button);
    await _settle(tester);

    expect(find.byKey(const ValueKey('masksModeDropdown')), findsOneWidget);
    expect(find.byKey(const ValueKey('masksTrackButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('masksDetectFacesButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('masksApplyButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('masksExportButton')), findsOneWidget);
    expect(find.text('الأقنعة والخصوصية'), findsOneWidget);
    expect(find.text('أضف فيديو واحدًا على الأقل إلى المشروع أولًا.'), findsOneWidget);
    expect(
      find.text('لا يوجد نموذج تعلّم آلي مثبت لهذه العملية؛ يُستخدم المسار الكلاسيكي المحلي.'),
      findsOneWidget,
    );
    expect(
      Directionality.of(tester.element(find.byKey(const ValueKey('masksTrackButton')))),
      TextDirection.rtl,
    );
  });
}
