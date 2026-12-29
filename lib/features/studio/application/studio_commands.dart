import 'package:zeron_ai_video_studio/engines/engine_types.dart';
import 'package:zeron_ai_video_studio/features/audio/domain/audio_models.dart';
import 'package:zeron_ai_video_studio/features/effects/domain/effect_catalog.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/json_utils.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_commands.dart';
import 'package:zeron_ai_video_studio/timeline/timeline_operations.dart';

/// Timeline commands for Phase 6: audio processing per clip and per track,
/// ducking, loudness normalisation, visual effects, effect presets and
/// recorded voice over. Every command is undoable through [TimelineHistory].

/// Sets the audio processing block (noise reduction, EQ, compressor) of a clip.
class SetClipAudioSettingsCommand extends TimelineCommand {
  const SetClipAudioSettingsCommand({required this.clipId, required this.settings});

  final String clipId;
  final AudioProcessSettings settings;

  @override
  String get labelKey => 'editAudio';

  @override
  Project apply(Project project) {
    final location = findClip(project, clipId);
    if (location == null) {
      throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
    }
    if (location.track.locked) {
      throw EngineException('track_locked', 'Track "${location.track.name}" is locked.');
    }
    final updated = withClipAudioSettings(location.clip, settings);
    return updateClip(project, location.track.id, updated);
  }
}

/// Sets the audio processing block and ducking role of a track.
class SetTrackAudioSettingsCommand extends TimelineCommand {
  const SetTrackAudioSettingsCommand({required this.trackId, required this.settings});

  final String trackId;
  final TrackAudioSettings settings;

  @override
  String get labelKey => 'editAudio';

  @override
  Project apply(Project project) {
    final track = trackById(project, trackId);
    if (track == null) {
      throw EngineException('track_not_found', 'Track "$trackId" does not exist.');
    }
    return updateTrack(project, withTrackAudioSettings(track, settings));
  }
}

/// Turns automatic ducking on or off and sets its amount in dB.
class SetDuckingCommand extends TimelineCommand {
  const SetDuckingCommand({
    this.enabled,
    this.amountDb,
    this.attackMs,
    this.releaseMs,
    this.thresholdDb,
  });

  final bool? enabled;
  final double? amountDb;
  final double? attackMs;
  final double? releaseMs;
  final double? thresholdDb;

  @override
  String get labelKey => 'editDucking';

  @override
  Project apply(Project project) {
    final current = project.extensions.audio;
    final amount = (amountDb ?? current.duckingAmountDb);
    if (amount < -60 || amount > 0) {
      throw const EngineException('invalid_audio', 'Ducking amount must be between -60 and 0 dB.');
    }
    final attack = attackMs ?? current.duckingAttackMs;
    if (attack < 0.01 || attack > 2000) {
      throw const EngineException('invalid_audio', 'Ducking attack must be between 0.01 and 2000 ms.');
    }
    final release = releaseMs ?? current.duckingReleaseMs;
    if (release < 0.01 || release > 9000) {
      throw const EngineException('invalid_audio', 'Ducking release must be between 0.01 and 9000 ms.');
    }
    final threshold = thresholdDb ?? current.duckingThresholdDb;
    if (threshold < -60 || threshold > 0) {
      throw const EngineException('invalid_audio', 'Ducking threshold must be between -60 and 0 dB.');
    }
    return project.copyWith(
      extensions: project.extensions.copyWith(
        audio: current.copyWith(
          ducking: enabled ?? current.ducking,
          duckingAmountDb: amount,
          duckingAttackMs: attack,
          duckingReleaseMs: release,
          duckingThresholdDb: threshold,
        ),
      ),
    );
  }
}

/// Turns export loudness normalisation on or off and sets its target in LUFS.
class SetNormalizeCommand extends TimelineCommand {
  const SetNormalizeCommand({this.enabled, this.targetLufs, this.masterVolume});

  final bool? enabled;

  /// Target integrated loudness in LUFS (-60..0).
  final double? targetLufs;
  final double? masterVolume;

  @override
  String get labelKey => 'editNormalize';

  @override
  Project apply(Project project) {
    final current = project.extensions.audio;
    final target = targetLufs ?? current.targetLufs;
    if (target < -60 || target > 0) {
      throw const EngineException('invalid_audio', 'Target loudness must be between -60 and 0 LUFS.');
    }
    final master = masterVolume ?? current.masterVolume;
    if (master < 0 || master > 2) {
      throw const EngineException('invalid_audio', 'Master volume must be between 0 and 2.');
    }
    return project.copyWith(
      extensions: project.extensions.copyWith(
        audio: current.copyWith(
          normalize: enabled ?? current.normalize,
          targetLufs: target,
          masterVolume: master,
        ),
      ),
    );
  }
}

Project _setClipEffects(Project project, String clipId, List<EffectInstance> effects) {
  final location = findClip(project, clipId);
  if (location == null) {
    throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
  }
  if (location.track.locked) {
    throw EngineException('track_locked', 'Track "${location.track.name}" is locked.');
  }
  return updateClip(project, location.track.id, location.clip.copyWith(effects: effects));
}

/// Replaces the visual effects of one clip.
class SetClipEffectsCommand extends TimelineCommand {
  const SetClipEffectsCommand({required this.clipId, required this.effects});

  final String clipId;
  final List<EffectInstance> effects;

  @override
  String get labelKey => 'editEffects';

  @override
  Project apply(Project project) => _setClipEffects(project, clipId, effects);
}

/// Adds one visual effect (with default parameters of its type) to a clip.
class AddClipEffectCommand extends TimelineCommand {
  const AddClipEffectCommand({required this.clipId, required this.effectType, required this.effectId});

  final String clipId;
  final String effectType;
  final String effectId;

  @override
  String get labelKey => 'editEffects';

  @override
  Project apply(Project project) {
    if (effectInfoFor(effectType) == null) {
      throw EngineException('unknown_effect', 'Effect "$effectType" is not available.');
    }
    final location = findClip(project, clipId);
    if (location == null) {
      throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
    }
    final effect = EffectInstance(id: effectId, effectType: effectType, params: defaultEffectParams(effectType));
    return _setClipEffects(project, clipId, [...location.clip.effects, effect]);
  }
}

/// Removes one visual effect from a clip.
class RemoveClipEffectCommand extends TimelineCommand {
  const RemoveClipEffectCommand({required this.clipId, required this.effectId});

  final String clipId;
  final String effectId;

  @override
  String get labelKey => 'editEffects';

  @override
  Project apply(Project project) {
    final location = findClip(project, clipId);
    if (location == null) {
      throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
    }
    if (!location.clip.effects.any((e) => e.id == effectId)) {
      throw EngineException('effect_not_found', 'Effect "$effectId" does not exist.');
    }
    return _setClipEffects(project, clipId, [
      for (final e in location.clip.effects)
        if (e.id != effectId) e,
    ]);
  }
}

/// Updates one visual effect (parameters and/or enabled flag) of a clip.
class UpdateClipEffectCommand extends TimelineCommand {
  const UpdateClipEffectCommand({required this.clipId, required this.effectId, this.params, this.enabled});

  final String clipId;
  final String effectId;
  final JsonMap? params;
  final bool? enabled;

  @override
  String get labelKey => 'editEffects';

  @override
  Project apply(Project project) {
    final location = findClip(project, clipId);
    if (location == null) {
      throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
    }
    var found = false;
    final next = [
      for (final e in location.clip.effects)
        if (e.id == effectId)
          (() {
            found = true;
            return e.copyWith(params: params == null ? null : {...e.params, ...params!}, enabled: enabled);
          })()
        else
          e,
    ];
    if (!found) {
      throw EngineException('effect_not_found', 'Effect "$effectId" does not exist.');
    }
    return _setClipEffects(project, clipId, next);
  }
}

/// Appends all effects of an effect preset to a clip.
class ApplyEffectPresetCommand extends TimelineCommand {
  const ApplyEffectPresetCommand({required this.clipId, required this.presetId, required this.newId, this.replace = false});

  final String clipId;
  final String presetId;
  final String Function() newId;

  /// Replaces the current effects instead of appending to them.
  final bool replace;

  @override
  String get labelKey => 'editEffects';

  @override
  Project apply(Project project) {
    final preset = effectPresetFor(presetId);
    if (preset == null) {
      throw EngineException('unknown_preset', 'Effect preset "$presetId" is not available.');
    }
    final location = findClip(project, clipId);
    if (location == null) {
      throw EngineException('clip_not_found', 'Clip "$clipId" does not exist.');
    }
    final added = effectInstancesForPreset(preset, newId);
    return _setClipEffects(project, clipId, replace ? added : [...location.clip.effects, ...added]);
  }
}

/// Adds a recorded voice over: registers the WAV as a media source and puts a
/// clip for it on an audio track at the playhead (creating the track when it
/// does not exist).
class ImportVoiceoverCommand extends TimelineCommand {
  const ImportVoiceoverCommand({
    required this.media,
    required this.clip,
    this.trackId = 'track_voiceover',
    this.trackName = 'Voiceover',
  });

  final MediaSource media;
  final TimelineClip clip;
  final String trackId;
  final String trackName;

  @override
  String get labelKey => 'editVoiceover';

  @override
  Project apply(Project project) {
    if (clip.durationMs <= 0) {
      throw const EngineException('invalid_voiceover', 'The recording is empty.');
    }
    if (project.tracks.any((t) => t.locked && t.id == trackId)) {
      throw const EngineException('track_locked', 'The voiceover track is locked.');
    }
    var next = project;
    if (next.mediaById(media.id) == null) {
      next = next.copyWith(mediaSources: [...next.mediaSources, media]);
    }
    if (trackById(next, trackId) == null) {
      next = addTrack(
        next,
        TimelineTrack(id: trackId, type: TrackType.audio, name: trackName),
      );
    }
    return addClip(next, trackId, clip);
  }
}
