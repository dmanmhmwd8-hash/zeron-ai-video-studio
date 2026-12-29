import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:zeron_ai_video_studio/app.dart';
import 'package:zeron_ai_video_studio/bootstrap.dart';
import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/features/media/application/media_import_engine.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_permission_gate.dart';
import 'package:zeron_ai_video_studio/features/media/probe/media_prober.dart';
import 'package:zeron_ai_video_studio/features/projects/application/project_list_controller.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/settings/application/settings_controller.dart';
import 'package:zeron_ai_video_studio/features/settings/data/settings_store.dart';
import 'package:zeron_ai_video_studio/features/settings/domain/app_settings.dart';

import 'support/fakes.dart';

/// Real storage, repository and controllers on a temporary folder, with fakes
/// only for platform plugins (picker, permissions, prober, thumbnails).
class _Harness {
  _Harness({
    required this.tempDir,
    required this.storage,
    required this.repository,
    required this.dependencies,
    required this.picker,
    required this.permissionGate,
    required this.thumbnails,
    required this.prober,
    required this.settingsStore,
    required this.listController,
  });

  final Directory tempDir;
  final StorageManager storage;
  final JsonProjectRepository repository;
  final AppDependencies dependencies;
  final FakeMediaPicker picker;
  final FakePermissionGate permissionGate;
  final FakeThumbnailGenerator thumbnails;
  final FakeMediaProber prober;
  final InMemorySettingsStore settingsStore;
  final ProjectListController listController;

  Future<void> dispose() async {
    dependencies.settingsController.dispose();
    dependencies.projectListController.dispose();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  }
}

Future<_Harness> _buildHarness({
  AppSettings settings = const AppSettings(onboardingSeen: true),
}) async {
  final tempDir = await Directory.systemTemp.createTemp('zeron_app_test_');
  final storage = StorageManager.inAppDocuments(Directory('${tempDir.path}/documents'));
  await storage.ensureRoot();
  final repository = JsonProjectRepository(storage: storage);

  final prober = FakeMediaProber(
    results: {
      'mp4': const MediaProbeResult(
        durationMs: 1200,
        width: 160,
        height: 120,
        fps: 25,
        hasAudio: true,
        codec: 'avc1',
      ),
      'jpg': const MediaProbeResult(width: 320, height: 200, hasAudio: false, codec: 'jpeg'),
    },
  );
  final thumbnails = FakeThumbnailGenerator();
  // maxChecksumBytes: 0 keeps the widget test free of background isolates.
  final importEngine = MediaImportEngine(
    storage: storage,
    prober: prober,
    thumbnailGenerator: thumbnails,
    maxChecksumBytes: 0,
  );
  final picker = FakeMediaPicker();
  final permissionGate = FakePermissionGate();
  final settingsStore = InMemorySettingsStore(settings);
  final settingsController = SettingsController(store: settingsStore, initial: settings);
  final listController = ProjectListController(repository: repository);

  final dependencies = AppDependencies(
    storage: storage,
    repository: repository,
    importEngine: importEngine,
    mediaPicker: picker,
    permissionGate: permissionGate,
    settingsController: settingsController,
    projectListController: listController,
  );

  return _Harness(
    tempDir: tempDir,
    storage: storage,
    repository: repository,
    dependencies: dependencies,
    picker: picker,
    permissionGate: permissionGate,
    thumbnails: thumbnails,
    prober: prober,
    settingsStore: settingsStore,
    listController: listController,
  );
}

Future<void> _pumpApp(WidgetTester tester, _Harness harness, String location) async {
  await tester.pumpWidget(
    ZeronAppScope(dependencies: harness.dependencies, initialLocation: location),
  );
  await _settle(tester);
}

/// Real file IO only advances while the test yields to the real event loop
/// (`runAsync`). Pump between short real waits. `pumpAndSettle` is only safe
/// after several clean rounds: a route change can start a load that shows a
/// spinner one frame later, and a spinner never settles in fake time.
Future<void> _settle(WidgetTester tester) async {
  var cleanRounds = 0;
  for (var i = 0; i < 400; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      cleanRounds++;
      if (cleanRounds >= 10) {
        // A few more frames let short animations (route transitions, chips)
        // finish. `pumpAndSettle` is not used here: a frame pumped later can
        // start new work whose spinner would never settle in fake time.
        for (var extra = 0; extra < 15; extra++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
          await tester.pump(const Duration(milliseconds: 40));
        }
        return;
      }
    } else {
      cleanRounds = 0;
    }
  }
  fail('The screen did not become idle: a loading spinner is still visible.');
}

TextDirection _directionOf(WidgetTester tester, Finder finder) {
  return Directionality.of(tester.element(finder));
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting();
  });

  testWidgets('first launch shows Arabic onboarding in RTL and ends on the home screen', (tester) async {
    final harness = (await tester.runAsync(() => _buildHarness(settings: const AppSettings())))!;
    addTearDown(harness.dispose);

    await _pumpApp(tester, harness, AppRoutes.onboarding);

    // Page 1 in Arabic, right-to-left.
    final page1Title = find.text('رؤيتك. إنتاج بالذكاء الاصطناعي.');
    expect(page1Title, findsOneWidget);
    expect(_directionOf(tester, page1Title), TextDirection.rtl);
    expect(find.text('التالي'), findsOneWidget);

    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();
    expect(find.text('كل وسائطك في مكان واحد'), findsOneWidget);

    await tester.tap(find.text('التالي'));
    await tester.pumpAndSettle();
    expect(find.text('الخصوصية أولًا'), findsOneWidget);

    await tester.tap(find.text('لنبدأ'));
    await _settle(tester);

    // Home dashboard with an empty recent list.
    expect(find.text('المشاريع الأخيرة'), findsOneWidget);
    expect(find.text('لا توجد مشاريع بعد'), findsOneWidget);
    expect(harness.dependencies.settingsController.onboardingSeen, isTrue);
    expect((await harness.settingsStore.load()).onboardingSeen, isTrue);
  });

  testWidgets('English locale renders left-to-right', (tester) async {
    final harness = (await tester.runAsync(() => _buildHarness( settings: const AppSettings(language: AppLanguage.en, onboardingSeen: true), )))!;
    addTearDown(harness.dispose);

    await _pumpApp(tester, harness, AppRoutes.home);

    final recent = find.text('Recent projects');
    expect(recent, findsOneWidget);
    expect(_directionOf(tester, recent), TextDirection.ltr);
    expect(find.text('No projects yet'), findsOneWidget);
    expect(find.text('New project'), findsOneWidget);
    expect(find.text('Your Vision. AI Production.'), findsOneWidget);
  });

  testWidgets('creating a project writes project.json and opens the project screen', (tester) async {
    final harness = (await tester.runAsync(() => _buildHarness()))!;
    addTearDown(harness.dispose);

    await _pumpApp(tester, harness, AppRoutes.home);

    await tester.tap(find.text('مشروع جديد'));
    await tester.pumpAndSettle();
    expect(find.text('إنشاء المشروع'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).first, 'حملة الصيف');
    await tester.tap(find.text('16:9'));
    await tester.pump();
    // The output preview follows the selected ratio and resolution.
    expect(find.text('1920 × 1080'), findsOneWidget);

    await tester.tap(find.text('إنشاء المشروع'));
    await _settle(tester);

    // Project overview screen for the new project.
    expect(find.text('حملة الصيف'), findsWidgets);
    expect(find.text('1920 × 1080'), findsOneWidget);
    expect(find.text('لا توجد وسائط بعد'), findsOneWidget);
    // Later phases are only mentioned as information, never as buttons.
    expect(find.text('ما القادم؟'), findsOneWidget);

    final loaded = await tester.runAsync(() async {
      final projects = await harness.repository.list();
      expect(projects, hasLength(1));
      final project = await harness.repository.load(projects.single.id);
      final exists = await harness.storage.projectFile(project.id).exists();
      return (project: project, exists: exists);
    });
    final project = loaded!.project;
    expect(project.name, 'حملة الصيف');
    expect(project.settings.aspectRatio.label, '16:9');
    expect(project.settings.resolution.width, 1920);
    expect(project.settings.resolution.height, 1080);
    expect(project.settings.fps, 30);
    expect(project.exportSettings.width, 1920);
    expect(loaded.exists, isTrue);
  });

  testWidgets('new project form rejects an empty name and accepts a custom ratio', (tester) async {
    final harness = (await tester.runAsync(() => _buildHarness()))!;
    addTearDown(harness.dispose);

    await _pumpApp(tester, harness, AppRoutes.newProject);

    // Empty name: nothing is created and the error is visible.
    await tester.tap(find.text('إنشاء المشروع'));
    await tester.pumpAndSettle();
    expect(find.text('أدخل اسمًا للمشروع.'), findsOneWidget);
    await tester.runAsync(() async {
      expect(await harness.repository.list(), isEmpty);
    });

    // Custom 7:5 ratio at 720p -> 1008 x 720.
    await tester.enterText(find.byType(TextFormField).first, 'Custom ratio test');
    await tester.tap(find.text('مخصص'));
    await tester.pumpAndSettle();

    final customFields = find.byType(TextFormField);
    expect(customFields, findsNWidgets(3));
    await tester.enterText(customFields.at(1), '7');
    await tester.enterText(customFields.at(2), '5');
    await tester.ensureVisible(find.text('720p'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('720p'));
    await tester.pump();

    expect(find.text('1008 × 720'), findsOneWidget);

    await tester.tap(find.text('إنشاء المشروع'));
    await _settle(tester);

    final projects = await tester.runAsync(harness.repository.list);
    expect(projects, hasLength(1));
    final project = await tester.runAsync(() => harness.repository.load(projects!.single.id));
    expect(project!.settings.aspectRatio, const AspectRatioSpec(width: 7, height: 5));
    expect(project.settings.resolution.preset, ResolutionPreset.p720);
    expect(project.settings.resolution.width, 1008);
    expect(project.settings.resolution.height, 720);
  });

  testWidgets('media import copies the file, reads metadata and shows it in the list', (tester) async {
    final harness = (await tester.runAsync(() => _buildHarness()))!;
    addTearDown(harness.dispose);

    final project = await tester.runAsync(() async {
      return harness.repository.create(
        const ProjectDraft(
          name: 'مشروع الاستيراد',
          aspectRatio: AspectRatioSpec.portrait9x16,
          fps: 30,
          resolutionPreset: ResolutionPreset.p1080,
        ),
      );
    });
    final sourceDir = await tester.runAsync(() async => Directory('${harness.tempDir.path}/inbox').create());
    final sourceFile = File('${sourceDir!.path}/clip.mp4');
    await tester.runAsync(() async => sourceFile.writeAsBytes(List<int>.filled(2048, 7), flush: true));
    harness.picker.results[MediaType.video] = [pickedFromFile(sourceFile)];

    await _pumpApp(tester, harness, AppRoutes.projectMediaImport(project!.id));

    expect(find.text('استيراد الوسائط'), findsOneWidget);
    expect(find.text('إضافة مقاطع فيديو'), findsOneWidget);
    expect(find.text('إضافة صور'), findsOneWidget);
    expect(find.text('إضافة صوت'), findsOneWidget);

    await tester.tap(find.text('إضافة مقاطع فيديو'));
    await _settle(tester);

    // Permission was requested before the picker opened.
    expect(harness.permissionGate.requestedTypes, [MediaType.video]);
    expect(harness.picker.calls, [MediaType.video]);

    // The imported file is listed with its real metadata.
    expect(find.text('clip.mp4'), findsOneWidget);
    expect(find.textContaining('فيديو'), findsWidgets);
    expect(find.textContaining('160 × 120'), findsOneWidget);
    expect(find.textContaining('0:01'), findsWidgets);
    expect(find.text('اكتمل الاستيراد'), findsOneWidget);
    expect(find.text('تم استيراد 1 وفشل 0.'), findsOneWidget);

    // The project JSON now references a copied file and a thumbnail.
    final loaded = await tester.runAsync(() => harness.repository.load(project.id));
    final media = loaded!.mediaSources.single;
    expect(media.name, 'clip.mp4');
    expect(media.type, MediaType.video);
    expect(media.storageMode, MediaStorageMode.copy);
    expect(media.relativePath, 'media/${media.id}.mp4');
    expect(media.thumbnailPath, 'thumbnails/${media.id}.jpg');
    expect(media.sizeBytes, 2048);
    expect(media.durationMs, 1200);
    expect(media.width, 160);
    expect(media.height, 120);
    expect(media.fps, 25);
    expect(media.hasAudio, isTrue);
    expect(media.codec, 'avc1');

    final copiedPath = harness.storage.resolveProjectPath(project.id, media.relativePath)!;
    final copiedFile = File(copiedPath);
    expect(await tester.runAsync(() => copiedFile.exists()), isTrue);
    expect(await tester.runAsync(() => copiedFile.length()), 2048);
    expect(
      await tester.runAsync(() => File(harness.storage.resolveProjectPath(project.id, media.thumbnailPath!)!).exists()),
      isTrue,
    );
    // The source file was not modified.
    expect(await tester.runAsync(() => sourceFile.length()), 2048);
  });

  testWidgets('a denied permission shows a visible error and never opens the picker', (tester) async {
    final harness = (await tester.runAsync(() => _buildHarness()))!;
    addTearDown(harness.dispose);
    final project = await tester.runAsync(() async {
      return harness.repository.create(
        const ProjectDraft(
          name: 'Permissions',
          aspectRatio: AspectRatioSpec.square1x1,
          fps: 24,
          resolutionPreset: ResolutionPreset.p480,
        ),
      );
    });
    harness.permissionGate.requestResult = MediaAccessStatus.denied;

    await _pumpApp(tester, harness, AppRoutes.projectMediaImport(project!.id));

    await tester.tap(find.text('إضافة صور'));
    await _settle(tester);

    expect(harness.picker.calls, isEmpty);
    expect(find.text('الإذن مطلوب'), findsOneWidget);
    expect(find.textContaining('يحتاج ZERON إلى الوصول إلى الصور'), findsOneWidget);

    await tester.ensureVisible(find.text('فتح الإعدادات'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('فتح الإعدادات'));
    await _settle(tester);
    expect(harness.permissionGate.openSettingsCalls, 1);

    // Dismiss hides the message.
    await tester.ensureVisible(find.text('إخفاء'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إخفاء'));
    await tester.pumpAndSettle();
    expect(find.text('الإذن مطلوب'), findsNothing);
  });

  testWidgets('settings switches the language to English and persists it', (tester) async {
    final harness = (await tester.runAsync(() => _buildHarness(settings: const AppSettings(onboardingSeen: true))))!;
    addTearDown(harness.dispose);

    await _pumpApp(tester, harness, AppRoutes.settings);
    expect(find.text('الإعدادات'), findsOneWidget);
    expect(_directionOf(tester, find.text('الإعدادات')), TextDirection.rtl);

    await tester.tap(find.text('English'));
    await _settle(tester);

    final settingsTitle = find.text('Settings');
    expect(settingsTitle, findsOneWidget);
    expect(_directionOf(tester, settingsTitle), TextDirection.ltr);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Privacy'), findsOneWidget);
    // The ARB privacy text is shown in English.
    expect(find.textContaining('Your files stay on this device by default.'), findsOneWidget);

    final stored = await tester.runAsync(harness.settingsStore.load);
    expect(stored!.language, AppLanguage.en);
  });

  testWidgets('settings shows storage usage and delete-all removes every project', (tester) async {
    final harness = (await tester.runAsync(() => _buildHarness(settings: const AppSettings(onboardingSeen: true))))!;
    addTearDown(harness.dispose);
    await tester.runAsync(() async {
      final project = await harness.repository.create(
        const ProjectDraft(
          name: 'Storage test',
          aspectRatio: AspectRatioSpec.square1x1,
          fps: 30,
          resolutionPreset: ResolutionPreset.p480,
        ),
      );
      await File('${harness.storage.mediaDirectory(project.id).path}/m_demo.mp4')
          .writeAsBytes(List<int>.filled(4096, 1), flush: true);
    });

    await _pumpApp(tester, harness, AppRoutes.settings);
    await _settle(tester);

    // 4096 bytes of media plus the small project.json file.
    expect(find.text('التخزين'), findsOneWidget);
    expect(find.text('مشروع واحد'), findsOneWidget);
    expect(find.textContaining('ملف وسائط واحد'), findsOneWidget);
    expect(find.textContaining('4.0 KB'), findsWidgets);

    final deleteButton = find.text('حذف كل البيانات');
    await tester.ensureVisible(deleteButton);
    await tester.pumpAndSettle();
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();

    // Confirmation dialog.
    expect(find.text('حذف كل البيانات؟'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'حذف'));
    await _settle(tester);

    expect(find.text('تم حذف كل بيانات المشاريع.'), findsOneWidget);
    expect(await tester.runAsync(harness.repository.list), isEmpty);
    expect(await tester.runAsync(() => harness.storage.projectsDirectory.exists()), isFalse);
    // Language and accent stay; onboarding will show again on the next launch.
    expect(harness.dependencies.settingsController.language, AppLanguage.ar);
    expect(harness.dependencies.settingsController.onboardingSeen, isFalse);
  });

  testWidgets('project library lists projects and deletes one after confirmation', (tester) async {
    final harness = (await tester.runAsync(() => _buildHarness()))!;
    addTearDown(harness.dispose);
    await tester.runAsync(() async {
      await harness.repository.create(
        const ProjectDraft(
          name: 'مشروع أول',
          aspectRatio: AspectRatioSpec.portrait9x16,
          fps: 30,
          resolutionPreset: ResolutionPreset.p1080,
        ),
      );
      await harness.repository.create(
        const ProjectDraft(
          name: 'مشروع ثانٍ',
          aspectRatio: AspectRatioSpec.landscape16x9,
          fps: 60,
          resolutionPreset: ResolutionPreset.p4k,
        ),
      );
    });

    await _pumpApp(tester, harness, AppRoutes.library);
    await _settle(tester);

    expect(find.text('مكتبة المشاريع'), findsOneWidget);
    expect(find.text('مشروع أول'), findsOneWidget);
    expect(find.text('مشروع ثانٍ'), findsOneWidget);
    expect(find.text('مشروعان'), findsOneWidget);

    // Search narrows the list.
    await tester.enterText(find.byType(TextField).first, 'ثانٍ');
    await tester.pumpAndSettle();
    expect(find.text('مشروع أول'), findsNothing);
    expect(find.text('مشروع ثانٍ'), findsOneWidget);

    // Delete the visible project through its menu.
    await tester.tap(find.byIcon(Symbols.more_vert_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('حذف'));
    await tester.pumpAndSettle();
    expect(find.text('حذف المشروع؟'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'حذف'));
    await _settle(tester);

    expect(find.text('لا توجد نتائج'), findsOneWidget);
    final remaining = await tester.runAsync(harness.repository.list);
    expect(remaining!.map((p) => p.name).toList(), ['مشروع أول']);
  });

  testWidgets('phone-size screens lay out without overflow', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final harness = (await tester.runAsync(() => _buildHarness()))!;
    addTearDown(harness.dispose);

    await _pumpApp(tester, harness, AppRoutes.home);
    expect(find.text('المشاريع الأخيرة'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('مشروع جديد'));
    await _settle(tester);
    expect(find.text('إنشاء المشروع'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byType(BackButton));
    await _settle(tester);

    await tester.tap(find.byIcon(Symbols.settings_rounded));
    await _settle(tester);
    expect(find.text('الإعدادات'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
