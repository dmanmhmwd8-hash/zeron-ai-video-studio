import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import 'package:zeron_ai_video_studio/core/platform/desktop_support.dart';
import 'package:zeron_ai_video_studio/core/platform/window_channel.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/widgets/app_widgets.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/features/editor/presentation/editor_labels.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';
import 'package:zeron_ai_video_studio/l10n_perf/perf_localizations.dart';
import 'package:zeron_ai_video_studio/render/export_job_manager.dart';
import 'package:zeron_ai_video_studio/render/export_presets.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart';

/// Export screen: pick settings, see the estimate, start the render, watch
/// the real FFmpeg progress, cancel, and open or share the finished file.
///
/// The render itself lives in [ExportJobManager], outside the widget tree, so
/// it keeps running when this screen is left and reopened.
class ExportScreen extends StatefulWidget {
  const ExportScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen> {
  Project? _project;
  bool _loading = true;
  ExportSettings? _draft;
  String? _outputPath;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final project = await context.read<ProjectRepository>().load(widget.projectId);
      if (!mounted) return;
      setState(() {
        _project = project;
        _draft = project.exportSettings;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
      });
    }
  }

  ExportSettings get _settings => _draft ?? _project!.exportSettings;

  void _update(ExportSettings next) => setState(() => _draft = next);

  /// Even dimensions for [longEdge] (pixel count on the long side) with the
  /// project aspect ratio.
  (int width, int height) _dimensionsFor(int longEdge) {
    final project = _project!;
    final w = project.settings.resolution.width;
    final h = project.settings.resolution.height;
    final aspect = h <= 0 ? 16 / 9 : w / h;
    int even(num v) => (v / 2).round() * 2;
    if (aspect >= 1) {
      return (even(longEdge * aspect), longEdge);
    }
    return (longEdge, even(longEdge / aspect));
  }

  /// Copy of [base] with the Phase 3 export fields; `fileName: null` lets the
  /// engine build a fresh file name from the project name.
  ExportSettings _copy(
    ExportSettings base, {
    int? width,
    int? height,
    int? fps,
    ExportContainer? container,
    VideoCodec? videoCodec,
    AudioCodec? audioCodec,
    ExportQuality? quality,
    int? bitrateKbps,
    bool? includeAudio,
    bool clearBitrate = false,
  }) {
    return ExportSettings(
      container: container ?? base.container,
      videoCodec: videoCodec ?? base.videoCodec,
      audioCodec: audioCodec ?? base.audioCodec,
      quality: quality ?? base.quality,
      width: width ?? base.width,
      height: height ?? base.height,
      fps: fps ?? base.fps,
      videoBitrateKbps: clearBitrate ? null : (bitrateKbps ?? base.videoBitrateKbps),
      audioBitrateKbps: base.audioBitrateKbps,
      audioSampleRate: base.audioSampleRate,
      audioChannels: base.audioChannels,
      includeAudio: includeAudio ?? base.includeAudio,
    );
  }

  Future<void> _start() async {
    final project = _project;
    if (project == null) return;
    final l10n = AppLocalizations.of(context);
    final manager = context.read<ExportJobManager>();
    try {
      await manager.startExport(project: project, settings: _settings, outputPath: _outputPath);
      if (!mounted) return;
      if (_outputPath != null) setState(() => _outputPath = null);
      showAppSnackBar(context, l10n.exportStarted);
    } on EngineException catch (error) {
      if (!mounted) return;
      final message = _errorText(l10n, error.code);
      showAppSnackBar(context, message);
    }
  }

  /// Desktop: native save dialog for the output file. File extension follows
  /// the chosen container (.mp4 or .webm).
  Future<void> _chooseOutput() async {
    final project = _project;
    if (project == null) return;
    final l10n = AppLocalizations.of(context);
    final settings = _settings;
    final ext = settings.container == ExportContainer.webm ? 'webm' : 'mp4';
    try {
      final suggested = exportFileNameFor(project.name, ext);
      // Windows: native Save dialog from the runner (path only, no bytes written).
      String? path = await DesktopWindowChannel.chooseSavePath(
        fileName: suggested,
        extension: ext,
        label: l10n.desktopChooseOutput,
      );
      // Other desktop hosts: pick a folder, then join the suggested file name.
      if (path == null && !Platform.isWindows) {
        final dir = await FilePicker.pickDirectory(dialogTitle: l10n.desktopChooseOutput);
        if (dir != null && dir.path.isNotEmpty) path = p.join(dir.toFilePath(), suggested);
      }
      if (!mounted || path == null || path.trim().isEmpty) return;
      final lower = path.toLowerCase();
      setState(() => _outputPath = lower.endsWith('.$ext') ? path : '$path.$ext');
    } catch (_) {
      if (mounted) showAppSnackBar(context, l10n.exportFailedMessage);
    }
  }

  String _errorText(AppLocalizations l10n, String? code) => switch (code) {
    'empty_timeline' => l10n.exportEmptyTimeline,
    'export_active' => l10n.exportAlreadyRunning,
    'unsupported_export' => l10n.exportInvalidSettings,
    'invalid_export' => l10n.exportInvalidSettings,
    _ => l10n.exportFailedMessage,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final manager = context.watch<ExportJobManager>();
    final project = _project;
    final settings = project == null ? null : _settings;
    final jobs = manager.jobsForProject(widget.projectId).reversed.toList();

    return Scaffold(
      key: const ValueKey('exportScreen'),
      appBar: AppBar(
        leading: BackButton(onPressed: () => context.canPop() ? context.pop() : context.go('/home')),
        title: Text(l10n.exportTitle),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : project == null || settings == null
              ? Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: EmptyState(icon: Symbols.error_outline_rounded, title: l10n.exportTitle, body: l10n.exportFailedMessage),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.md, AppSpacing.xxl),
                  children: [
                    Text(l10n.exportProjectLabel(project.name), style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: AppSpacing.xs),
                    _settingsCard(context, l10n, project, settings),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      PerfLocalizations.of(context).encoderLine(
                        encoder: manager.encoderLabel,
                        nvenc: manager.capability.hasNvenc,
                        probed: manager.capability.probed,
                      ),
                      key: const ValueKey('exportEncoderNote'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
                    ),
                    if (jobs.any((j) => j.status == ExportJobStatus.queued))
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.xxs),
                        child: Text(
                          PerfLocalizations.of(context).perfGpuWaiting,
                          key: const ValueKey('exportGpuWaiting'),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.warning),
                        ),
                      ),
                    const SizedBox(height: AppSpacing.sm),
                    _estimateCard(context, l10n, project, settings),
                    const SizedBox(height: AppSpacing.xs),
                    Text(l10n.exportAppClosedNote, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.textTertiary)),
                    if (isDesktopUi) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            key: const ValueKey('exportChooseOutput'),
                            onPressed: _chooseOutput,
                            icon: const Icon(Symbols.folder_open_rounded, size: 18),
                            label: Text(l10n.desktopChooseOutput),
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Expanded(
                            child: Text(
                              _outputPath == null ? l10n.desktopOutputDefault : l10n.desktopOutputChosen(_outputPath!),
                              key: const ValueKey('exportOutputPath'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.textTertiary),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: AppSpacing.sm),
                    FilledButton.icon(
                      key: const ValueKey('exportStartButton'),
                      onPressed: jobs.any((j) => j.isActive) || !exportSupportFor(settings).supported ? null : _start,
                      icon: const Icon(Symbols.ios_share_rounded, size: 20),
                      label: Text(l10n.exportStart),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    Text(l10n.exportJobs, style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: AppSpacing.xs),
                    if (jobs.isEmpty)
                      Text(l10n.exportNoJobs, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary))
                    else
                      for (final job in jobs) ...[
                        _JobCard(record: job, manager: manager),
                        const SizedBox(height: AppSpacing.xs),
                      ],
                  ],
                ),
    );
  }

  // ---------------------------------------------------------------------------
  // Settings
  // ---------------------------------------------------------------------------

  Widget _settingsCard(BuildContext context, AppLocalizations l10n, Project project, ExportSettings settings) {
    final theme = Theme.of(context);
    final currentLongEdge = settings.width >= settings.height ? settings.width : settings.height;
    final currentFormat = switch ((settings.container, settings.videoCodec)) {
      (_, VideoCodec.hevc) => 'hevc',
      (ExportContainer.webm, _) => 'vp9',
      _ => 'h264',
    };
    final bitrateAuto = settings.videoBitrateKbps == null;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.outlineSoft),
      ),
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.exportSettings, style: theme.textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          Text(l10n.exportResolution, style: theme.textTheme.labelMedium),
          const SizedBox(height: AppSpacing.xxs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xxs,
            children: [
              for (final longEdge in exportLongEdges)
                ChoiceChip(
                  key: ValueKey('exportResolution-$longEdge'),
                  label: Text(() {
                    final (w, h) = _dimensionsFor(longEdge);
                    return l10n.exportResolutionValue(longEdge, w, h);
                  }()),
                  selected: currentLongEdge == longEdge,
                  onSelected: (_) {
                    final (w, h) = _dimensionsFor(longEdge);
                    _update(_copy(settings, width: w, height: h));
                  },
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(l10n.exportFps, style: theme.textTheme.labelMedium),
          const SizedBox(height: AppSpacing.xxs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xxs,
            children: [
              for (final fps in exportFpsOptions)
                ChoiceChip(
                  key: ValueKey('exportFps-$fps'),
                  label: Text(l10n.exportFpsValue(fps)),
                  selected: settings.fps == fps,
                  onSelected: (_) => _update(_copy(settings, fps: fps, bitrateKbps: settings.videoBitrateKbps)),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(l10n.exportFormat, style: theme.textTheme.labelMedium),
          const SizedBox(height: AppSpacing.xxs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xxs,
            children: [
              for (final format in const [('h264', ExportContainer.mp4, VideoCodec.h264, AudioCodec.aac), ('hevc', ExportContainer.mp4, VideoCodec.hevc, AudioCodec.aac), ('vp9', ExportContainer.webm, VideoCodec.vp9, AudioCodec.opus)])
                ChoiceChip(
                  key: ValueKey('exportFormat-${format.$1}'),
                  label: Text(switch (format.$1) {
                    'hevc' => l10n.exportFormatHevc,
                    'vp9' => l10n.exportFormatVp9,
                    _ => l10n.exportFormatH264,
                  }),
                  selected: currentFormat == format.$1,
                  onSelected: (_) => _update(_copy(settings, container: format.$2, videoCodec: format.$3, audioCodec: format.$4)),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(l10n.exportQuality, style: theme.textTheme.labelMedium),
          const SizedBox(height: AppSpacing.xxs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xxs,
            children: [
              for (final quality in ExportQuality.values)
                ChoiceChip(
                  key: ValueKey('exportQuality-${quality.name}'),
                  label: Text(switch (quality) {
                    ExportQuality.draft => l10n.exportQualityDraft,
                    ExportQuality.standard => l10n.exportQualityStandard,
                    ExportQuality.high => l10n.exportQualityHigh,
                    ExportQuality.maximum => l10n.exportQualityMaximum,
                  }),
                  selected: settings.quality == quality,
                  onSelected: (_) => _update(_copy(settings, quality: quality)),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(l10n.exportBitrate, style: theme.textTheme.labelMedium),
          const SizedBox(height: AppSpacing.xxs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xxs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ChoiceChip(
                key: const ValueKey('exportBitrateAuto'),
                label: Text(l10n.exportBitrateAuto),
                selected: bitrateAuto,
                onSelected: (_) => _update(_copy(settings, bitrateKbps: null, clearBitrate: true)),
              ),
              ChoiceChip(
                key: const ValueKey('exportBitrateManual'),
                label: Text(l10n.exportBitrateValue(settings.videoBitrateKbps ?? autoVideoBitrateKbps(settings))),
                selected: !bitrateAuto,
                onSelected: (_) => _update(_copy(settings, bitrateKbps: settings.videoBitrateKbps ?? autoVideoBitrateKbps(settings))),
              ),
            ],
          ),
          if (!bitrateAuto)
            Row(
              children: [
                Expanded(
                  child: Slider(
                    key: const ValueKey('exportBitrateSlider'),
                    value: (settings.videoBitrateKbps ?? 8000).clamp(1000, 60000).toDouble(),
                    min: 1000,
                    max: 60000,
                    divisions: 59,
                    label: l10n.exportBitrateValue(settings.videoBitrateKbps ?? 8000),
                    onChanged: (v) => _update(_copy(settings, bitrateKbps: (v / 1000).round() * 1000)),
                  ),
                ),
                Text(l10n.exportBitrateValue(settings.videoBitrateKbps ?? 8000), style: theme.textTheme.labelSmall),
              ],
            ),
          Row(
            children: [
              Expanded(child: Text(l10n.exportIncludeAudio, style: theme.textTheme.labelMedium)),
              Switch(
                key: const ValueKey('exportIncludeAudio'),
                value: settings.includeAudio,
                onChanged: (v) => _update(_copy(settings, includeAudio: v)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _estimateCard(BuildContext context, AppLocalizations l10n, Project project, ExportSettings settings) {
    final theme = Theme.of(context);
    final duration = timelineDurationMs(project);
    final estimate = settings.includeAudio
        ? estimateExportSizeBytes(settings, duration)
        : (estimateExportSizeBytes(settings, duration) * 0.985).round();
    final support = exportSupportFor(settings);
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceHigh,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.outlineSoft),
      ),
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(l10n.exportDuration, style: theme.textTheme.labelMedium)),
              Text(formatEditorTime(duration), key: const ValueKey('exportDurationValue'), style: theme.textTheme.labelLarge),
            ],
          ),
          const SizedBox(height: AppSpacing.xxs),
          Row(
            children: [
              Expanded(child: Text(l10n.exportEstimate, style: theme.textTheme.labelMedium)),
              Text(formatBytes(estimate), key: const ValueKey('exportEstimateValue'), style: theme.textTheme.labelLarge),
            ],
          ),
          if (!support.supported || validateExportSettings(settings).isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(l10n.exportInvalidSettings, key: const ValueKey('exportInvalidMessage'), style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
          ],
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Job card
// -----------------------------------------------------------------------------

class _JobCard extends StatelessWidget {
  const _JobCard({required this.record, required this.manager});

  final ExportJobRecord record;
  final ExportJobManager manager;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final record_ = record;
    final statusText = switch (record_.status) {
      ExportJobStatus.queued => l10n.exportStatusQueued,
      ExportJobStatus.running => l10n.exportStatusRunning,
      ExportJobStatus.completed => l10n.exportStatusCompleted,
      ExportJobStatus.cancelled => l10n.exportStatusCancelled,
      ExportJobStatus.failed => l10n.exportStatusFailed,
      ExportJobStatus.interrupted => l10n.exportStatusInterrupted,
    };
    final statusColor = switch (record_.status) {
      ExportJobStatus.completed => AppColors.success,
      ExportJobStatus.failed || ExportJobStatus.interrupted => AppColors.error,
      _ => AppColors.textSecondary,
    };
    final percent = (record_.progress.clamp(0.0, 1.0) * 100).round();
    final hasFile = record_.status == ExportJobStatus.completed && manager.outputExists(record_);
    final message = switch (record_.status) {
      ExportJobStatus.cancelled => l10n.exportCancelledMessage,
      ExportJobStatus.failed => record_.message ?? l10n.exportFailedMessage,
      ExportJobStatus.interrupted => record_.message ?? l10n.exportAppClosedNote,
      _ => record_.message,
    };

    return Container(
      key: ValueKey('exportJob-${record_.id}'),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.outlineSoft),
      ),
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${record_.width}×${record_.height} · ${record_.fps} fps · ${formatEditorTime(record_.durationMs)}',
                  style: theme.textTheme.labelLarge,
                ),
              ),
              Text(statusText, key: ValueKey('exportJobStatus-${record_.id}'), style: theme.textTheme.labelMedium?.copyWith(color: statusColor)),
            ],
          ),
          if (record_.isActive) ...[
            const SizedBox(height: AppSpacing.xs),
            LinearProgressIndicator(
              key: ValueKey('exportJobProgress-${record_.id}'),
              value: record_.progress > 0 ? record_.progress.clamp(0.0, 1.0).toDouble() : null,
            ),
            const SizedBox(height: AppSpacing.xxs),
            Text(
              record_.progress > 0
                  ? l10n.exportProgressDetail(percent, record_.currentFrame, record_.totalFrames)
                  : l10n.exportPreparing,
              key: ValueKey('exportJobDetail-${record_.id}'),
              style: theme.textTheme.bodySmall,
            ),
            if (record_.etaMs != null)
              Text(
                l10n.exportRemaining(formatEditorTime(record_.etaMs!)),
                key: ValueKey('exportJobEta-${record_.id}'),
                style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textTertiary),
              ),
            const SizedBox(height: AppSpacing.xs),
            OutlinedButton.icon(
              key: ValueKey('exportCancel-${record_.id}'),
              onPressed: () => manager.cancel(record_.id),
              icon: const Icon(Symbols.cancel_rounded, size: 18),
              label: Text(l10n.exportCancel),
            ),
          ],
          if (record_.status == ExportJobStatus.completed) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(l10n.exportSavedTo, style: theme.textTheme.labelMedium),
            SelectableText(
              record_.outputPath,
              key: ValueKey('exportJobPath-${record_.id}'),
              style: theme.textTheme.bodySmall,
            ),
            if (record_.sizeBytes != null)
              Text(
                formatBytes(record_.sizeBytes!),
                key: ValueKey('exportJobSize-${record_.id}'),
                style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textTertiary),
              ),
            if (hasFile) ...[
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      key: ValueKey('exportPlay-${record_.id}'),
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => _PlaybackDialog(path: record_.outputPath, title: l10n.exportPlaybackTitle),
                      ),
                      icon: const Icon(Symbols.play_arrow_rounded, size: 20),
                      label: Text(l10n.exportPlay),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: ValueKey('exportShare-${record_.id}'),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: record_.outputPath));
                        if (context.mounted) showAppSnackBar(context, l10n.exportShareCopied);
                      },
                      icon: const Icon(Symbols.ios_share_rounded, size: 18),
                      label: Text(l10n.exportShare),
                    ),
                  ),
                ],
              ),
            ],
          ],
          if (message != null && message.isNotEmpty && record_.status != ExportJobStatus.completed) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(message, key: ValueKey('exportJobMessage-${record_.id}'), style: theme.textTheme.bodySmall?.copyWith(color: statusColor)),
          ],
        ],
      ),
    );
  }
}

/// Plays a finished export file in-app with `video_player`.
class _PlaybackDialog extends StatefulWidget {
  const _PlaybackDialog({required this.path, required this.title});

  final String path;
  final String title;

  @override
  State<_PlaybackDialog> createState() => _PlaybackDialogState();
}

class _PlaybackDialogState extends State<_PlaybackDialog> {
  VideoPlayerController? _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final file = File(widget.path);
    if (!file.existsSync()) {
      setState(() => _error = 'missing');
      return;
    }
    final controller = VideoPlayerController.file(file);
    try {
      await controller.initialize();
      await controller.setLooping(true);
      await controller.play();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() => _controller = controller);
    } catch (_) {
      await controller.dispose();
      if (!mounted) return;
      setState(() => _error = 'unplayable');
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final controller = _controller;
    return Dialog(
      insetPadding: const EdgeInsets.all(AppSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(widget.title, style: Theme.of(context).textTheme.titleMedium)),
                IconButton(
                  key: const ValueKey('exportPlaybackClose'),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Symbols.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            if (controller != null && controller.value.isInitialized)
              AspectRatio(
                aspectRatio: controller.value.aspectRatio <= 0 ? 16 / 9 : controller.value.aspectRatio,
                child: VideoPlayer(controller),
              )
            else if (_error != null)
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Text(l10n.exportFailedMessage, textAlign: TextAlign.center),
              )
            else
              const SizedBox(height: 160, child: Center(child: CircularProgressIndicator())),
          ],
        ),
      ),
    );
  }
}
