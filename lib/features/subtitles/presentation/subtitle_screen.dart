import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/bootstrap.dart';
import 'package:zeron_ai_video_studio/core/platform/desktop_support.dart';
import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/engines/subtitle_engine.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/silence_cut_commands.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/speech_silence_analysis.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_time_format.dart';
import 'package:zeron_ai_video_studio/features/subtitles/presentation/transcript_view.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/speech_to_text_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/engines/translation_engine.dart';
import 'package:zeron_ai_video_studio/features/subtitles/presentation/subtitle_controller.dart';
import 'package:zeron_ai_video_studio/features/subtitles/presentation/subtitle_overlay.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// Colour swatches offered for subtitle colours (hex `#AARRGGBB`).
const List<(String, String)> kSubtitleSwatches = [
  ('white', '#FFFFFFFF'),
  ('yellow', '#FFFFD400'),
  ('black', '#FF000000'),
  ('red', '#FFFF4D4D'),
  ('cyan', '#FF4DD9FF'),
  ('green', '#FF6BE36B'),
  ('orange', '#FFFF9F40'),
  ('pink', '#FFFF6BC8'),
];

/// Subtitle editor: cue list, re-timing, split and merge (snapped to words),
/// style presets and style values, SRT/VTT import and export, burn-in switch,
/// local Whisper transcription and the offline translation status.
class SubtitleScreen extends StatefulWidget {
  const SubtitleScreen({super.key, required this.projectId, this.autosaveDebounce = const Duration(milliseconds: 700)});

  final String projectId;
  final Duration autosaveDebounce;

  @override
  State<SubtitleScreen> createState() => _SubtitleScreenState();
}

class _SubtitleScreenState extends State<SubtitleScreen> {
  SubtitleController? _controller;
  String? _localMessage;
  String? _localError;
  String? _selectedMediaId;
  final TextEditingController _languageController = TextEditingController();
  List<SpeechMarker> _speechMarkers = const [];
  final Set<String> _acceptedMarkerIds = <String>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final deps = context.read<AppDependencies>();
    final controller = SubtitleController(
      projectId: widget.projectId,
      repository: context.read<ProjectRepository>(),
      storage: context.read<StorageManager>(),
      engine: context.read<SubtitleEngine>(),
      speechEngine: context.read<SpeechToTextEngine>(),
      translationEngine: context.read<TranslationEngine>(),
      transcription: deps.transcriptionService,
      autosaveDebounce: widget.autosaveDebounce,
    );
    _controller = controller;
    controller.load();
  }

  @override
  void dispose() {
    _languageController.dispose();
    final controller = _controller;
    if (controller != null) {
      controller.flushEdits();
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _leave() async {
    await _controller?.flushEdits();
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.project(widget.projectId));
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _importFile(AppLocalizations l10n, {required bool vtt}) async {
    final controller = _controller;
    if (controller == null) return;
    final ext = vtt ? 'vtt' : 'srt';
    try {
      final files = await FilePicker.pickFiles(
        dialogTitle: vtt ? l10n.subtitleImportVtt : l10n.subtitleImportSrt,
        type: FileType.custom,
        allowedExtensions: [ext],
      );
      final file = files.isEmpty ? null : files.first;
      if (file == null) return;
      final path = file.path;
      if (path == null) {
        _snack(l10n.subtitleImportFailed);
        return;
      }
      final content = utf8.decode(await File(path).readAsBytes(), allowMalformed: true);
      final format = vtt || content.trimLeft().startsWith('WEBVTT') ? SubtitleFormat.vtt : SubtitleFormat.srt;
      final ok = controller.importText(content, format);
      if (!mounted) return;
      setState(() => _localError = ok ? null : (controller.actionError ?? l10n.subtitleImportFailed));
      if (ok) {
        _localMessage = l10n.subtitleImportDone(controller.cues.length);
        _snack(_localMessage!);
      }
    } catch (_) {
      if (mounted) _snack(l10n.subtitleImportFailed);
    }
  }

  Future<void> _exportFile(AppLocalizations l10n, {required bool vtt}) async {
    final controller = _controller;
    if (controller == null) return;
    final ext = vtt ? 'vtt' : 'srt';
    final text = controller.exportText(vtt ? SubtitleFormat.vtt : SubtitleFormat.srt);
    if (text.trim().isEmpty) {
      _snack(l10n.subtitleEmpty);
      return;
    }
    try {
      final base = (controller.project?.name ?? 'subtitles').trim().replaceAll(RegExp(r'[^\w\s-]'), '').trim();
      final name = '${base.isEmpty ? 'subtitles' : base}.$ext';
      if (Platform.isWindows || desktopUiOverride) {
        // Windows: ask for the path with the native dialog, then write.
        final Uri? saved = await FilePicker.saveFile(
          dialogTitle: vtt ? l10n.subtitleExportVtt : l10n.subtitleExportSrt,
          fileName: name,
          bytes: utf8.encode(text),
        );
        if (saved == null) return;
      } else {
        final saved = await FilePicker.saveFile(
          dialogTitle: vtt ? l10n.subtitleExportVtt : l10n.subtitleExportSrt,
          fileName: name,
          bytes: utf8.encode(text),
        );
        if (saved == null) return;
      }
      if (!mounted) return;
      setState(() => _localError = null);
      _snack(l10n.subtitleExportDone);
    } catch (_) {
      if (mounted) _snack(l10n.subtitleExportFailed);
    }
  }

  String _mediaLabel(MediaSource media) => media.name;

  void _analyzeSpeech() {
    final controller = _controller;
    if (controller == null) return;
    final words = <SpeechWord>[];
    for (final cue in controller.cues) {
      if (cue.words.isNotEmpty) {
        words.addAll(cue.words.map((w) => SpeechWord(text: w.text, startMs: w.startMs, endMs: w.endMs)));
      } else if (cue.text.trim().isNotEmpty) {
        words.add(SpeechWord(text: cue.text, startMs: cue.startMs, endMs: cue.endMs));
      }
    }
    final markers = const SpeechSilenceAnalyzer().analyze(words);
    setState(() {
      _speechMarkers = markers;
      _acceptedMarkerIds.clear();
    });
  }

  void _toggleMarker(String id, bool accepted) {
    setState(() {
      if (accepted) {
        _acceptedMarkerIds.add(id);
      } else {
        _acceptedMarkerIds.remove(id);
      }
    });
  }

  void _applyAcceptedMarkers() {
    final controller = _controller;
    if (controller == null) return;
    final accepted = _speechMarkers.where((m) => _acceptedMarkerIds.contains(m.id)).toList();
    if (accepted.any((m) => m.kind == SpeechMarkerKind.filler)) {
      controller.execute(const CutFillerCuesCommand());
    }
    if (accepted.any((m) => m.kind == SpeechMarkerKind.repeat)) {
      controller.execute(const RemoveRepeatCuesCommand());
    }
    if (accepted.any((m) => m.kind == SpeechMarkerKind.silence)) {
      controller.execute(const CutSilenceCuesCommand());
    }
  }

  Future<void> _showCueActions(SubtitleCue cue) async {
    final controller = _controller;
    if (controller == null) return;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(cue.text),
        children: [
          SimpleDialogOption(
            key: const ValueKey('transcriptCut'),
            onPressed: () => Navigator.pop(ctx, 'cut'),
            child: Text('Cut'),
          ),
          SimpleDialogOption(
            key: const ValueKey('transcriptMute'),
            onPressed: () => Navigator.pop(ctx, 'mute'),
            child: Text('Mute'),
          ),
          SimpleDialogOption(
            key: const ValueKey('transcriptMove'),
            onPressed: () => Navigator.pop(ctx, 'move'),
            child: Text('Move'),
          ),
        ],
      ),
    );
    if (action == 'cut') {
      controller.deleteCue(cue.id);
    } else if (action == 'mute') {
      controller.updateCueText(cue.id, '');
    } else if (action == 'move') {
      final duration = cue.endMs - cue.startMs;
      controller.updateCueTiming(cue.id, startMs: controller.playheadMs, endMs: controller.playheadMs + duration);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final controller = _controller;
    if (controller == null) {
      return Scaffold(appBar: AppBar(title: Text(l10n.subtitleTitle)), body: const Center(child: CircularProgressIndicator()));
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final project = controller.project;
        final theme = Theme.of(context);
        return Scaffold(
          key: const ValueKey('subtitleScreen'),
          appBar: AppBar(
            leading: BackButton(onPressed: _leave),
            title: Text(l10n.subtitleTitle),
            actions: [
              IconButton(
                key: const ValueKey('subtitleUndo'),
                tooltip: l10n.subtitleUndo,
                onPressed: controller.canUndo ? controller.undo : null,
                icon: const Icon(Symbols.undo_rounded),
              ),
              IconButton(
                key: const ValueKey('subtitleRedo'),
                tooltip: l10n.subtitleRedo,
                onPressed: controller.canRedo ? controller.redo : null,
                icon: const Icon(Symbols.redo_rounded),
              ),
              const SizedBox(width: AppSpacing.xxs),
            ],
          ),
          body: controller.isLoading && project == null
              ? const Center(child: CircularProgressIndicator())
              : project == null || controller.loadFailed
                  ? Center(child: Padding(padding: const EdgeInsets.all(AppSpacing.lg), child: Text(l10n.subtitleEmpty, textAlign: TextAlign.center)))
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xxl),
                      children: [
                        _previewCard(context, l10n, controller, project),
                        const SizedBox(height: AppSpacing.sm),
                        _toolbarCard(context, l10n, controller, project),
                        const SizedBox(height: AppSpacing.sm),
                        _cueList(context, l10n, controller),
                        const SizedBox(height: AppSpacing.sm),
                        _transcriptCard(context, l10n, controller),
                        const SizedBox(height: AppSpacing.sm),
                        _speechMarkersCard(context, l10n, controller),
                        const SizedBox(height: AppSpacing.sm),
                        _styleCard(context, l10n, controller, theme),
                        const SizedBox(height: AppSpacing.sm),
                        _speechCard(context, l10n, controller, project),
                        const SizedBox(height: AppSpacing.sm),
                        _translationCard(context, l10n, controller),
                      ],
                    ),
        );
      },
    );
  }

  Widget _card({required Widget child, Key? key}) {
    return Card(
      key: key,
      margin: EdgeInsets.zero,
      color: AppColors.surface,
      child: Padding(padding: const EdgeInsets.all(AppSpacing.md), child: child),
    );
  }

  Widget _previewCard(BuildContext context, AppLocalizations l10n, SubtitleController controller, Project project) {
    final cue = controller.selectedCue ?? (controller.cues.isEmpty ? null : controller.cues.first);
    final style = cue == null ? controller.style : resolveSubtitleStyle(project, cue.styleId);
    final direction = cue == null ? TextDirection.ltr : textDirectionFor(cue.text);
    return _card(
      key: const ValueKey('subtitlePreviewCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.subtitleTitle, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Container(
              key: const ValueKey('subtitlePreview'),
              decoration: BoxDecoration(
                color: const Color(0xFF10131A),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.outlineSoft),
              ),
              clipBehavior: Clip.antiAlias,
              child: cue == null || cue.text.trim().isEmpty
                  ? Center(
                      child: Text(
                        l10n.subtitleEmpty,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.textTertiary),
                      ),
                    )
                  : Directionality(
                      textDirection: direction,
                      child: SubtitleOverlay(
                        key: const ValueKey('subtitlePreviewOverlay'),
                        text: cue.text,
                        style: style,
                        words: [for (final w in cue.words) SubtitleWord(text: w.text, startMs: w.startMs, endMs: w.endMs)],
                        timeMs: controller.playheadMs,
                      ),
                    ),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            l10n.subtitlePlayhead,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppColors.textTertiary),
          ),
          Row(
            children: [
              Expanded(
                child: Slider(
                  key: const ValueKey('subtitlePlayhead'),
                  value: controller.playheadMs.clamp(0, controller.timelineEndMs < 1 ? 1 : controller.timelineEndMs).toDouble(),
                  max: controller.timelineEndMs < 1 ? 1 : controller.timelineEndMs.toDouble(),
                  onChanged: (value) => controller.setPlayhead(value.round()),
                ),
              ),
              Text(formatSubtitleTime(controller.playheadMs), style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
        ],
      ),
    );
  }

  Widget _toolbarCard(BuildContext context, AppLocalizations l10n, SubtitleController controller, Project project) {
    final error = _localError ?? controller.actionError;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                key: const ValueKey('subtitleAddCue'),
                onPressed: controller.addCue,
                icon: const Icon(Symbols.add_rounded, size: 18),
                label: Text(l10n.subtitleAddCue),
              ),
              OutlinedButton.icon(
                key: const ValueKey('subtitleImportSrt'),
                onPressed: () => _importFile(l10n, vtt: false),
                icon: const Icon(Symbols.file_open_rounded, size: 18),
                label: Text(l10n.subtitleImportSrt),
              ),
              OutlinedButton.icon(
                key: const ValueKey('subtitleImportVtt'),
                onPressed: () => _importFile(l10n, vtt: true),
                icon: const Icon(Symbols.file_open_rounded, size: 18),
                label: Text(l10n.subtitleImportVtt),
              ),
              OutlinedButton.icon(
                key: const ValueKey('subtitleExportSrt'),
                onPressed: () => _exportFile(l10n, vtt: false),
                icon: const Icon(Symbols.save_rounded, size: 18),
                label: Text(l10n.subtitleExportSrt),
              ),
              OutlinedButton.icon(
                key: const ValueKey('subtitleExportVtt'),
                onPressed: () => _exportFile(l10n, vtt: true),
                icon: const Icon(Symbols.save_rounded, size: 18),
                label: Text(l10n.subtitleExportVtt),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.subtitleBurnIn,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              Switch(
                key: const ValueKey('subtitleBurnIn'),
                value: controller.burnIn,
                onChanged: controller.setBurnIn,
              ),
            ],
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                error,
                key: const ValueKey('subtitleError'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.error),
              ),
            ),
          if (_localMessage != null && error == null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                _localMessage!,
                key: const ValueKey('subtitleMessage'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.success),
              ),
            ),
        ],
      ),
    );
  }

  Widget _cueList(BuildContext context, AppLocalizations l10n, SubtitleController controller) {
    final cues = controller.cues;
    if (cues.isEmpty) {
      return _card(
        key: const ValueKey('subtitleCueListEmpty'),
        child: Text(l10n.subtitleEmpty, style: Theme.of(context).textTheme.bodySmall),
      );
    }
    final theme = Theme.of(context);
    return Column(
      key: const ValueKey('subtitleCueList'),
      children: [
        for (var i = 0; i < cues.length; i++) ...[
          _cueTile(context, l10n, controller, cues, i, theme),
          if (i < cues.length - 1) const SizedBox(height: AppSpacing.xs),
        ],
      ],
    );
  }

  Widget _cueTile(
    BuildContext context,
    AppLocalizations l10n,
    SubtitleController controller,
    List<SubtitleCue> cues,
    int index,
    ThemeData theme,
  ) {
    final cue = cues[index];
    final selected = controller.selectedCueId == cue.id;
    final playhead = controller.playheadMs;
    final canSplit = playhead > cue.startMs && playhead < cue.endMs && cue.text.trim().isNotEmpty;
    final canMerge = index + 1 < cues.length;
    final direction = textDirectionFor(cue.text);
    return Card(
      key: ValueKey('subtitleCue-${cue.id}'),
      margin: EdgeInsets.zero,
      color: selected ? AppColors.surfaceHigh : AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: selected ? theme.colorScheme.primary : AppColors.outlineSoft),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('#${index + 1}', style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary)),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 112,
                        child: TextFormField(
                          key: ValueKey('subtitleStart-${cue.id}'),
                          initialValue: formatSubtitleTime(cue.startMs),
                          style: theme.textTheme.bodySmall,
                          decoration: InputDecoration(labelText: l10n.subtitleStart, isDense: true),
                          onFieldSubmitted: (value) => _commitTiming(l10n, controller, cue, startText: value),
                        ),
                      ),
                      SizedBox(
                        width: 112,
                        child: TextFormField(
                          key: ValueKey('subtitleEnd-${cue.id}'),
                          initialValue: formatSubtitleTime(cue.endMs),
                          style: theme.textTheme.bodySmall,
                          decoration: InputDecoration(labelText: l10n.subtitleEnd, isDense: true),
                          onFieldSubmitted: (value) => _commitTiming(l10n, controller, cue, endText: value),
                        ),
                      ),
                      Text(formatSubtitleTime(cue.endMs - cue.startMs), style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Directionality(
              textDirection: direction,
              child: TextFormField(
                key: ValueKey('subtitleCueText-${cue.id}'),
                initialValue: cue.text,
                maxLines: null,
                textDirection: direction,
                decoration: InputDecoration(labelText: l10n.subtitleCueText, isDense: true),
                onTap: () => controller.selectCue(cue.id),
                onChanged: (value) {
                  if (controller.selectedCueId != cue.id) controller.selectCue(cue.id);
                  controller.updateCueText(cue.id, value);
                },
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Row(
              children: [
                TextButton.icon(
                  key: ValueKey('subtitleSplit-${cue.id}'),
                  onPressed: canSplit ? () => controller.splitCueAtPlayhead(cue.id) : null,
                  icon: const Icon(Symbols.content_cut_rounded, size: 16),
                  label: Text(l10n.subtitleSplit),
                ),
                TextButton.icon(
                  key: ValueKey('subtitleMerge-${cue.id}'),
                  onPressed: canMerge ? () => controller.mergeCueWithNext(cue.id) : null,
                  icon: const Icon(Symbols.merge_rounded, size: 16),
                  label: Text(l10n.subtitleMergeNext),
                ),
                const Spacer(),
                if (cue.words.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.xs),
                    child: Tooltip(
                      message: '${cue.words.length} words',
                      child: const Icon(Symbols.graphic_eq_rounded, size: 16, color: AppColors.textTertiary),
                    ),
                  ),
                IconButton(
                  key: ValueKey('subtitleDelete-${cue.id}'),
                  tooltip: l10n.subtitleDelete,
                  onPressed: () => controller.deleteCue(cue.id),
                  icon: const Icon(Symbols.delete_rounded, size: 18),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _commitTiming(AppLocalizations l10n, SubtitleController controller, SubtitleCue cue, {String? startText, String? endText}) {
    int? start;
    int? end;
    if (startText != null) {
      start = parseSubtitleTime(startText);
      if (start == null) {
        _snack(l10n.subtitleTimingInvalid);
        setState(() => _localError = l10n.subtitleTimingInvalid);
        return;
      }
    }
    if (endText != null) {
      end = parseSubtitleTime(endText);
      if (end == null) {
        _snack(l10n.subtitleTimingInvalid);
        setState(() => _localError = l10n.subtitleTimingInvalid);
        return;
      }
    }
    setState(() => _localError = null);
    controller.updateCueTiming(cue.id, startMs: start, endMs: end);
  }

  Widget _transcriptCard(BuildContext context, AppLocalizations l10n, SubtitleController controller) {
    if (controller.cues.isEmpty) {
      return const SizedBox.shrink();
    }
    return _card(
      key: const ValueKey('subtitleTranscriptCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.subtitleTitle, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          SizedBox(
            height: 200,
            child: TranscriptView(
              cues: controller.cues,
              playheadMs: controller.playheadMs,
              onCueTap: _showCueActions,
            ),
          ),
        ],
      ),
    );
  }

  Widget _speechMarkersCard(BuildContext context, AppLocalizations l10n, SubtitleController controller) {
    return _card(
      key: const ValueKey('subtitleMarkersCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Speech markers', style: Theme.of(context).textTheme.titleSmall)),
              FilledButton.tonal(
                key: const ValueKey('subtitleAnalyzeSpeech'),
                onPressed: _analyzeSpeech,
                child: const Text('Analyze'),
              ),
              const SizedBox(width: AppSpacing.xs),
              FilledButton(
                key: const ValueKey('subtitleApplyMarkers'),
                onPressed: _acceptedMarkerIds.isEmpty ? null : _applyAcceptedMarkers,
                child: const Text('Apply cuts'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          if (_speechMarkers.isEmpty)
            Text('No markers yet.', style: Theme.of(context).textTheme.bodySmall),
          for (final marker in _speechMarkers)
            CheckboxListTile(
              key: ValueKey('marker-${marker.id}'),
              value: _acceptedMarkerIds.contains(marker.id),
              onChanged: (v) => _toggleMarker(marker.id, v ?? false),
              title: Text('${marker.kind.name}: ${marker.label}'),
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
            ),
        ],
      ),
    );
  }

  Widget _styleCard(BuildContext context, AppLocalizations l10n, SubtitleController controller, ThemeData theme) {
    final style = controller.style;
    return _card(
      key: const ValueKey('subtitleStyleCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.subtitleStyle, style: theme.textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final preset in SubtitleStylePresets.all)
                ChoiceChip(
                  key: ValueKey('subtitlePreset-${preset.id}'),
                  selected: controller.styleId == preset.id,
                  onSelected: (_) => controller.applyPreset(preset.id),
                  label: Text(_presetName(l10n, preset)),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              SizedBox(width: 96, child: Text(l10n.subtitleFontSize, style: theme.textTheme.bodySmall)),
              Expanded(
                child: Slider(
                  key: const ValueKey('subtitleFontSize'),
                  value: style.fontSize.clamp(10.0, 80.0),
                  min: 10,
                  max: 80,
                  divisions: 70,
                  label: style.fontSize.round().toString(),
                  onChanged: (value) => controller.updateStyle(style.copyWith(fontSize: value.roundToDouble())),
                ),
              ),
              Text('${style.fontSize.round()}', style: theme.textTheme.labelSmall),
            ],
          ),
          Row(
            children: [
              SizedBox(width: 96, child: Text(l10n.subtitleOutline, style: theme.textTheme.bodySmall)),
              Expanded(
                child: Slider(
                  key: const ValueKey('subtitleOutline'),
                  value: style.outlineWidth.clamp(0.0, 10.0),
                  min: 0,
                  max: 10,
                  divisions: 20,
                  label: style.outlineWidth.toStringAsFixed(1),
                  onChanged: (value) => controller.updateStyle(style.copyWith(outlineWidth: value)),
                ),
              ),
            ],
          ),
          Row(
            children: [
              SizedBox(width: 96, child: Text(l10n.subtitleShadow, style: theme.textTheme.bodySmall)),
              Expanded(
                child: Slider(
                  key: const ValueKey('subtitleShadow'),
                  value: style.shadow.clamp(0.0, 10.0),
                  min: 0,
                  max: 10,
                  divisions: 20,
                  label: style.shadow.toStringAsFixed(1),
                  onChanged: (value) => controller.updateStyle(style.copyWith(shadow: value)),
                ),
              ),
            ],
          ),
          _swatchRow(l10n.subtitleTextColor, style.color, 'subtitleColor', (hex) => controller.updateStyle(style.copyWith(color: hex)), theme),
          _swatchRow(l10n.subtitleKaraokeColor, style.karaokeHighlightColor, 'subtitleKaraokeColor', (hex) => controller.updateStyle(style.copyWith(karaokeHighlightColor: hex)), theme),
          Row(
            children: [
              Expanded(child: Text(l10n.subtitleBackgroundBox, style: theme.textTheme.bodySmall)),
              Switch(
                key: const ValueKey('subtitleBackgroundBox'),
                value: style.backgroundBox,
                onChanged: (value) => controller.updateStyle(style.copyWith(backgroundBox: value)),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(child: Text(l10n.subtitleKaraoke, style: theme.textTheme.bodySmall)),
              Switch(
                key: const ValueKey('subtitleKaraoke'),
                value: style.karaoke,
                onChanged: (value) => controller.updateStyle(style.copyWith(karaoke: value)),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(l10n.subtitlePosition, style: theme.textTheme.bodySmall),
              DropdownButton<SubtitlePosition>(
                key: const ValueKey('subtitlePosition'),
                value: style.position,
                onChanged: (value) {
                  if (value != null) controller.updateStyle(style.copyWith(position: value));
                },
                items: [
                  DropdownMenuItem(value: SubtitlePosition.top, child: Text(l10n.subtitlePositionTop)),
                  DropdownMenuItem(value: SubtitlePosition.center, child: Text(l10n.subtitlePositionCenter)),
                  DropdownMenuItem(value: SubtitlePosition.bottom, child: Text(l10n.subtitlePositionBottom)),
                ],
              ),
              Text(l10n.subtitleAlignment, style: theme.textTheme.bodySmall),
              SegmentedButton<SubtitleAlignment>(
                key: const ValueKey('subtitleAlignment'),
                segments: [
                  ButtonSegment(value: SubtitleAlignment.left, label: Text(l10n.subtitleAlignLeft)),
                  ButtonSegment(value: SubtitleAlignment.center, label: Text(l10n.subtitleAlignCenter)),
                  ButtonSegment(value: SubtitleAlignment.right, label: Text(l10n.subtitleAlignRight)),
                ],
                selected: {style.alignment},
                showSelectedIcon: false,
                onSelectionChanged: (selection) {
                  if (selection.isNotEmpty) controller.updateStyle(style.copyWith(alignment: selection.first));
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _presetName(AppLocalizations l10n, SubtitleStylePreset preset) => switch (preset.id) {
    'boxed' => l10n.subtitlePresetBoxed,
    'karaoke' => l10n.subtitlePresetKaraoke,
    _ => l10n.subtitlePresetStandard,
  };

  Widget _swatchRow(String label, String selectedHex, String keyPrefix, void Function(String hex) onChanged, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(width: 96, child: Text(label, style: theme.textTheme.bodySmall)),
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (name, hex) in kSubtitleSwatches)
                  GestureDetector(
                    key: ValueKey('$keyPrefix-$name'),
                    onTap: () => onChanged(hex),
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: Color(int.parse(hex.substring(1), radix: 16)),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selectedHex.toUpperCase() == hex ? theme.colorScheme.primary : AppColors.outlineSoft,
                          width: selectedHex.toUpperCase() == hex ? 3 : 1,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _speechCard(BuildContext context, AppLocalizations l10n, SubtitleController controller, Project project) {
    final theme = Theme.of(context);
    final status = controller.speechStatus;
    final media = controller.transcribableMedia;
    final selectedMediaId = media.any((m) => m.id == _selectedMediaId) ? _selectedMediaId : (media.isEmpty ? null : media.first.id);
    final ready = status?.ready ?? false;
    String? errorText;
    final code = controller.transcribeError;
    if (code != null) {
      errorText = switch (code) {
        'stt_unavailable' => l10n.subtitleSpeechMissingBinary,
        'no_speech' => l10n.subtitleSpeechNoSpeech,
        'media_not_found' => l10n.subtitleSpeechNoMedia,
        _ => l10n.subtitleSpeechFailed,
      };
    }
    return _card(
      key: const ValueKey('subtitleSpeechCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.subtitleSpeechTitle, style: theme.textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          if (status == null && controller.checkingSpeech)
            const LinearProgressIndicator()
          else if (status != null) ...[
            Text(
              switch (status.state) {
                SpeechEngineState.ready => l10n.subtitleSpeechReady,
                SpeechEngineState.missingBinary => l10n.subtitleSpeechMissingBinary,
                SpeechEngineState.missingModel => l10n.subtitleSpeechMissingModel,
              },
              key: const ValueKey('subtitleEngineStatus'),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            SelectableText(
              l10n.subtitleSpeechPaths(status.binaryPath, status.modelPath),
              style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary),
            ),
            if (status.state == SpeechEngineState.missingModel) ...[
              const SizedBox(height: AppSpacing.xs),
              FilledButton.tonalIcon(
                key: const ValueKey('subtitleDownloadModel'),
                onPressed: controller.downloadingModel ? null : controller.downloadModel,
                icon: const Icon(Symbols.download_rounded, size: 18),
                label: Text(l10n.subtitleSpeechDownloadModel),
              ),
            ],
            const SizedBox(height: AppSpacing.xs),
            Text(
              l10n.subtitleSpeechLimits,
              key: const ValueKey('subtitleSpeechLimits'),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppColors.textTertiary),
            ),
            if (controller.downloadingModel) ...[
              const SizedBox(height: AppSpacing.xs),
              LinearProgressIndicator(value: controller.downloadPercent / 100),
              Text(l10n.subtitleSpeechDownloading(controller.downloadPercent), style: theme.textTheme.labelSmall),
            ],
            if (controller.downloadError != null)
              Text(
                l10n.subtitleSpeechDownloadFailed,
                key: const ValueKey('subtitleDownloadError'),
                style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error),
              ),
          ],
          const SizedBox(height: AppSpacing.sm),
          if (media.isEmpty)
            Text(l10n.subtitleSpeechNoMedia, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textTertiary))
          else ...[
            Text(l10n.subtitleSpeechMedia, style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary)),
            DropdownButton<String>(
              key: const ValueKey('subtitleMedia'),
              value: selectedMediaId,
              isExpanded: true,
              items: [
                for (final item in media) DropdownMenuItem(value: item.id, child: Text(_mediaLabel(item))),
              ],
              onChanged: (value) => setState(() => _selectedMediaId = value),
            ),
            TextField(
              key: const ValueKey('subtitleLanguage'),
              controller: _languageController,
              decoration: InputDecoration(labelText: l10n.subtitleSpeechLanguage, isDense: true),
            ),
            const SizedBox(height: AppSpacing.xs),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    key: const ValueKey('subtitleTranscribe'),
                    onPressed: !ready || controller.transcribing || selectedMediaId == null
                        ? null
                        : () {
                            final chosen = media.firstWhere((m) => m.id == selectedMediaId);
                            controller.transcribeMedia(chosen, languageCode: _languageController.text.trim().isEmpty ? null : _languageController.text.trim());
                          },
                    icon: const Icon(Symbols.mic_rounded, size: 18),
                    label: Text(controller.transcribing ? l10n.subtitleSpeechTranscribing : l10n.subtitleSpeechTranscribe),
                  ),
                ),
              ],
            ),
            if (controller.transcribing) ...[
              const SizedBox(height: AppSpacing.xs),
              LinearProgressIndicator(value: controller.transcribeProgress > 0 ? controller.transcribeProgress : null),
            ],
          ],
          if (errorText != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                errorText,
                key: const ValueKey('subtitleTranscribeError'),
                style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error),
              ),
            ),
        ],
      ),
    );
  }

  Widget _translationCard(BuildContext context, AppLocalizations l10n, SubtitleController controller) {
    final theme = Theme.of(context);
    final status = controller.translationStatus;
    return _card(
      key: const ValueKey('subtitleTranslationCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.subtitleTranslationTitle, style: theme.textTheme.titleSmall),
          const SizedBox(height: AppSpacing.xs),
          Text(
            status.available ? (status.reason ?? l10n.subtitleTranslationUnavailable) : (status.reason ?? l10n.subtitleTranslationUnavailable),
            key: const ValueKey('subtitleTranslation'),
            style: theme.textTheme.bodySmall?.copyWith(color: status.available ? null : AppColors.textTertiary),
          ),
        ],
      ),
    );
  }
}
