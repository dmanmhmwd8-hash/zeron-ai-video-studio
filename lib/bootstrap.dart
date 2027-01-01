import 'package:zeron_ai_video_studio/core/platform/desktop_support.dart';
import 'package:zeron_ai_video_studio/render/export_job_manager.dart';
import 'dart:async' show unawaited;
import 'dart:io' show Directory, Platform;

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/engines/cache/preview_cache.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_kit_runner.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/process_ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/engines/impl/ffmpeg_media_processing_engine.dart';
import 'package:zeron_ai_video_studio/engines/media_processing_engine.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/player/preview_player_adapter.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/player/video_player_adapter.dart';
import 'package:zeron_ai_video_studio/features/media/application/media_import_engine.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_permission_gate.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_picker.dart';
import 'package:zeron_ai_video_studio/features/media/probe/ffprobe_media_prober.dart';
import 'package:zeron_ai_video_studio/features/media/probe/image_header_probe.dart';
import 'package:zeron_ai_video_studio/features/media/probe/iso_bmff_probe.dart';
import 'package:zeron_ai_video_studio/features/media/probe/media_prober.dart';
import 'package:zeron_ai_video_studio/features/media/probe/video_player_prober.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/media/thumbnails/thumbnail_generator.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/default_subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_transcription_service.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/translation_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/whisper_cpp_engine.dart';
import 'package:zeron_ai_video_studio/features/audio/application/audio_measure_service.dart';
import 'package:zeron_ai_video_studio/features/audio/application/voiceover_recorder.dart';
import 'package:zeron_ai_video_studio/features/generative/application/cloud_generative_adapter.dart';
import 'package:zeron_ai_video_studio/features/generative/application/local_generative_provider.dart';
import 'package:zeron_ai_video_studio/features/generative/domain/generative_models.dart';
import 'package:path/path.dart' as p;
import 'package:zeron_ai_video_studio/features/projects/application/project_list_controller.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/settings/application/settings_controller.dart';
import 'package:zeron_ai_video_studio/features/settings/data/settings_store.dart';

/// Everything the widget tree needs, created once at startup.
///
/// Screens read these objects from `provider`. Tests build the same container
/// with fakes and temporary directories.
class AppDependencies {
  const AppDependencies({
    required this.storage,
    required this.repository,
    required this.importEngine,
    required this.mediaPicker,
    required this.permissionGate,
    required this.settingsController,
    required this.projectListController,
    this.mediaProcessing,
    this.previewCache,
    this.waveformCache,
    this.playerFactory,
    this.exportJobManager,
    this.subtitleEngine,
    this.speechEngine,
    this.translationEngine,
    this.transcriptionService,
    this.runner,
    this.audioMeasureService,
    this.voiceoverRecorder,
    this.generativeProviders,
  });

  final StorageManager storage;
  final ProjectRepository repository;
  final MediaImportEngine importEngine;
  final MediaPicker mediaPicker;
  final MediaPermissionGate permissionGate;
  final SettingsController settingsController;
  final ProjectListController projectListController;

  /// On-device FFmpeg media processing for the editing workspace (probe,
  /// frames, thumbnails, waveform peaks, trim/transcode jobs, proxies).
  final MediaProcessingEngine? mediaProcessing;

  /// Disk cache for extracted preview frames and filmstrip tiles.
  final PreviewCache? previewCache;

  /// Disk cache for waveform peaks.
  final PreviewCache? waveformCache;

  /// Creates the preview player of the editing workspace (`video_player`).
  final PreviewPlayerFactory? playerFactory;

  /// Render jobs outside the widget tree, shared by the editor, the project
  /// screen and the export screen.
  final ExportJobManager? exportJobManager;

  /// Subtitle cues, SRT/VTT import and export, and ASS burn-in files.
  final SubtitleEngine? subtitleEngine;

  /// Local, offline speech-to-text engine (Whisper by default).
  final SpeechToTextEngine? speechEngine;

  /// Offline translation. Reports unavailable unless a local model exists.
  final TranslationEngine? translationEngine;

  /// Extracts audio with FFmpeg and runs [speechEngine] on it.
  final SubtitleTranscriptionService? transcriptionService;

  /// Raw FFmpeg runner shared with the Phase 6 audio and generative tools.
  final FfmpegRunner? runner;

  /// Measures the noise floor before and after noise reduction.
  final AudioMeasureService? audioMeasureService;

  /// Records voiceover from the machine microphone.
  final VoiceoverRecorder? voiceoverRecorder;

  /// Generative providers: the local on-device provider first, then cloud
  /// adapters that stay disabled until a key is configured.
  final List<GenerativeProvider>? generativeProviders;
}

/// Production wiring: documents folder storage, SharedPreferences settings,
/// real picker, permission gate, probers and thumbnail generator.
Future<AppDependencies> createProductionDependencies() async {
  final documentsDirectory = await getApplicationDocumentsDirectory();
  final storage = StorageManager.inAppDocuments(documentsDirectory);
  await storage.ensureRoot();

  final repository = JsonProjectRepository(storage: storage);

  // FFmpeg binding: native ffmpeg-kit libraries (package
  // ffmpeg_kit_flutter_new_min_gpl) on Android and iOS; the ffmpeg/ffprobe
  // executables through Process on desktop (Linux, macOS, Windows).
  // Android/iOS keep the native FFmpegKit binding. Desktop (Windows, Linux,
  // macOS) runs the ffmpeg/ffprobe executables. On Windows the build bundles
  // ffmpeg.exe and ffprobe.exe next to the app executable; those are used
  // first, then a PATH lookup.
  final FfmpegRunner ffmpegRunner = (Platform.isAndroid || Platform.isIOS)
      ? FFmpegKitRunner()
      : _desktopFfmpegRunner();

  final MediaProber fallbackProber = (Platform.isAndroid || Platform.isIOS)
      ? const VideoPlayerProber()
      : FfprobeMediaProber(runner: ffmpegRunner);

  final prober = CompositeMediaProber(
    isoBmffProbe: const IsoBmffProbe(),
    imageHeaderProbe: const ImageHeaderProbe(),
    fallbackProber: fallbackProber,
  );
  final importEngine = MediaImportEngine(
    storage: storage,
    prober: prober,
    thumbnailGenerator: const NativeThumbnailGenerator(),
  );

  final preferences = await SharedPreferences.getInstance();
  final settingsController = SettingsController(store: SharedPreferencesSettingsStore(preferences));
  await settingsController.load();

  final projectListController = ProjectListController(repository: repository);

  final mediaProcessing = FfmpegMediaProcessingEngine(
    runner: ffmpegRunner,
    scratchDirectory: storage.scratchDirectory,
  );
  final previewCache = PreviewCache(directory: storage.previewCacheDirectory, maxBytes: 96 * 1024 * 1024);
  final waveformCache = PreviewCache(directory: storage.waveformCacheDirectory, maxBytes: 8 * 1024 * 1024);
  final exportJobManager = ExportJobManager(runner: ffmpegRunner, storage: storage, repository: repository);
  await exportJobManager.load();
  // Phase 14: probe NVENC with the bundled ffmpeg (list encoders + real short
  // encode). CPU-only machines stay on libx264; this never blocks startup.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    unawaited(exportJobManager.detectEncoders(ffmpegExecutable: _desktopToolPath('ffmpeg')));
  }

  // Phase 5: subtitles and local speech-to-text. whisper.cpp runs as a separate
  // process; the binary and the ggml model are not in git. Look for them next
  // to the app (windows/runner/whisper), then in the app models folder, then
  // use ZERON_WHISPER_BINARY / ZERON_WHISPER_MODEL when set.
  final modelsDirectory = Directory(p.join(storage.rootDirectory.path, 'models'));
  final whisperPaths = resolveWhisperPaths(
    executablePath: currentExecutablePath(),
    modelsDirectory: modelsDirectory.path,
    windows: Platform.isWindows,
    envBinary: Platform.environment['ZERON_WHISPER_BINARY'],
    envModel: Platform.environment['ZERON_WHISPER_MODEL'],
  );
  final speechEngine = WhisperCppEngine(
    binaryPath: whisperPaths.binaryPath,
    modelPath: whisperPaths.modelPath,
    outputDirectory: storage.scratchDirectory,
  );
  final subtitleEngine = DefaultSubtitleEngine();
  final transcriptionService = SubtitleTranscriptionService(
    runner: ffmpegRunner,
    scratchDirectory: storage.scratchDirectory,
    speech: speechEngine,
    subtitles: subtitleEngine,
  );
  final translationEngine = LocalTranslationEngine(
    modelPath: p.join(modelsDirectory.path, 'translation.bin'),
    runnerPath: '',
  );

  return AppDependencies(
    storage: storage,
    repository: repository,
    importEngine: importEngine,
    mediaPicker: const FilePickerMediaPicker(),
    permissionGate: const PermissionHandlerMediaPermissionGate(),
    settingsController: settingsController,
    projectListController: projectListController,
    mediaProcessing: mediaProcessing,
    previewCache: previewCache,
    waveformCache: waveformCache,
    playerFactory: () => VideoPlayerAdapter(),
    exportJobManager: exportJobManager,
    subtitleEngine: subtitleEngine,
    speechEngine: speechEngine,
    translationEngine: translationEngine,
    transcriptionService: transcriptionService,
    runner: ffmpegRunner,
    audioMeasureService: AudioMeasureService(runner: ffmpegRunner, scratchDirectory: storage.scratchDirectory),
    voiceoverRecorder: FfmpegVoiceoverRecorder(runner: ffmpegRunner),
    generativeProviders: [
      LocalGenerativeProvider(runner: ffmpegRunner, scratchDirectory: storage.scratchDirectory),
      ...cloudProvidersFromEnvironment(),
    ],
  );
}

/// Bundled executable first, then PATH.
String _desktopToolPath(String name) {
  final exe = currentExecutablePath();
  final windows = Platform.isWindows;
  return exe.isEmpty
      ? name
      : resolveDesktopTool(name, executablePath: exe, fallback: name, windows: windows);
}

/// Desktop FFmpeg bridge: bundled executables first, then PATH.
FfmpegRunner _desktopFfmpegRunner() {
  return ProcessFfmpegRunner(
    ffmpegExecutable: _desktopToolPath('ffmpeg'),
    ffprobeExecutable: _desktopToolPath('ffprobe'),
  );
}
