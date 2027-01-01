import 'dart:math' as math;

import 'package:zeron_ai_video_studio/engines/ai_director.dart';
import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/engines/rule_based_director.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/features/style/domain/style_profile.dart';
import 'package:zeron_ai_video_studio/features/subtitles/application/subtitle_commands.dart';
import 'package:zeron_ai_video_studio/features/subtitles/domain/subtitle_style_presets.dart';
import 'package:zeron_ai_video_studio/features/studio/application/studio_commands.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_transitions.dart';

/// Replaces (or creates) the style video track with the proposed cut list.
class ApplyStyleCutsCommand extends TimelineCommand {
  const ApplyStyleCutsCommand({
    required this.clips,
    this.trackId = 'track_style',
    this.trackName = 'أسلوب',
  });

  final String trackId;
  final String trackName;
  final List<TimelineClip> clips;

  @override
  String get labelKey => 'editStyleCuts';

  @override
  Project apply(Project project) {
    if (clips.isEmpty) {
      throw const EngineException('style_no_clips', 'The style plan has no cuts.');
    }
    final track = TimelineTrack(
      id: trackId,
      type: TrackType.video,
      name: trackName,
      clips: clips,
    );
    return project.copyWith(
      tracks: [
        track,
        for (final t in project.tracks)
          if (t.id != trackId) t,
      ],
    );
  }
}

/// Adds one clip on the style track (used by the rule-based fallback plan, one
/// command per step so each step can be accepted or skipped on its own).
class AppendStyleClipCommand extends TimelineCommand {
  const AppendStyleClipCommand({
    required this.clip,
    this.trackId = 'track_style',
    this.trackName = 'أسلوب',
  });

  final String trackId;
  final String trackName;
  final TimelineClip clip;

  @override
  String get labelKey => 'editStyleCuts';

  @override
  Project apply(Project project) {
    final existing = trackById(project, trackId);
    if (existing == null) {
      return addTrack(
        project,
        TimelineTrack(
          id: trackId,
          type: TrackType.video,
          name: trackName,
          clips: [clip],
        ),
      );
    }
    return addClip(project, trackId, clip);
  }
}

/// Sets the learned transition between every pair of adjacent clips on the
/// style track. A no-op when the track or its clips are missing.
class ApplyStyleTransitionsCommand extends TimelineCommand {
  const ApplyStyleTransitionsCommand({
    required this.transitionId,
    required this.durationMs,
    this.trackId = 'track_style',
  });

  final String trackId;
  final String transitionId;
  final int durationMs;

  @override
  String get labelKey => 'editTransition';

  @override
  Project apply(Project project) {
    final track = trackById(project, trackId);
    if (track == null || track.clips.length < 2) return project;
    final clips = [...track.clips]..sort((a, b) => a.timelineStartMs.compareTo(b.timelineStartMs));
    var next = project;
    for (var i = 0; i + 1 < clips.length; i++) {
      next = setTransition(
        next,
        trackId: trackId,
        fromClipId: clips[i].id,
        toClipId: clips[i + 1].id,
        transitionId: transitionId,
        durationMs: durationMs,
      );
    }
    return next;
  }
}

enum StylePlanSource { profile, ruleBased }

/// One reviewable item of a style plan. The owner accepts or skips each item;
/// accepted items are applied as undoable timeline commands.
class StylePlanItem {
  const StylePlanItem({
    required this.id,
    required this.titleAr,
    required this.detailAr,
    required this.command,
  });

  final String id;
  final String titleAr;
  final String detailAr;
  final TimelineCommand command;
}

class StylePlan {
  const StylePlan({
    required this.source,
    required this.titleAr,
    required this.summaryAr,
    required this.items,
  });

  final StylePlanSource source;
  final String titleAr;
  final String summaryAr;
  final List<StylePlanItem> items;
}

/// Builds an approvable edit plan from a learned profile, or falls back to the
/// existing rule-based director when the profile is missing or has too little
/// data.
class StyleDirector {
  const StyleDirector();

  Future<StylePlan> buildPlan({
    required Project project,
    StyleProfile? profile,
    String trackId = 'track_style',
  }) async {
    if (profile == null || !profile.hasEnoughData) {
      return _ruleBased(project, trackId);
    }

    final items = <StylePlanItem>[];
    final media = project.mediaSources
        .where((m) => m.type == MediaType.video && (m.durationMs ?? 0) > 0)
        .toList();

    final int shotTarget = profile.cuts.meanMs > 0
        ? profile.cuts.meanMs.clamp(math.max(500, profile.cuts.minMs), profile.cuts.maxMs).toInt()
        : 3000;
    final headPad = profile.trims.meanHeadPadMs.round().clamp(0, 2000);
    final tailPad = profile.trims.meanTailPadMs.round().clamp(0, 2000);

    final clips = <TimelineClip>[];
    var cursor = 0;
    var index = 0;
    for (final m in media) {
      final dur = m.durationMs!;
      final inMs = math.min(headPad, dur ~/ 4);
      final outLimit = dur - math.min(tailPad, dur ~/ 4);
      final available = outLimit - inMs;
      if (available <= 0) continue;
      final take = math.min(shotTarget, available).toInt();
      clips.add(
        TimelineClip(
          id: 'style_clip_$index',
          sourceRef: m.id,
          label: m.name,
          startInSourceMs: inMs,
          timelineStartMs: cursor,
          durationMs: take,
          extensions: const {'styleRule': 'profile'},
        ),
      );
      cursor += take;
      index++;
    }

    if (clips.isNotEmpty) {
      items.add(
        StylePlanItem(
          id: 'cuts',
          titleAr: 'قائمة القطع',
          detailAr:
              '${clips.length} لقطة بطول مستهدف $shotTarget مللي ثانية، وحشو $headPad مللي ثانية من البداية و$tailPad من النهاية.',
          command: ApplyStyleCutsCommand(trackId: trackId, clips: clips),
        ),
      );
    }

    final dominant = profile.transitions.dominantType;
    if (clips.length >= 2 &&
        dominant != null &&
        transitionKindFromId(dominant) != null &&
        profile.transitions.total > 0) {
      final duration = profile.transitions.meanDurationMs.round().clamp(minTransitionMs, maxTransitionMs);
      items.add(
        StylePlanItem(
          id: 'transitions',
          titleAr: 'الانتقالات',
          detailAr: 'انتقال $dominant بمدة $duration مللي ثانية بين كل لقطتين متجاورتين.',
          command: ApplyStyleTransitionsCommand(
            trackId: trackId,
            transitionId: dominant,
            durationMs: duration,
          ),
        ),
      );
    }

    final sub = profile.subtitles;
    final style = SubtitleStyleSpec.standard.copyWith(
      fontSize: sub.meanFontSize.clamp(8.0, 200.0),
      position: switch (sub.position) {
        'top' => SubtitlePosition.top,
        'center' => SubtitlePosition.center,
        _ => SubtitlePosition.bottom,
      },
      maxLines: sub.maxLines.clamp(1, SubtitleStyleSpec.maxAllowedLines),
      karaoke: sub.karaoke,
    );
    items.add(
      StylePlanItem(
        id: 'subtitles',
        titleAr: 'نمط الترجمة',
        detailAr:
            'حجم الخط ${style.fontSize.toStringAsFixed(0)}، الموضع ${style.position.name}، أقصى عدد أسطر ${style.maxLines}، الكاريوكي ${style.karaoke ? 'مفعّل' : 'غير مفعّل'}.',
        command: SetSubtitleStyleCommand(styleId: kDefaultSubtitleStyleId, style: style),
      ),
    );

    final audio = profile.audio;
    final audioCommands = <TimelineCommand>[];
    if (audio.normalizeFraction > 0) {
      audioCommands.add(
        SetNormalizeCommand(
          enabled: true,
          targetLufs: audio.meanTargetLufs.clamp(-60.0, -1.0),
        ),
      );
    } else {
      audioCommands.add(const SetNormalizeCommand(enabled: false));
    }
    if (audio.duckingFraction > 0) {
      audioCommands.add(
        SetDuckingCommand(
          enabled: audio.duckingFraction >= 0.5,
          amountDb: audio.meanDuckingDb.clamp(-60.0, 0.0),
        ),
      );
    } else {
      audioCommands.add(const SetDuckingCommand(enabled: false));
    }
    items.add(
      StylePlanItem(
        id: 'audio',
        titleAr: 'موازنة الصوت',
        detailAr:
            'جهر مستهدف ${audio.meanTargetLufs.toStringAsFixed(1)} LUFS، وتخفيض الموسيقى تحت الكلام ${audio.duckingFraction >= 0.5 ? 'مفعّل' : 'غير مفعّل'} بمقدار ${audio.meanDuckingDb.toStringAsFixed(1)} ديسيبل.',
        command: audioCommands.length == 1
            ? audioCommands.first
            : CompositeCommand(commands: audioCommands, labelKey: 'editStyleAudio'),
      ),
    );

    return StylePlan(
      source: StylePlanSource.profile,
      titleAr: 'خطة من أسلوبك',
      summaryAr:
          'مقترح مبني على ملف الأسلوب «${profile.name}» الإصدار ${profile.version} من ${profile.projectCount} مشروعًا. اقبل أو تجاوز كل بند ثم طبّق.',
      items: items,
    );
  }

  Future<StylePlan> _ruleBased(Project project, String trackId) async {
    final director = RuleBasedDirector();
    final plan = await director.plan(
      project,
      const DirectorBrief(goal: 'auto', localeCode: 'ar'),
    );
    final items = <StylePlanItem>[];
    var i = 0;
    for (final step in plan.steps) {
      if (step.kind != DirectorStepKind.cut) continue;
      final mediaId = step.parameters['mediaId'] as String?;
      if (mediaId == null) continue;
      final media = project.mediaById(mediaId);
      if (media == null) continue;
      final inMs = (step.parameters['inMs'] as int?) ?? step.startMs ?? 0;
      final outMs = (step.parameters['outMs'] as int?) ?? step.endMs ?? (media.durationMs ?? 0);
      if (outMs <= inMs || media.durationMs == null) continue;
      final clip = TimelineClip(
        id: 'style_clip_${i++}',
        sourceRef: mediaId,
        label: media.name,
        startInSourceMs: inMs,
        timelineStartMs: (step.parameters['timelineStartMs'] as int?) ?? 0,
        durationMs: outMs - inMs,
        extensions: const {'styleRule': 'ruleBased'},
      );
      items.add(
        StylePlanItem(
          id: 'rb_${items.length}',
          titleAr: 'مقطع ${items.length + 1}',
          detailAr: step.description,
          command: AppendStyleClipCommand(trackId: trackId, clip: clip),
        ),
      );
    }
    return StylePlan(
      source: StylePlanSource.ruleBased,
      titleAr: 'خطة المخرج القاعدي (احتياطي)',
      summaryAr:
          'لا يوجد ملف أسلوب أو بياناته غير كافية، لذلك استُخدم المخرج القاعدي: ${plan.summary}',
      items: items,
    );
  }

  /// Builds one undoable command from the accepted items. The transitions
  /// item needs the cut list, so it is left out when the cut list is skipped.
  TimelineCommand buildApplyCommand(StylePlan plan, Set<String> acceptedIds) {
    final ids = Set<String>.of(acceptedIds);
    final commands = <TimelineCommand>[];
    for (final item in plan.items) {
      if (!ids.contains(item.id)) continue;
      if (item.id == 'transitions' && !ids.contains('cuts')) continue;
      commands.add(item.command);
    }
    if (commands.isEmpty) {
      throw const EngineException('style_nothing_accepted', 'No plan item was accepted.');
    }
    if (commands.length == 1) return commands.first;
    return CompositeCommand(commands: commands, labelKey: 'editStyleApply');
  }
}

/// Small job state for learning: progress 0..1 and a cancel flag.
class StyleJobController {
  bool _running = false;
  bool _cancelled = false;
  double _progress = 0;

  bool get isRunning => _running;
  bool get isCancelled => _cancelled;
  double get progress => _progress;

  void begin() {
    _running = true;
    _cancelled = false;
    _progress = 0;
  }

  void setProgress(double value) {
    _progress = value.clamp(0.0, 1.0);
  }

  void cancel() {
    _cancelled = true;
  }

  void end() {
    _running = false;
  }
}
