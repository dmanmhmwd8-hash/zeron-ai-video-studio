import 'dart:async';
import 'dart:math' as math;

import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/bootstrap.dart';
import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/storage/storage_manager.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/features/audio/domain/audio_models.dart';
import 'package:zeron_ai_video_studio/features/effects/domain/effect_catalog.dart';
import 'package:zeron_ai_video_studio/features/generative/domain/generative_models.dart';
import 'package:zeron_ai_video_studio/features/projects/data/project_repository.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/studio/presentation/studio_controller.dart';
import 'package:zeron_ai_video_studio/features/subtitles/presentation/subtitle_overlay.dart' show textDirectionFor;
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_duration.dart';
part 'studio_screens_part.dart';

StudioController _createController(BuildContext context, String projectId, Duration autosaveDebounce) {
  final deps = context.read<AppDependencies>();
  return StudioController(
    projectId: projectId,
    repository: context.read<ProjectRepository>(),
    storage: context.read<StorageManager>(),
    runner: deps.runner,
    measureService: deps.audioMeasureService,
    recorder: deps.voiceoverRecorder,
    generativeProviders: deps.generativeProviders,
    autosaveDebounce: autosaveDebounce,
  );
}

Future<void> _leave(BuildContext context, StudioController controller, String projectId) async {
  await controller.flushEdits();
  if (!context.mounted) return;
  if (context.canPop()) {
    context.pop();
  } else {
    context.go(AppRoutes.project(projectId));
  }
}

Widget _card({required Widget child, Key? key}) {
  return Card(
    key: key,
    margin: EdgeInsets.zero,
    color: AppColors.surface,
    child: Padding(padding: const EdgeInsets.all(AppSpacing.md), child: child),
  );
}

Widget _sectionTitle(BuildContext context, String text) =>
    Text(text, style: Theme.of(context).textTheme.titleSmall);

String _fmt(double value, {int digits = 1}) {
  final fixed = value.toStringAsFixed(digits);
  return fixed.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
    this.suffix = '',
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final int? divisions;
  final String suffix;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final clamped = value.clamp(min, max).toDouble();
    return Row(
      children: [
        SizedBox(width: 128, child: Text(label, style: theme.textTheme.bodySmall)),
        Expanded(
          child: Slider(
            value: clamped,
            min: min,
            max: max,
            divisions: divisions,
            label: '${_fmt(clamped, digits: 2)}$suffix',
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 58,
          child: Text(
            '${_fmt(clamped, digits: clamped.abs() < 10 && (clamped * 10) % 1 != 0 ? 1 : 0)}$suffix',
            textAlign: TextAlign.end,
            style: theme.textTheme.labelSmall,
          ),
        ),
      ],
    );
  }
}

class _StudioScaffold extends StatelessWidget {
  const _StudioScaffold({
    required this.screenKey,
    required this.title,
    required this.controller,
    required this.projectId,
    required this.children,
  });

  final Key screenKey;
  final String title;
  final StudioController controller;
  final String projectId;
  final List<Widget> Function(BuildContext context, AppLocalizations l10n, Project project, ThemeData theme) children;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final project = controller.project;
    return Scaffold(
      key: screenKey,
      appBar: AppBar(
        leading: BackButton(onPressed: () => _leave(context, controller, projectId)),
        title: Text(title),
        actions: [
          IconButton(
            key: const ValueKey('studioUndo'),
            tooltip: l10n.editorUndo,
            onPressed: controller.canUndo ? controller.undo : null,
            icon: const Icon(Symbols.undo_rounded),
          ),
          IconButton(
            key: const ValueKey('studioRedo'),
            tooltip: l10n.editorRedo,
            onPressed: controller.canRedo ? controller.redo : null,
            icon: const Icon(Symbols.redo_rounded),
          ),
          const SizedBox(width: AppSpacing.xxs),
        ],
      ),
      body: controller.isLoading && project == null
          ? const Center(child: CircularProgressIndicator())
          : project == null || controller.loadFailed
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Text(l10n.editorUnavailableTitle, textAlign: TextAlign.center),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xxl),
                  children: [
                    if (controller.actionError != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                        child: Text(
                          controller.actionError!,
                          key: const ValueKey('studioError'),
                          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error),
                        ),
                      ),
                    if (controller.actionMessage != null && controller.actionError == null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                        child: Text(
                          _studioMessage(l10n, controller.actionMessage!),
                          key: const ValueKey('studioMessage'),
                          style: theme.textTheme.bodySmall?.copyWith(color: AppColors.success),
                        ),
                      ),
                    ...children(context, l10n, project, theme),
                  ],
                ),
    );
  }
}

String _studioMessage(AppLocalizations l10n, String key) => switch (key) {
  'voiceover_saved' => l10n.audioVoiceoverSaved,
  'generativeReframed' => l10n.generativeReframed,
  'generativeBackgroundAdded' => l10n.generativeBackgroundAdded,
  'generativeBeatsApplied' => l10n.generativeBeatsApplied,
  _ => key,
};

// -----------------------------------------------------------------------------
// Audio studio
// -----------------------------------------------------------------------------

/// Audio studio: noise reduction with a real before/after measurement, EQ
/// with a visible curve, compressor / limiter, ducking, loudness normalisation
/// and voiceover recording. Processing is stored per clip and per track.
class AudioStudioScreen extends StatefulWidget {
  const AudioStudioScreen({super.key, required this.projectId, this.autosaveDebounce = const Duration(milliseconds: 700)});

  final String projectId;
  final Duration autosaveDebounce;

  @override
  State<AudioStudioScreen> createState() => _AudioStudioScreenState();
}

class _AudioStudioScreenState extends State<AudioStudioScreen> {
  StudioController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final controller = _createController(context, widget.projectId, widget.autosaveDebounce);
    _controller = controller;
    controller.load();
  }

  @override
  void dispose() {
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(controller.flushAndDispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final controller = _controller;
    if (controller == null) {
      return Scaffold(appBar: AppBar(title: Text(l10n.audioStudioTitle)), body: const Center(child: CircularProgressIndicator()));
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _StudioScaffold(
        screenKey: const ValueKey('audioScreen'),
        title: l10n.audioStudioTitle,
        controller: controller,
        projectId: widget.projectId,
        children: (context, l10n, project, theme) => [
          _targetCard(context, l10n, controller, project, theme),
          const SizedBox(height: AppSpacing.sm),
          _processCard(context, l10n, controller, theme),
          const SizedBox(height: AppSpacing.sm),
          _measureCard(context, l10n, controller, theme),
          const SizedBox(height: AppSpacing.sm),
          _duckingCard(context, l10n, controller, project, theme),
          const SizedBox(height: AppSpacing.sm),
          _normalizeCard(context, l10n, controller, project, theme),
          const SizedBox(height: AppSpacing.sm),
          _voiceoverCard(context, l10n, controller, project, theme),
        ],
      ),
    );
  }

  Widget _targetCard(BuildContext context, AppLocalizations l10n, StudioController controller, Project project, ThemeData theme) {
    final clips = controller.audioClips(project);
    final tracks = controller.audioTracks(project);
    final clipId = clips.any((c) => c.id == controller.selectedClipId) ? controller.selectedClipId : (clips.isEmpty ? null : clips.first.id);
    final trackId = tracks.any((t) => t.id == controller.selectedTrackId) ? controller.selectedTrackId : (tracks.isEmpty ? null : tracks.first.id);
    final scope = controller.audioScope;
    return _card(
      key: const ValueKey('audioTargetCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedButton<AudioScope>(
            key: const ValueKey('audioScope'),
            segments: [
              ButtonSegment(value: AudioScope.clip, label: Text(l10n.audioScopeClip)),
              ButtonSegment(value: AudioScope.track, label: Text(l10n.audioScopeTrack)),
            ],
            selected: {scope},
            showSelectedIcon: false,
            onSelectionChanged: (selection) {
              if (selection.isNotEmpty) controller.setAudioScope(selection.first);
            },
          ),
          const SizedBox(height: AppSpacing.xs),
          if (clips.isEmpty && tracks.isEmpty)
            Text(l10n.audioNoAudioClips, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textTertiary))
          else if (scope == AudioScope.clip) ...[
            Text(l10n.audioClip, style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary)),
            DropdownButton<String>(
              key: const ValueKey('audioClip'),
              value: clipId,
              isExpanded: true,
              items: [for (final clip in clips) DropdownMenuItem(value: clip.id, child: Text(clip.label ?? clip.id))],
              onChanged: controller.selectClip,
            ),
          ] else ...[
            Text(l10n.audioTrack, style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary)),
            DropdownButton<String>(
              key: const ValueKey('audioTrack'),
              value: trackId,
              isExpanded: true,
              items: [for (final track in tracks) DropdownMenuItem(value: track.id, child: Text(track.name))],
              onChanged: controller.selectTrack,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(l10n.audioTrackRole, style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary)),
            SegmentedButton<TrackAudioRole>(
              key: const ValueKey('audioRole'),
              segments: [
                ButtonSegment(value: TrackAudioRole.none, label: Text(l10n.audioRoleNone)),
                ButtonSegment(value: TrackAudioRole.speech, label: Text(l10n.audioRoleSpeech)),
                ButtonSegment(value: TrackAudioRole.music, label: Text(l10n.audioRoleMusic)),
              ],
              selected: {controller.selectedTrackRole},
              showSelectedIcon: false,
              onSelectionChanged: (selection) {
                if (selection.isNotEmpty) controller.updateTrackRole(selection.first);
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _processCard(BuildContext context, AppLocalizations l10n, StudioController controller, ThemeData theme) {
    final isClip = controller.audioScope == AudioScope.clip;
    final hasTarget = isClip ? controller.selectedClip != null : controller.selectedTrack != null;
    if (!hasTarget) return const SizedBox.shrink();
    final process = controller.activeProcess;
    final prefix = isClip ? 'audioClipProc' : 'audioTrackProc';
    void update(AudioProcessSettings next) => controller.updateActiveProcess(next);
    final nr = process.noiseReduction;
    final eq = process.eq;
    final comp = process.compressor;
    return _card(
      key: const ValueKey('audioProcessCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _sectionTitle(context, l10n.audioNoiseReduction)),
              Switch(
                key: ValueKey('$prefix-nr'),
                value: nr.enabled,
                onChanged: (value) => update(process.copyWith(noiseReduction: nr.copyWith(enabled: value))),
              ),
            ],
          ),
          if (nr.enabled) ...[
            _SliderRow(
              key: ValueKey('$prefix-highpass'),
              label: l10n.audioHighpass,
              value: nr.highpassHz,
              min: 0,
              max: 400,
              divisions: 40,
              onChanged: (v) => update(process.copyWith(noiseReduction: nr.copyWith(highpassHz: v.roundToDouble()))),
            ),
            _SliderRow(
              key: ValueKey('$prefix-denoise'),
              label: l10n.audioDenoise,
              value: nr.denoiseDb,
              min: 0,
              max: 48,
              divisions: 48,
              onChanged: (v) => update(process.copyWith(noiseReduction: nr.copyWith(denoiseDb: v.roundToDouble()))),
            ),
            _SliderRow(
              key: ValueKey('$prefix-gate'),
              label: l10n.audioGate,
              value: nr.gateDb,
              min: -80,
              max: 0,
              divisions: 80,
              onChanged: (v) => update(process.copyWith(noiseReduction: nr.copyWith(gateDb: v.roundToDouble()))),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          const Divider(height: 1),
          Row(
            children: [
              Expanded(child: _sectionTitle(context, l10n.audioEq)),
              Switch(
                key: ValueKey('$prefix-eq'),
                value: eq.enabled,
                onChanged: (value) => update(process.copyWith(eq: eq.copyWith(enabled: value))),
              ),
            ],
          ),
          if (eq.enabled) ...[
            SizedBox(
              height: 110,
              width: double.infinity,
              child: CustomPaint(
                key: ValueKey('$prefix-eqCurve'),
                painter: EqCurvePainter(bands: eq.bands, color: theme.colorScheme.primary),
              ),
            ),
            Text(
              l10n.audioEqCurveLabel,
              style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary),
            ),
            for (var i = 0; i < eq.bands.length; i++)
              _SliderRow(
                key: ValueKey('$prefix-eqBand-$i'),
                label: l10n.audioEqBand(_fmt(eq.bands[i].frequencyHz, digits: 0)),
                value: eq.bands[i].gainDb,
                min: -12,
                max: 12,
                divisions: 48,
                suffix: ' dB',
                onChanged: (v) => update(process.copyWith(eq: eq.withBand(i, eq.bands[i].copyWith(gainDb: v)))),
              ),
            const SizedBox(height: AppSpacing.sm),
          ],
          const Divider(height: 1),
          Row(
            children: [
              Expanded(child: _sectionTitle(context, l10n.audioCompressor)),
              Switch(
                key: ValueKey('$prefix-comp'),
                value: comp.enabled,
                onChanged: (value) => update(process.copyWith(compressor: comp.copyWith(enabled: value))),
              ),
            ],
          ),
          if (comp.enabled) ...[
            _SliderRow(
              key: ValueKey('$prefix-threshold'),
              label: l10n.audioThreshold,
              value: comp.thresholdDb,
              min: -60,
              max: 0,
              divisions: 60,
              onChanged: (v) => update(process.copyWith(compressor: comp.copyWith(thresholdDb: v.roundToDouble()))),
            ),
            _SliderRow(
              key: ValueKey('$prefix-ratio'),
              label: l10n.audioRatio,
              value: comp.ratio,
              min: 1,
              max: 20,
              divisions: 38,
              onChanged: (v) => update(process.copyWith(compressor: comp.copyWith(ratio: (v * 2).roundToDouble() / 2))),
            ),
            _SliderRow(
              key: ValueKey('$prefix-attack'),
              label: l10n.audioAttack,
              value: comp.attackMs,
              min: 0,
              max: 200,
              divisions: 40,
              onChanged: (v) => update(process.copyWith(compressor: comp.copyWith(attackMs: v < 1 ? 1 : v.roundToDouble()))),
            ),
            _SliderRow(
              key: ValueKey('$prefix-release'),
              label: l10n.audioRelease,
              value: comp.releaseMs,
              min: 10,
              max: 1000,
              divisions: 99,
              onChanged: (v) => update(process.copyWith(compressor: comp.copyWith(releaseMs: (v / 10).roundToDouble() * 10))),
            ),
            _SliderRow(
              key: ValueKey('$prefix-makeup'),
              label: l10n.audioMakeup,
              value: comp.makeupDb,
              min: 0,
              max: 24,
              divisions: 24,
              onChanged: (v) => update(process.copyWith(compressor: comp.copyWith(makeupDb: v.roundToDouble()))),
            ),
            Row(
              children: [
                Expanded(child: Text(l10n.audioLimiter, style: theme.textTheme.bodySmall)),
                Switch(
                  key: ValueKey('$prefix-limiter'),
                  value: comp.limiter,
                  onChanged: (value) => update(process.copyWith(compressor: comp.copyWith(limiter: value))),
                ),
              ],
            ),
            if (comp.limiter)
              _SliderRow(
                key: ValueKey('$prefix-limit'),
                label: l10n.audioLimit,
                value: comp.limitDb,
                min: -12,
                max: 0,
                divisions: 12,
                onChanged: (v) => update(process.copyWith(compressor: comp.copyWith(limitDb: v.roundToDouble()))),
              ),
          ],
        ],
      ),
    );
  }

  Widget _measureCard(BuildContext context, AppLocalizations l10n, StudioController controller, ThemeData theme) {
    final before = controller.statsBefore;
    final after = controller.statsAfter;
    return _card(
      key: const ValueKey('audioMeasureCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(context, l10n.audioNoiseReduction),
          const SizedBox(height: AppSpacing.xs),
          FilledButton.tonalIcon(
            key: const ValueKey('audioNrCompare'),
            onPressed: controller.measuring ? null : () => unawaited(controller.measureNoiseReduction()),
            icon: const Icon(Symbols.analytics_rounded, size: 18),
            label: Text(controller.measuring ? l10n.audioMeasuring : l10n.audioMeasure),
          ),
          if (controller.measuring) ...[
            const SizedBox(height: AppSpacing.xs),
            const LinearProgressIndicator(),
          ],
          if (before != null && after != null) ...[
            const SizedBox(height: AppSpacing.xs),
            if (before.noiseFloorDb != null && after.noiseFloorDb != null)
              Text(
                l10n.audioMeasureResult(
                  _db(before.noiseFloorDb!),
                  _db(after.noiseFloorDb!),
                  _db(before.rmsDb ?? double.nan),
                  _db(after.rmsDb ?? double.nan),
                ),
                key: const ValueKey('audioNrResult'),
                style: theme.textTheme.bodySmall,
              )
            else
              Text(
                l10n.audioMeasureNoValues,
                key: const ValueKey('audioNrResult'),
                style: theme.textTheme.bodySmall,
              ),
          ],
          if (controller.measureError != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                controller.measureError == 'audio_media_missing'
                    ? l10n.audioNoAudioClips
                    : l10n.audioMeasureFailed(controller.measureError!),
                key: const ValueKey('audioNrError'),
                style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error),
              ),
            ),
        ],
      ),
    );
  }

  String _db(double value) => value.isFinite ? value.toStringAsFixed(1) : '—';

  Widget _duckingCard(BuildContext context, AppLocalizations l10n, StudioController controller, Project project, ThemeData theme) {
    final audio = project.extensions.audio;
    return _card(
      key: const ValueKey('audioDuckingCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _sectionTitle(context, l10n.audioDucking)),
              Switch(
                key: const ValueKey('audioDucking'),
                value: audio.ducking,
                onChanged: (value) => controller.setDucking(enabled: value),
              ),
            ],
          ),
          Text(l10n.audioDuckingHint, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textTertiary)),
          if (audio.ducking) ...[
            const SizedBox(height: AppSpacing.xs),
            _SliderRow(
              key: const ValueKey('audioDuckingAmount'),
              label: l10n.audioDuckingAmount,
              value: audio.duckingAmountDb,
              min: -40,
              max: 0,
              divisions: 40,
              onChanged: (v) => controller.setDucking(amountDb: v.roundToDouble()),
            ),
            _SliderRow(
              key: const ValueKey('audioDuckingThreshold'),
              label: l10n.audioDuckingThreshold,
              value: audio.duckingThresholdDb,
              min: -50,
              max: -5,
              divisions: 45,
              onChanged: (v) => controller.setDucking(thresholdDb: v.roundToDouble()),
            ),
            _SliderRow(
              key: const ValueKey('audioDuckingAttack'),
              label: l10n.audioDuckingAttack,
              value: audio.duckingAttackMs,
              min: 10,
              max: 1000,
              divisions: 99,
              onChanged: (v) => controller.setDucking(attackMs: (v / 10).roundToDouble() * 10),
            ),
            _SliderRow(
              key: const ValueKey('audioDuckingRelease'),
              label: l10n.audioDuckingRelease,
              value: audio.duckingReleaseMs,
              min: 50,
              max: 2000,
              divisions: 39,
              onChanged: (v) => controller.setDucking(releaseMs: (v / 50).roundToDouble() * 50),
            ),
          ],
        ],
      ),
    );
  }

  Widget _normalizeCard(BuildContext context, AppLocalizations l10n, StudioController controller, Project project, ThemeData theme) {
    final audio = project.extensions.audio;
    return _card(
      key: const ValueKey('audioNormalizeCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _sectionTitle(context, l10n.audioNormalize)),
              Switch(
                key: const ValueKey('audioNormalize'),
                value: audio.normalize,
                onChanged: (value) => controller.setNormalize(enabled: value),
              ),
            ],
          ),
          if (audio.normalize)
            _SliderRow(
              key: const ValueKey('audioTargetLufs'),
              label: l10n.audioTargetLufs,
              value: audio.targetLufs,
              min: -24,
              max: -8,
              divisions: 32,
              onChanged: (v) => controller.setNormalize(targetLufs: (v * 2).roundToDouble() / 2),
            ),
        ],
      ),
    );
  }

  Widget _voiceoverCard(BuildContext context, AppLocalizations l10n, StudioController controller, Project project, ThemeData theme) {
    final duration = timelineDurationMs(project);
    final recording = controller.recording;
    final counting = controller.countingDown;
    Widget? error;
    final code = controller.voiceoverError;
    if (code != null) {
      error = Text(
        switch (code) {
          'voiceover_too_short' => l10n.audioVoiceoverTooShort,
          'voiceover_saved' => l10n.audioVoiceoverSaved,
          _ => l10n.audioVoiceoverFailed,
        },
        key: const ValueKey('voiceoverError'),
        style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error),
      );
    }
    return _card(
      key: const ValueKey('audioVoiceoverCard'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(context, l10n.audioVoiceover),
          const SizedBox(height: 4),
          Text(l10n.audioVoiceoverHint, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.textTertiary)),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              SizedBox(width: 44, child: Text(l10n.audioTrack, style: theme.textTheme.labelSmall)),
              Expanded(
                child: Slider(
                  key: const ValueKey('audioPlayhead'),
                  value: controller.playheadMs.clamp(0, duration < 1 ? 1 : duration).toDouble(),
                  max: duration < 1 ? 1 : duration.toDouble(),
                  onChanged: recording || counting ? null : (v) => controller.setPlayhead(v.round()),
                ),
              ),
              Text('${(controller.playheadMs / 1000).toStringAsFixed(1)} s', style: theme.textTheme.labelSmall),
            ],
          ),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                key: const ValueKey('voiceoverRecord'),
                onPressed: counting
                    ? null
                    : recording
                        ? () => unawaited(controller.stopVoiceover())
                        : () => unawaited(controller.startVoiceover()),
                icon: Icon(recording ? Symbols.stop_rounded : Symbols.mic_rounded, size: 18),
                label: Text(recording ? l10n.audioVoiceoverStop : l10n.audioVoiceoverRecord),
              ),
              if (recording || counting)
                TextButton(
                  key: const ValueKey('voiceoverCancel'),
                  onPressed: controller.cancelVoiceover,
                  child: Text(l10n.audioVoiceoverCancel),
                ),
            ],
          ),
          if (counting)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                l10n.audioVoiceoverCountdown(controller.countdown),
                key: const ValueKey('voiceoverCountdown'),
                style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.warning),
              ),
            ),
          if (recording) ...[
            const SizedBox(height: AppSpacing.xs),
            Row(
              children: [
                Text(l10n.audioVoiceoverRecording, style: theme.textTheme.bodySmall?.copyWith(color: AppColors.error)),
                const Spacer(),
                Text(l10n.audioVoiceoverLevel, style: theme.textTheme.labelSmall?.copyWith(color: AppColors.textTertiary)),
              ],
            ),
            const SizedBox(height: 4),
            LinearProgressIndicator(
              key: const ValueKey('voiceoverLevel'),
              value: controller.level.clamp(0.0, 1.0),
              color: controller.level > 0.85 ? AppColors.error : AppColors.success,
            ),
          ],
          if (controller.voiceoverMessage != null && controller.recording == false && controller.voiceoverError == null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                l10n.audioVoiceoverSaved,
                key: const ValueKey('voiceoverStatus'),
                style: theme.textTheme.bodySmall?.copyWith(color: AppColors.success),
              ),
            ),
          if (error != null) Padding(padding: const EdgeInsets.only(top: AppSpacing.xs), child: error),
        ],
      ),
    );
  }
}

/// Draws the frequency response curve of the equalizer bands on a log
/// frequency axis (20 Hz to 20 kHz, -12..+12 dB).
class EqCurvePainter extends CustomPainter {
  EqCurvePainter({required this.bands, required this.color});

  final List<EqBand> bands;
  final Color color;

  static const double minHz = 20;
  static const double maxHz = 20000;
  static const double rangeDb = 12;

  /// Approximate gain in dB at [freq] for [bands].
  static double responseDb(List<EqBand> bands, double freq) {
    final f = freq.clamp(minHz, maxHz).toDouble();
    var db = 0.0;
    for (final band in bands) {
      if (band.gainDb == 0 || band.frequencyHz <= 0) continue;
      final f0 = band.frequencyHz.clamp(minHz, maxHz).toDouble();
      switch (band.type) {
        case EqBandType.lowShelf:
          final r = f / f0;
          db += band.gainDb / (1 + r * r);
        case EqBandType.highShelf:
          final r = f / f0;
          db += band.gainDb * (r * r) / (1 + r * r);
        case EqBandType.peak:
          final octaves = math.log(f / f0) / math.ln2;
          final width = math.max(0.1, 1.4 / math.max(0.1, band.q));
          db += band.gainDb * math.exp(-0.5 * (octaves * octaves) / (width * width));
      }
    }
    return db;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = AppColors.outlineSoft.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    final midY = size.height / 2;
    canvas.drawLine(Offset(0, midY), Offset(size.width, midY), grid);
    for (final hz in [100.0, 1000.0, 10000.0]) {
      final x = _xFor(hz, size.width);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    final curve = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    final path = Path();
    final steps = 120;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final hz = minHz * math.pow(maxHz / minHz, t);
      final db = responseDb(bands, hz.toDouble());
      final x = t * size.width;
      final y = midY - db / rangeDb * (size.height / 2 - 6);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, curve);
    final dot = Paint()..color = color.withValues(alpha: 0.85);
    for (final band in bands) {
      final x = _xFor(band.frequencyHz, size.width);
      final y = midY - band.gainDb.clamp(-rangeDb, rangeDb) / rangeDb * (size.height / 2 - 6);
      canvas.drawCircle(Offset(x, y), 3.2, dot);
    }
  }

  double _xFor(double hz, double width) {
    final t = math.log(hz.clamp(minHz, maxHz) / minHz) / math.log(maxHz / minHz);
    return t * width;
  }

  @override
  bool shouldRepaint(covariant EqCurvePainter oldDelegate) {
    if (oldDelegate.color != color) return true;
    if (oldDelegate.bands.length != bands.length) return true;
    for (var i = 0; i < bands.length; i++) {
      final a = bands[i];
      final b = oldDelegate.bands[i];
      if (a.frequencyHz != b.frequencyHz || a.gainDb != b.gainDb || a.q != b.q || a.type != b.type) return true;
    }
    return false;
  }
}
