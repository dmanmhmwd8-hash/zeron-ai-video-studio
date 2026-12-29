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
    idGenerator: IdGenerator(random: Random(42)),
  );
  final platform = FakePlatformPlugin();
  final players = <FakePreviewPlayerAdapter>[];
  final dependencies = AppDependencies(
    storage: storage,
    repository: repository,
    processing: processing,
    previewCache: previewCache,
    waveformCache: waveformCache,
    platform: platform,
    createPlayer: () {
      final player = FakePreviewPlayerAdapter();
      players.add(player);
      return player;
    },
    importEngine: importEngine,
  );
  final settingsController = SettingsController(storage: storage);
  await settingsController.load();
  final listController = ProjectListController(repository: repository, storage: storage);
  await listController.load();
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
