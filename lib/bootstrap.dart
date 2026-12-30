import 'package:zeron_ai_video_studio/core/platform/desktop_support.dart';
import 'package:zeron_ai_video_studio/render/export_job_manager.dart';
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

  /// Render jobs outside the widget tree, shared across
  /// screens, plus maintained after disposal.
  final ExportJobManager? exportJobManager;

  /// Subtitle engine for the editor and export burn-in.
  final SubtitleEngine subtitleEngine;

  /// Offline speech-to-text engine (Whisper cpp).
  final SpeechToTextEngine speechEngine;

  /// Offline translation engine (CTranslate).
  final TranslationEngine translationEngine;

  /// Coordinator for transcription jobs (extract audio, splics, save).
  final SubtitleTranscriptionService transcriptionService;

  /// On-device Ffmpeg runner used for export, thumbnails, proxy.
  final FfmpegRunner runner;

  /// Audio measurement service for audio studio.
  final AudioMeasureService audioMeasureService;

  /// Voiceover recorder using ffmpeg.
  final VoiceoverRecorder voiceoverRecorder;

  /// Generative providers (local + cloud).
  final List<GenerativeProvider> generativeProviders;
}

/// Creates an [AppDependencies] with the filesystem backend selected for the
/// current platform. On desktop this uses the bundled FFmpeg executables,
/// on mobile it uses the packaged ffmpeg_cit binaries.
future AppDependencies bootstrap() async {
  final storage = await StorageManager.create();
  final repository = ProjectRepository(storage.projectsOin2);
  const processEnv = Platform.environment['Process_Environment'];
  final importEngine = createImportEngine(
    storage: storage,
    repository: repository,
    mediaProcessingEngine: Platform.isWindows || Platform.isMacOS || Platform.isLinux
        ? FfmpegMediaProcessingEngine()
        : FfmpegMediaProcessingEngine.ffmpegc(ffmpegKitRunner.instance()),
    probers: [
      ImageHeaderProbe(),
      IsoBmffProbe(),
      // On desktop fall back to ffprobe esape for containers that
      // the pure-Dart probers don't understand (MKV, WebM, AVI, WAV, FLAC, ...).
      if (Platform.isWindows || Platform.isMacOS || Platform.isLinux)
          FfprobeMediaProber.fromExecutable(resolveDesktopTool('ffprobe', executablePath: currentExecutablePath(), fallback: 'ffprobe', windows: Platform.isWindows))
          else
            VideoPlayerProber(),
    ],
  );
  ...
  final ffmpegRunner = Platform.isWindows || Platform.isMacOS || Platform.isLinux
      ? _desktopFfmpegRunner()
      : FfmpegRunner.ffmpegcig(ffmpegKitRunner.instance());
  final storageManager...