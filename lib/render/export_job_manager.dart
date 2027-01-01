import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/export_engine.dart';
import 'package:zeron_ai_video_studio/engines/ffmpeg/ffmpeg_runner.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/performance/encoder_capability.dart';
import 'package:zeron_ai_video_studio/performance/gpu_job_queue.dart';
import 'package:zeron_ai_video_studio/render/export_presets.dart';
import 'package:zeron_ai_video_studio/render/ffmpeg_export_engine.dart';
import 'package:zeron_ai_video_studio/render/text_rasterizer.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart';

/// Lifecycle of an export job as the UI sees it.
enum ExportJobStatus {
  queued,
  running,
  completed,
  cancelled,
  failed,
  interrupted,
}

/// Persisted state of one export job.
class ExportJobRecord {
  ExportJobRecord({
    required this.id,
    required this.projectId,
    required this.projectName,
    required this.outputPath,
    required this.status,
    required this.width,
    required this.height,
    required this.fps,
    required this.durationMs,
    required this.totalFrames,
    required this.createdAt,
    this.progress = 0,
    this.currentFrame = 0,
    this.etaMs,
    this.elapsedMs,
    this.sizeBytes,
    this.message,
    this.finishedAt,
    this.container,
    this.videoCodec,
    this.audioCodec,
  });

  final String id;
  final String projectId;
  final String projectName;
  final String outputPath;
  ExportJobStatus status;

  /// Fraction of the timeline FFmpeg has reported, 0..1.
  double progress;
  int currentFrame;
  final int totalFrames;
  int? etaMs;
  int? elapsedMs;
  int? sizeBytes;
  String? message;
  final int width;
  final int height;
  final int fps;
  final int durationMs;
  final DateTime createdAt;
  DateTime? finishedAt;
  final String? container;
  final String? videoCodec;
  final String? audioCodec;

  bool get isActive =>
      status == ExportJobStatus.queued || status == ExportJobStatus.running;
  bool get isFinished =>
      status == ExportJobStatus.completed ||
      status == ExportJobStatus.cancelled ||
      status == ExportJobStatus.failed ||
      status == ExportJobStatus.interrupted;

  ExportJobRecord copyWith({
    ExportJobStatus? status,
    double? progress,
    int? currentFrame,
    int? etaMs,
    int? elapsedMs,
    int? sizeBytes,
    String? message,
    DateTime? finishedAt,
  }) => ExportJobRecord.fromJson({
    ...toJson(),
    'status': (status ?? this.status).name,
    'progress': progress ?? this.progress,
    'currentFrame': currentFrame ?? this.currentFrame,
    'etaMs': etaMs ?? this.etaMs,
    'elapsedMs': elapsedMs ?? this.elapsedMs,
    'sizeBytes': sizeBytes ?? this.sizeBytes,
    'message': message ?? this.message,
    'finishedAt': (finishedAt ?? this.finishedAt)?.toIso8601String(),
  });

  JsonMap toJson() => {
    'id': id,
    'projectId': projectId,
    'projectName': projectName,
    'outputPath': outputPath,
    'status': status.name,
    'progress': progress,
    'currentFrame': currentFrame,
    'totalFrames': totalFrames,
    'etaMs': etaMs,
    'elapsedMs': elapsedMs,
    'sizeBytes': sizeBytes,
    'message': message,
    'width': width,
    'height': height,
    'fps': fps,
    'durationMs': durationMs,
    'createdAt': createdAt.toIso8601String(),
    'finishedAt': finishedAt?.toIso8601String(),
    'container': container,
    'videoCodec': videoCodec,
    'audioCodec': audioCodec,
  };

  factory ExportJobRecord.fromJson(JsonMap json) {
    ExportJobStatus status = ExportJobStatus.interrupted;
    for (final s in ExportJobStatus.values) {
      if (s.name == json['status']) status = s;
    }
    return ExportJobRecord(
      id: json['id'] as String? ?? '',
      projectId: json['projectId'] as String? ?? '',
      projectName: json['projectName'] as String? ?? '',
      outputPath: json['outputPath'] as String? ?? '',
      status: status,
      progress: (json['progress'] as num?)?.toDouble() ?? 0,
      currentFrame: (json['currentFrame'] as num?)?.toInt() ?? 0,
      totalFrames: (json['totalFrames'] as num?)?.toInt() ?? 0,
      etaMs: (json['etaMs'] as num?)?.toInt(),
      elapsedMs: (json['elapsedMs'] as num?)?.toInt(),
      sizeBytes: (json['sizeBytes'] as num?)?.toInt(),
      message: json['message'] as String?,
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      fps: (json['fps'] as num?)?.toInt() ?? 30,
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      finishedAt: DateTime.tryParse(json['finishedAt'] as String? ?? ''),
      container: json['container'] as String?,
      videoCodec: json['videoCodec'] as String?,
      audioCodec: json['audioCodec'] as String?,
    );
  }
}

/// Owns export jobs outside the widget tree, so a render keeps running when
/// the user leaves the export screen.
///
/// Job state is written to `cache/export_jobs.json` after every state change
/// (progress updates are throttled). When the app is closed, the operating
/// system stops the render: on the next start any job that was running is
/// marked `interrupted` with an honest message, and the partial file is not
/// kept under the final name.
class ExportJobManager extends ChangeNotifier {
  ExportJobManager({
    required FfmpegRunner runner,
    required StorageManager storage,
    required ProjectRepository repository,
    this.rasterizeText = rasterizeTextLayerPng,
    EncoderCapability capability = EncoderCapability.cpuOnly,
    GpuJobQueue? gpuQueue,
  }) : _storage = storage,
       _capability = capability {
    _engine = FfmpegExportEngine(
      runner: runner,
      scratchDirectory: storage.scratchDirectory,
      exportDirectory: storage.exportsDirectory,
      pathFor: (projectId, media) => _pathFor(storage, projectId, media),
      rasterizeText: rasterizeText,
      gpuQueue: gpuQueue ?? GpuJobQueue(),
      capability: capability,
    );
  }

  EncoderCapability _capability;

  /// What encoders this machine really supports.
  EncoderCapability get capability => _capability;

  /// Which video encoder the next H.264 export uses: `h264_nvenc` or `libx264`.
  String get encoderLabel => _capability.label;

  /// Runs the runtime NVENC probe (list encoders + real short encode) and
  /// applies the result to later exports. CPU-only machines stay on libx264.
  Future<EncoderCapability> detectEncoders({required String ffmpegExecutable}) async {
    final result = await EncoderDetector(ffmpegExecutable: ffmpegExecutable).detect();
    _capability = result;
    _engine.capability = result;
    notifyListeners();
    return result;
  }

  final StorageManager _storage;
  final TextRasterizer rasterizeText;
  late final FfmpegExportEngine _engine;

  final List<ExportJobRecord> _jobs = [];
  final Map<String, StreamSubscription<EngineJobProgress>> _subscriptions = {};
  final Map<String, DateTime> _startedAt = {};
  bool _loaded = false;
  Timer? _persistTimer;

  List<ExportJobRecord> get jobs => List.unmodifiable(_jobs);
  bool get hasActiveJob => _jobs.any((j) => j.isActive);
  ExportJobRecord? get activeJob {
    for (final job in _jobs) {
      if (job.isActive) return job;
    }
    return null;
  }

  List<ExportJobRecord> jobsForProject(String projectId) => [
    for (final j in _jobs)
      if (j.projectId == projectId) j,
  ];
  ExportJobRecord? jobById(String id) {
    for (final j in _jobs) {
      if (j.id == id) return j;
    }
    return null;
  }

  File get _jobsFile =>
      File(p.join(_storage.cacheDirectory.path, 'export_jobs.json'));

  static String? _pathFor(
    StorageManager storage,
    String projectId,
    MediaSource media,
  ) {
    if (media.isCopied && media.relativePath.isNotEmpty) {
      final resolved = storage.resolveProjectPath(
        projectId,
        media.relativePath,
      );
      if (resolved != null) return resolved;
    }
    final original = media.originalPath;
    if (original != null && original.isNotEmpty) return original;
    return null;
  }

  /// Loads persisted jobs. Jobs that were running when the app closed become
  /// [ExportJobStatus.interrupted].
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final file = _jobsFile;
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return;
      var changed = false;
      for (final raw in decoded) {
        if (raw is! Map) continue;
        final record = ExportJobRecord.fromJson(Map<String, dynamic>.from(raw));
        if (record.id.isEmpty) continue;
        if (record.isActive) {
          record.status = ExportJobStatus.interrupted;
          record.message = 'The app closed before this render finished. Start the export again.';
          record.finishedAt = DateTime.now();
          changed = true;
        }
        _jobs.add(record);
      }
      _jobs.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      if (changed) unawaited(_persistNow());
      notifyListeners();
    } catch (_) {
      // A damaged job file must never block the app.
    }
  }

  /// Starts a new export job for [project]. Returns the new record.
  Future<ExportJobRecord> startExport({
    required Project project,
    required ExportSettings settings,
    String? outputPath,
  }) async {
    await load();
    final errors = validateExportSettings(settings);
    if (errors.isNotEmpty) {
      throw EngineException(
        'invalid_export',
        'Invalid export settings: ${errors.join(', ')}',
      );
    }
    final support = exportSupportFor(settings);
    if (!support.supported) {
      throw EngineException(
        'unsupported_export',
        support.reason ?? 'Unsupported export settings.',
      );
    }
    final duration = timelineDurationMs(project);
    if (duration <= 0) {
      throw const EngineException(
        'empty_timeline',
        'The timeline is empty. Add clips before exporting.',
      );
    }
    if (_jobs.any((j) => j.projectId == project.id && j.isActive)) {
      throw const EngineException(
        'export_running',
        'An export of this project is already running.',
      );
    }
    try {
      await _storage.exportsDirectory.create(recursive: true);
    } catch (_) {}
    final chosen = outputPath?.trim();
    final resolvedOutput = (chosen != null && chosen.isNotEmpty)
        ? chosen
        : await _uniqueOutputPath(
            exportFileNameFor(project.name, support.extension),
          );
    if (chosen != null && chosen.isNotEmpty) {
      try {
        await Directory(p.dirname(chosen)).create(recursive: true);
      } catch (_) {}
    }
    final exportJob = await _engine.start(
      ExportRequest(
        project: project,
        settings: settings,
        outputPath: resolvedOutput,
      ),
    );
    final totalFrames = (duration * settings.fps / 1000).ceil();
    final record = ExportJobRecord(
      id: exportJob.id,
      projectId: project.id,
      projectName: project.name,
      outputPath: resolvedOutput,
      status: ExportJobStatus.running,
      width: settings.width,
      height: settings.height,
      fps: settings.fps,
      durationMs: duration,
      totalFrames: totalFrames,
      createdAt: DateTime.now(),
      container: settings.container.name,
      videoCodec: settings.videoCodec.name,
      audioCodec: settings.audioCodec.name,
    );
    _jobs.insert(0, record);
    _startedAt[record.id] = DateTime.now();
    notifyListeners();
    unawaited(_persistNow());

    _subscriptions[record.id] = _engine
        .progress(record.id)
        .listen(
          (update) {
            if (!record.isActive) return;
            if (update.state == EngineJobState.running) {
              if (update.stage == 'queued') {
                record.status = ExportJobStatus.queued;
                notifyListeners();
                return;
              }
              if (record.status == ExportJobStatus.queued) {
                record.status = ExportJobStatus.running;
              }
              record.progress = (update.fraction ?? record.progress)
                  .clamp(0.0, 1.0)
                  .toDouble();
              record.currentFrame = (record.progress * record.totalFrames)
                  .floor()
                  .clamp(0, record.totalFrames)
                  .toInt();
              record.etaMs = update.etaMs ?? record.etaMs;
              final started = _startedAt[record.id];
              if (started != null) {
                  record.elapsedMs = DateTime.now()
                      .difference(started)
                      .inMilliseconds;
              }
              notifyListeners();
              _schedulePersist();
            }
          },
          onDone: () {
            _subscriptions.remove(record.id);
          },
        );

    unawaited(
      _engine
          .result(record.id)
          .then((result) {
            record.status = ExportJobStatus.completed;
            record.progress = 1;
            record.currentFrame = record.totalFrames;
            record.etaMs = 0;
            record.sizeBytes = result.sizeBytes;
            record.finishedAt = DateTime.now();
            final started = _startedAt[record.id];
            if (started != null) {
                record.elapsedMs = record.finishedAt!
                    .difference(started)
                    .inMilliseconds;
            }
            notifyListeners();
            unawaited(_persistNow());
          })
          .catchError((Object error) {
            if (error is EngineException && error.code == 'cancelled') {
              record.status = ExportJobStatus.cancelled;
              record.message = null;
            } else {
              record.status = ExportJobStatus.failed;
              record.message = error is EngineException
                  ? error.message
                  : error.toString();
            }
            record.etaMs = null;
            record.finishedAt = DateTime.now();
            notifyListeners();
            unawaited(_persistNow());
          }),
    );
    return record;
  }

  Future<String> _uniqueOutputPath(String fileName) async {
    final dir = _storage.exportsDirectory;
    final base = p.basenameWithoutExtension(fileName);
    final ext = p.extension(fileName);
    var candidate = p.join(dir.path, fileName);
    var counter = 2;
    while (await File(candidate).exists() ||
        await File('$candidate.part').exists()) {
      candidate = p.join(dir.path, '${base}_$counter$ext');
      counter++;
    }
    return candidate;
  }

  Future<void> cancel(String jobId) async {
    final record = jobById(jobId);
    if (record == null || !record.isActive) return;
    await _engine.cancel(jobId);
  }

  /// True when the finished file of [record] is still on disk.
  bool outputExists(ExportJobRecord record) {
    try {
      return File(record.outputPath).existsSync();
    } catch (_) {
      return false;
    }
  }

  void _schedulePersist() {
    _persistTimer ??= Timer(const Duration(milliseconds: 400), () {
      _persistTimer = null;
      unawaited(_persistNow());
    });
  }

  Future<void> _persistNow() async {
    try {
      final file = _jobsFile;
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode([for (final job in _jobs) job.toJson()]),
      );
    } catch (_) {
      // Persisting job state is best effort; the in-memory state stays valid.
    }
  }

  /// Writes the job file now (used by tests and on app pause).
  Future<void> flush() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    await _persistNow();
  }

  @override
  void dispose() {
    _persistTimer?.cancel();
    for (final sub in _subscriptions.values) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
    unawaited(_engine.dispose());
    super.dispose();
  }
}
