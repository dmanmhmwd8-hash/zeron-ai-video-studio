import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/bootstrap.dart';
import 'package:zeron_ai_video_studio/core/routing/app_router.dart';
import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/theme/app_theme.dart';
import 'package:zeron_ai_video_studio/features/media/application/media_import_engine.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_permission_gate.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_picker.dart';
import 'package:zeron_ai_video_studio/features/projects/application/project_list_controller.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/settings/application/settings_controller.dart';
import 'dart:io' show Directory;

import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/default_subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_transcription_service.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/translation_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_cpp_engine.dart';
import 'package:zeron_ai_video_studio/render/export_job_manager.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';
import 'package:zeron_ai_video_studio/l10n_masks/mask_localizations.dart';
import 'package:zeron_ai_video_studio/l10n_quality/quality_localizations.dart';
import 'package:zeron_ai_video_studio/l10n_perf/perf_localizations.dart';
import 'package:zeron_ai_video_studio/l10n_style/style_localizations.dart';

/// Provides the [AppDependencies] to the widget tree and starts the app.
class ZeronAppScope extends StatelessWidget {
  const ZeronAppScope({
    super.key,
    required this.dependencies,
    this.initialLocation = AppRoutes.splash,
  });

  final AppDependencies dependencies;
  final String initialLocation;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<AppDependencies>.value(value: dependencies),
        Provider<StorageManager>.value(value: dependencies.storage),
        Provider<ProjectRepository>.value(value: dependencies.repository),
        Provider<MediaImportEngine>.value(value: dependencies.importEngine),
        Provider<MediaPicker>.value(value: dependencies.mediaPicker),
        Provider<MediaPermissionGate>.value(value: dependencies.permissionGate),
        ChangeNotifierProvider<SettingsController>.value(value: dependencies.settingsController),
        ChangeNotifierProvider<ProjectListController>.value(value: dependencies.projectListController),
        if (dependencies.exportJobManager != null)
          ChangeNotifierProvider<ExportJobManager>.value(value: dependencies.exportJobManager!)
        else
          ChangeNotifierProvider<ExportJobManager>(
            create: (_) => ExportJobManager(
              runner: ProcessFfmpegRunner(),
              storage: dependencies.storage,
              repository: dependencies.repository,
            ),
          ),
        Provider<SubtitleEngine>.value(value: dependencies.subtitleEngine ?? DefaultSubtitleEngine()),
        Provider<SpeechToTextEngine>.value(
          value: dependencies.speechEngine ??
              WhisperCppEngine(binaryPath: '', modelPath: '', outputDirectory: Directory.systemTemp),
        ),
        Provider<TranslationEngine>.value(
          value: dependencies.translationEngine ?? LocalTranslationEngine(modelPath: '', runnerPath: ''),
        ),
        if (dependencies.transcriptionService != null)
          Provider<SubtitleTranscriptionService>.value(value: dependencies.transcriptionService!),
      ],
      child: ZeronApp(initialLocation: initialLocation),
    );
  }
}

/// Root widget: dark theme from the saved accent, locale and text direction
/// from the saved language, and the router.
class ZeronApp extends StatefulWidget {
  const ZeronApp({super.key, this.initialLocation = AppRoutes.splash});

  final String initialLocation;

  @override
  State<ZeronApp> createState() => _ZeronAppState();
}

class _ZeronAppState extends State<ZeronApp> {
  late final GoRouter _router = createAppRouter(initialLocation: widget.initialLocation);

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final theme = ZeronTheme.dark(accent: settings.accent);

    return MaterialApp.router(
      onGenerateTitle: (context) => AppLocalizations.of(context).appName,
      debugShowCheckedModeBanner: false,
      theme: theme,
      darkTheme: theme,
      themeMode: ThemeMode.dark,
      locale: Locale(settings.language.code),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: [
        ...AppLocalizations.localizationsDelegates,
        MaskLocalizations.delegate,
        QualityLocalizations.delegate,
        StyleLocalizations.delegate,
        PerfLocalizations.delegate,
      ],
      routerConfig: _router,
    );
  }
}
