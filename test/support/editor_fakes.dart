import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/bootstrap.dart';
import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/engines/cache/preview_cache.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffprobe_parser.dart';
import 'package:zeron_ai_video_studio/engines/impl/transcode_job.dart';
import 'package:zeron_ai_video_studio/engines/media_processing_engine.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/player/preview_player_adapter.dart';
import 'package:zeron_ai_video_studio/features/media/application/media_import_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/application/project_list_controller.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/settings/application/settings_controller.dart';
import 'package:zeron_ai_video_studio/features/settings/data/settings_store.dart';
import 'package:zeron_ai_video_studio/features/settings/domain/app_settings.dart';

import 'fakes.dart';

/// 1x1 transparent PNG: a valid image so the media cache can decode it.
final Uint8List kTinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// Fake [MediaProcessingEngine]: no FFmpeg runs. Frame requests return a 1x1
/// PNG, waveforms return a fixed pattern, transcodes write the output file and
/// finish successfully (or fail when [failTranscode] is set).
class FakeMediaProcessingEngine implements MediaProcessingEngine {
  final List<TranscodeRequest> transcodeRequests = [];
  int frameCalls = 0;
  int waveformCalls = 0;
  bool failTranscode = false;

  @override
  Future<MediaProbeInfo> probe(String filePath) async =>
      const MediaProbeInfo(durationMs: 10000, formatName: 'mp4', formatLongName: 'Fake format', sizeBytes: 1000, bitRate: 800000);

  @override
  Future<ExtractedFrame> extractFrame({
    required String filePath,
    required int timeMs,
    required int width,
    required int height,
  }) async {
    frameCalls++;
    return ExtractedFrame(bytes: kTinyPng, width: width, height: height, isPng: true);
  }

  @override
  Future<List<ExtractedFrame>> extractThumbnailStrip({
    required String filePath,
    required int startMs,
    required int endMs,
    required int count,
    required int width,
    required int height,
  }) async {
    return List.generate(count, (_) => ExtractedFrame(bytes: kTinyPng, width: width, height: height, isPng: true));
  }

  @override
  Future<WaveformPeaksResult> extractWaveform({
    required String filePath,
    required int buckets,
    int sampleRate = 44100,
  }) async {
    waveformCalls++;
    return WaveformPeaksResult(
      peaks: List<double>.generate(buckets, (i) => i.isEven ? 0.8 : 0.3),
      durationMs: 10000,
      sampleRate: sampleRate,
      buckets: buckets,
    );
  }

  @override
  TranscodeJob startTranscode(TranscodeRequest request) {
    transcodeRequests.add(request);
    final job = TranscodeJob(
      inputPath: request.inputPath,
      outputPath: request.outputPath,
      startMs: request.startMs,
      durationMs: request.durationMs,
    );
    job.onCancel = () => job.finish(
      TranscodeResult(outputPath: request.outputPath, state: EngineJobState.cancelled),
    );
    scheduleMicrotask(() async {
      job.markRunning();
      job.reportProgress(0.5);
      if (failTranscode) {
        job.finish(
          TranscodeResult(outputPath: request.outputPath, state: EngineJobState.failed, errorCode: 'fake', errorMessage: 'Fake transcode failure.'),
        );
        return;
      }
      final out = File(request.outputPath);
      await out.parent.create(recursive: true);
      await out.writeAsBytes(const [0, 1, 2, 3]);
      job.finish(TranscodeResult(outputPath: request.outputPath, state: EngineJobState.completed, durationMs: 10000));
    });
    return job;
  }

  @override
  Future<void> dispose() async {}
}

/// Fake [PreviewPlayerAdapter]: records calls and renders a black box.
class FakePreviewPlayerAdapter implements PreviewPlayerAdapter {
  bool _ready = false;
  String? _path;
  int _positionMs = 0;
  bool _playing = false;
  double _speed = 1;
  double _volume = 1;
  bool disposed = false;

  final List<String> openedPaths = [];

  @override
  bool get isReady => _ready;

  @override
  String? get currentPath => _path;

  @override
  int get positionMs => _positionMs;

  @override
  bool get isPlaying => _playing;

  @override
  Size? get videoSize => const Size(1280, 720);

  double get appliedSpeed => _speed;

  double get appliedVolume => _volume;

  @override
  Future<void> open(String filePath) async {
    _path = filePath;
    openedPaths.add(filePath);
    _positionMs = 0;
    _ready = true;
  }

  @override
  Future<void> play() async {
    _playing = true;
  }

  @override
  Future<void> pause() async {
    _playing = false;
  }

  @override
  Future<void> seekTo(int positionMs) async {
    _positionMs = positionMs < 0 ? 0 : positionMs;
  }

  @override
  Future<void> setSpeed(double speed) async {
    _speed = speed.clamp(0.25, 4.0);
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
  }

  @override
  Widget buildView({BoxFit fit = BoxFit.contain}) =>
      const ColoredBox(key: ValueKey('fakePlayerView'), color: Colors.black, child: SizedBox.expand());

  @override
  Future<void> dispose() async {
    disposed = true;
    _playing = false;
    _ready = false;
  }
}

/// Real storage, repository and caches on a temporary folder with fake media
/// processing, fake player and fake platform plugins.
class EditorHarness {
  EditorHarness({
    required this.tempDir,
    required this.storage,
    required this.repository,
    required this.processing,
    required this.previewCache,
    required this.waveformCache,
    required this.players,
    required this.dependencies,
    required this.settingsController,
    required this.listController,
  });

  final Directory tempDir;
  final StorageManager storage;
  final JsonProjectRepository repository;
  final FakeMediaProcessingEngine processing;
  final PreviewCache previewCache;
  final PreviewCache waveformCache;
  final List<FakePreviewPlayerAdapter> players;
  final AppDependencies dependencies;
  final SettingsController settingsController;
  final ProjectListController listController;

  Future<void> dispose() async {
    settingsController.dispose();
    listController.dispose();
    if (await tempDir.exists()) {
      try {
        await tempDir.delete(recursive: true);
      } on FileSystemException {
        // Windows may keep file handles open briefly; ignore cleanup failures.
      }
    }
  }
}

Future<EditorHarness> buildEditorHarness({
  AppSettings settings = const AppSettings(onboardingSeen: true),
}) async {
  final tempDir = await Directory.systemTemp.createTemp('zeron_editor_test_');
  final storage = StorageManager.inAppDocuments(Directory(p.join(tempDir.path, 'documents')));
  await storage.ensureRoot();
  final repository = JsonProjectRepository(storage: storage);
  final processing = FakeMediaProcessingEngine();
  final previewCache = PreviewCache(directory: storage.previewCacheDirectory, maxBytes: 32 * 1024 * 1024);
  final waveformCache = PreviewCache(directory: storage.waveformCacheDirectory, maxBytes: 8 * 1024 * 1024);
  final importEngine = MediaImportEngine(
    storage: storage,
    prober: FakeMediaProber(results: const {}),
    thumbnailGenerator: FakeThumbnailGenerator(),
    maxChecksumBytes: 0,
  );
  final settingsStore = InMemorySettingsStore(settings);
  final settingsController = SettingsController(store: settingsStore, initial: settings);
  final listController = ProjectListController(repository: repository);
  final players = <FakePreviewPlayerAdapter>[];

  final dependencies = AppDependencies(
    storage: storage,
    repository: repository,
    importEngine: importEngine,
    mediaPicker: FakeMediaPicker(),
    permissionGate: FakePermissionGate(),
    settingsController: settingsController,
    projectListController: listController,
    mediaProcessing: processing,
    previewCache: previewCache,
    waveformCache: waveformCache,
    playerFactory: () {
      final player = FakePreviewPlayerAdapter();
      players.add(player);
      return player;
    },
  );

  return EditorHarness(
    tempDir: tempDir,
    storage: storage,
    repository: repository,
    processing: processing,
    previewCache: previewCache,
    waveformCache: waveformCache,
    players: players,
    dependencies: dependencies,
    settingsController: settingsController,
    listController: listController,
  );
}

/// Saves [project] with new media sources and tracks.
Future<Project> saveWithTimeline(
  EditorHarness harness,
  Project project, {
  required List<dynamic> mediaSources,
  required List<dynamic> tracks,
}) async {
  final next = project.copyWith(mediaSources: mediaSources.cast(), tracks: tracks.cast());
  return harness.repository.save(next);
}
