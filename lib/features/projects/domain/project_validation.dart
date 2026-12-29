import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_extensions.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/project_settings.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';

/// One problem found by [validateProject].
class ProjectValidationIssue {
  const ProjectValidationIssue({required this.path, required this.message});

  /// Location inside the document, for example `tracks[0].clips[2].speed`.
  final String path;
  final String message;

  @override
  String toString() => '$path: $message';
}

/// Thrown when an invalid project is about to be written to disk.
class ProjectValidationException implements Exception {
  ProjectValidationException(this.issues);

  final List<ProjectValidationIssue> issues;

  String get summary => issues.map((issue) => issue.toString()).join('\n');

  @override
  String toString() => 'ProjectValidationException(${issues.length} issues):\n$summary';
}

typedef _AddIssue = void Function(String path, String message);

final RegExp _safeIdPattern = RegExp(r'^[A-Za-z0-9_-]{1,80}$');
final RegExp _hexColorPattern = RegExp(r'^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$');
final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');
final RegExp _absolutePathPattern = RegExp(r'^([A-Za-z]:)?[\\/]');

/// Checks every invariant of the project document and returns all problems.
///
/// An empty list means the project is valid and safe to save.
List<ProjectValidationIssue> validateProject(Project project) {
  final issues = <ProjectValidationIssue>[];
  void add(String path, String message) =>
      issues.add(ProjectValidationIssue(path: path, message: message));

  _validateIdentity(project, add);
  _validateSettings(project, add);
  _validateExportSettings(project.exportSettings, add);
  final mediaIds = _validateMedia(project, add);
  _validateTracks(project, mediaIds, add);
  _validateExtensions(project.extensions, add);
  return issues;
}

/// Throws [ProjectValidationException] when [project] has any issue.
void ensureValidProject(Project project) {
  final issues = validateProject(project);
  if (issues.isNotEmpty) {
    throw ProjectValidationException(issues);
  }
}

void _validateIdentity(Project project, _AddIssue add) {
  if (project.id.isEmpty) {
    add('id', 'Project id must not be empty.');
  } else if (!_safeIdPattern.hasMatch(project.id)) {
    add('id', 'Project id may only contain letters, digits, "_" and "-" (1 to 80 characters).');
  }
  final name = project.name.trim();
  if (name.isEmpty) {
    add('name', 'Project name must not be empty.');
  } else if (name.length > Project.maxNameLength) {
    add('name', 'Project name must be at most ${Project.maxNameLength} characters.');
  }
  if (project.updatedAt.isBefore(project.createdAt)) {
    add('updatedAt', 'Last update time must not be earlier than the creation time.');
  }
  if (project.lastOpenedAt != null && project.lastOpenedAt!.isBefore(project.createdAt)) {
    add('lastOpenedAt', 'Last opened time must not be earlier than the creation time.');
  }
}

void _validateSettings(Project project, _AddIssue add) {
  final aspect = project.settings.aspectRatio;
  if (!aspect.isValid) {
    add(
      'settings.aspectRatio',
      'Aspect ratio must be two whole numbers from 1 to ${AspectRatioSpec.maxRatioUnit}.',
    );
  }
  final fps = project.settings.fps;
  if (fps < ProjectSettings.minFps || fps > ProjectSettings.maxFps) {
    add(
      'settings.fps',
      'Frame rate must be between ${ProjectSettings.minFps} and ${ProjectSettings.maxFps}.',
    );
  }
  final resolution = project.settings.resolution;
  if (!resolution.isValid) {
    add(
      'settings.resolution',
      'Resolution must be even pixel sizes, greater than 0 and at most ${ResolutionSpec.maxSide}.',
    );
  } else if (aspect.isValid &&
      (resolution.aspectRatio - aspect.ratio).abs() > aspect.ratio * 0.02) {
    add('settings.resolution', 'Resolution ${resolution.width}x${resolution.height} does not match the ${aspect.label} aspect ratio.');
  }
}

void _validateExportSettings(ExportSettings export, _AddIssue add) {
  const path = 'exportSettings';
  if (export.width <= 0 || export.height <= 0 || !export.width.isEven || !export.height.isEven) {
    add('$path.width', 'Export size must be even pixels greater than 0.');
  }
  if (export.width > ResolutionSpec.maxSide * 2 || export.height > ResolutionSpec.maxSide * 2) {
    add('$path.width', 'Export size is unreasonably large.');
  }
  if (export.fps < ProjectSettings.minFps || export.fps > ProjectSettings.maxFps) {
    add('$path.fps', 'Export frame rate must be between ${ProjectSettings.minFps} and ${ProjectSettings.maxFps}.');
  }
  final videoBitrate = export.videoBitrateKbps;
  if (videoBitrate != null &&
      (videoBitrate < ExportSettings.minVideoBitrateKbps || videoBitrate > ExportSettings.maxVideoBitrateKbps)) {
    add(
      '$path.videoBitrateKbps',
      'Video bitrate must be between ${ExportSettings.minVideoBitrateKbps} and ${ExportSettings.maxVideoBitrateKbps} kbps.',
    );
  }
  if (export.audioBitrateKbps < ExportSettings.minAudioBitrateKbps ||
      export.audioBitrateKbps > ExportSettings.maxAudioBitrateKbps) {
    add(
      '$path.audioBitrateKbps',
      'Audio bitrate must be between ${ExportSettings.minAudioBitrateKbps} and ${ExportSettings.maxAudioBitrateKbps} kbps.',
    );
  }
  if (export.audioSampleRate <= 0 || export.audioSampleRate > 768000) {
    add('$path.audioSampleRate', 'Audio sample rate must be greater than 0.');
  }
  if (export.audioChannels < 1 || export.audioChannels > 8) {
    add('$path.audioChannels', 'Audio channels must be between 1 and 8.');
  }
  final fileName = export.fileName;
  if (fileName != null && (fileName.trim().isEmpty || fileName.contains('/') || fileName.contains(r'\'))) {
    add('$path.fileName', 'Export file name must not be empty or contain path separators.');
  }
}

Set<String> _validateMedia(Project project, _AddIssue add) {
  final ids = <String>{};
  for (var i = 0; i < project.mediaSources.length; i++) {
    final media = project.mediaSources[i];
    final path = 'mediaSources[$i]';
    if (media.id.isEmpty) {
      add('$path.id', 'Media id must not be empty.');
    } else if (!_safeIdPattern.hasMatch(media.id)) {
      add('$path.id', 'Media id may only contain letters, digits, "_" and "-".');
    } else if (!ids.add(media.id)) {
      add('$path.id', 'Duplicate media id "${media.id}".');
    }
    if (media.name.trim().isEmpty) {
      add('$path.name', 'Media name must not be empty.');
    }
    if (media.sizeBytes < 0) {
      add('$path.sizeBytes', 'File size must not be negative.');
    }
    if (media.isCopied) {
      if (media.relativePath.trim().isEmpty) {
        add('$path.path', 'Copied media needs a path inside the project.');
      } else if (!_isSafeProjectRelativePath(media.relativePath)) {
        add('$path.path', 'Copied media path must be relative and stay inside the project folder.');
      }
    } else if ((media.originalPath ?? '').trim().isEmpty) {
      add('$path.originalPath', 'Referenced media needs the path of the original file.');
    }
    if (media.durationMs != null && media.durationMs! <= 0) {
      add('$path.durationMs', 'Duration must be greater than 0 when set.');
    }
    if (media.width != null && media.width! <= 0) {
      add('$path.width', 'Width must be greater than 0 when set.');
    }
    if (media.height != null && media.height! <= 0) {
      add('$path.height', 'Height must be greater than 0 when set.');
    }
    if (media.fps != null && (media.fps! <= 0 || media.fps! > 240)) {
      add('$path.fps', 'Frame rate must be greater than 0 and at most 240 when set.');
    }
    final checksum = media.checksum;
    if (checksum != null && !_sha256Pattern.hasMatch(checksum)) {
      add('$path.checksum', 'Checksum must be a lowercase SHA-256 hex digest.');
    }
    final thumbnail = media.thumbnailPath;
    if (thumbnail != null && thumbnail.isNotEmpty && !_isSafeProjectRelativePath(thumbnail)) {
      add('$path.thumbnailPath', 'Thumbnail path must be relative and stay inside the project folder.');
    }
  }
  return ids;
}

void _validateTracks(Project project, Set<String> mediaIds, _AddIssue add) {
  final trackIds = <String>{};
  final clipIds = <String>{};

  for (var t = 0; t < project.tracks.length; t++) {
    final track = project.tracks[t];
    final path = 'tracks[$t]';
    if (track.id.isEmpty) {
      add('$path.id', 'Track id must not be empty.');
    } else if (!trackIds.add(track.id)) {
      add('$path.id', 'Duplicate track id "${track.id}".');
    }
    if (track.name.trim().isEmpty) {
      add('$path.name', 'Track name must not be empty.');
    }
    if (track.volume < 0 || track.volume > 2) {
      add('$path.volume', 'Track volume must be between 0 and 2.');
    }
    final height = track.height;
    if (height != null && (height < 24 || height > 600)) {
      add('$path.height', 'Track height must be between 24 and 600.');
    }

    final trackClipIds = <String>{};
    for (var c = 0; c < track.clips.length; c++) {
      final clip = track.clips[c];
      final clipPath = '$path.clips[$c]';
      trackClipIds.add(clip.id);
      if (clip.id.isEmpty) {
        add('$clipPath.id', 'Clip id must not be empty.');
      } else if (!clipIds.add(clip.id)) {
        add('$clipPath.id', 'Duplicate clip id "${clip.id}".');
      }
      final sourceRef = clip.sourceRef;
      if (sourceRef != null && !mediaIds.contains(sourceRef)) {
        add('$clipPath.sourceRef', 'Clip refers to unknown media "$sourceRef".');
      }
      if (clip.durationMs <= 0) {
        add('$clipPath.durationMs', 'Clip duration must be greater than 0.');
      }
      if (clip.timelineStartMs < 0) {
        add('$clipPath.timelineStartMs', 'Clip start on the timeline must not be negative.');
      }
      if (clip.startInSourceMs < 0) {
        add('$clipPath.startInSourceMs', 'Clip in-point must not be negative.');
      }
      if (clip.speed <= 0 || clip.speed > 100) {
        add('$clipPath.speed', 'Clip speed must be greater than 0 and at most 100.');
      }
      if (clip.volume < 0 || clip.volume > 2) {
        add('$clipPath.volume', 'Clip volume must be between 0 and 2.');
      }
      if (clip.opacity < 0 || clip.opacity > 1) {
        add('$clipPath.opacity', 'Clip opacity must be between 0 and 1.');
      }
      _validateTransform(clip.transform, '$clipPath.transform', add);
      _validateKeyframes(clip.keyframes, '$clipPath.keyframes', add);
      _validateEffects(clip.effects, '$clipPath.effects', add);
      final color = clip.color;
      if (color != null) _validateColor(color, '$clipPath.color', add);
      final textStyle = clip.textStyle;
      if (textStyle != null) _validateTextStyle(textStyle, '$clipPath.textStyle', add);
      final subtitleStyle = clip.subtitleStyle;
      if (subtitleStyle != null) {
        _validateSubtitleStyle(subtitleStyle, '$clipPath.subtitleStyle', add);
      }
    }

    _validateEffects(track.effects, '$path.effects', add);
    _validateKeyframes(track.keyframes, '$path.keyframes', add);
    _validateTransitions(track.transitions, trackClipIds, '$path.transitions', add);
  }
}

void _validateTransform(ClipTransform transform, String path, _AddIssue add) {
  if (!transform.positionX.isFinite || !transform.positionY.isFinite) {
    add(path, 'Position must be a finite number.');
  }
  if (transform.scaleX <= 0 ||
      transform.scaleY <= 0 ||
      transform.scaleX > 100 ||
      transform.scaleY > 100) {
    add('$path.scale', 'Scale must be greater than 0 and at most 100.');
  }
  if (transform.anchorX < 0 || transform.anchorX > 1 || transform.anchorY < 0 || transform.anchorY > 1) {
    add('$path.anchor', 'Anchor must be between 0 and 1.');
  }
  final crop = transform.crop;
  for (final entry in {
    'left': crop.left,
    'top': crop.top,
    'right': crop.right,
    'bottom': crop.bottom,
  }.entries) {
    if (entry.value < 0 || entry.value > 1) {
      add('$path.crop.${entry.key}', 'Crop values must be between 0 and 1.');
    }
  }
  if (crop.left + crop.right >= 1) {
    add('$path.crop', 'Left and right crop must leave some visible width.');
  }
  if (crop.top + crop.bottom >= 1) {
    add('$path.crop', 'Top and bottom crop must leave some visible height.');
  }
}

void _validateKeyframes(List<Keyframe> keyframes, String path, _AddIssue add) {
  final ids = <String>{};
  for (var i = 0; i < keyframes.length; i++) {
    final keyframe = keyframes[i];
    final itemPath = '$path[$i]';
    if (keyframe.id.isEmpty) {
      add('$itemPath.id', 'Keyframe id must not be empty.');
    } else if (!ids.add(keyframe.id)) {
      add('$itemPath.id', 'Duplicate keyframe id "${keyframe.id}".');
    }
    if (keyframe.timeMs < 0) {
      add('$itemPath.timeMs', 'Keyframe time must not be negative.');
    }
    if (keyframe.property.trim().isEmpty) {
      add('$itemPath.property', 'Keyframe property must not be empty.');
    }
    if (keyframe.interpolation == KeyframeInterpolation.bezier) {
      final b = keyframe.bezier;
      if (b.length != 4) {
        add('$itemPath.bezier', 'Bezier keyframes need exactly 4 control values.');
      } else {
        if (b[0] < 0 || b[0] > 1 || b[2] < 0 || b[2] > 1) {
          add('$itemPath.bezier', 'Bezier x control points must be between 0 and 1.');
        }
      }
    }
  }
}

void _validateEffects(List<EffectInstance> effects, String path, _AddIssue add) {
  final ids = <String>{};
  for (var i = 0; i < effects.length; i++) {
    final effect = effects[i];
    final itemPath = '$path[$i]';
    if (effect.id.isEmpty) {
      add('$itemPath.id', 'Effect id must not be empty.');
    } else if (!ids.add(effect.id)) {
      add('$itemPath.id', 'Duplicate effect id "${effect.id}".');
    }
    if (effect.effectType.trim().isEmpty) {
      add('$itemPath.type', 'Effect type must not be empty.');
    }
    final start = effect.startMs;
    final end = effect.endMs;
    if (start != null && start < 0) {
      add('$itemPath.startMs', 'Effect start must not be negative.');
    }
    if (end != null && end < 0) {
      add('$itemPath.endMs', 'Effect end must not be negative.');
    }
    if (start != null && end != null && end <= start) {
      add('$itemPath.endMs', 'Effect end must be after its start.');
    }
  }
}

void _validateTransitions(
  List<TransitionInstance> transitions,
  Set<String>? trackClipIds,
  String path,
  _AddIssue add,
) {
  final ids = <String>{};
  for (var i = 0; i < transitions.length; i++) {
    final transition = transitions[i];
    final itemPath = '$path[$i]';
    if (transition.id.isEmpty) {
      add('$itemPath.id', 'Transition id must not be empty.');
    } else if (!ids.add(transition.id)) {
      add('$itemPath.id', 'Duplicate transition id "${transition.id}".');
    }
    if (transition.transitionType.trim().isEmpty) {
      add('$itemPath.type', 'Transition type must not be empty.');
    }
    if (transition.durationMs <= 0) {
      add('$itemPath.durationMs', 'Transition duration must be greater than 0.');
    }
    if (transition.fromClipId == transition.toClipId) {
      add('$itemPath.toClipId', 'A transition needs two different clips.');
    }
    if (transition.fromClipId.isEmpty || transition.toClipId.isEmpty) {
      add('$itemPath.fromClipId', 'Transition clip references must not be empty.');
    } else if (trackClipIds != null) {
      if (!trackClipIds.contains(transition.fromClipId)) {
        add('$itemPath.fromClipId', 'Transition refers to an unknown clip "${transition.fromClipId}".');
      }
      if (!trackClipIds.contains(transition.toClipId)) {
        add('$itemPath.toClipId', 'Transition refers to an unknown clip "${transition.toClipId}".');
      }
    }
  }
}

void _validateColor(ColorAdjustments color, String path, _AddIssue add) {
  void range(String field, double value, double min, double max) {
    if (value < min || value > max) {
      add('$path.$field', 'Must be between $min and $max.');
    }
  }

  range('exposure', color.exposure, -5, 5);
  range('contrast', color.contrast, -1, 1);
  range('saturation', color.saturation, -1, 1);
  range('temperature', color.temperature, -1, 1);
  range('tint', color.tint, -1, 1);
  range('highlights', color.highlights, -1, 1);
  range('shadows', color.shadows, -1, 1);
  range('vibrance', color.vibrance, -1, 1);
  range('fade', color.fade, 0, 1);
  range('vignette', color.vignette, 0, 1);
  range('sharpen', color.sharpen, 0, 1);
  range('lutStrength', color.lutStrength, 0, 1);
  final lutId = color.lutId;
  if (lutId != null && lutId.trim().isEmpty) {
    add('$path.lutId', 'Look-up table id must not be empty when set.');
  }
}

void _validateTextStyle(TextStyleSpec style, String path, _AddIssue add) {
  if (style.fontSize <= 0 || style.fontSize > 500) {
    add('$path.fontSize', 'Font size must be greater than 0 and at most 500.');
  }
  _validateFontWeight(style.fontWeight, '$path.fontWeight', add);
  _validateColorString(style.color, '$path.color', add);
  final background = style.backgroundColor;
  if (background != null) _validateColorString(background, '$path.backgroundColor', add);
  final strokeColor = style.strokeColor;
  if (strokeColor != null) _validateColorString(strokeColor, '$path.strokeColor', add);
  if (style.lineHeight < 0.5 || style.lineHeight > 4) {
    add('$path.lineHeight', 'Line height must be between 0.5 and 4.');
  }
  if (style.letterSpacing < -20 || style.letterSpacing > 100) {
    add('$path.letterSpacing', 'Letter spacing must be between -20 and 100.');
  }
  if (style.strokeWidth < 0 || style.strokeWidth > 50) {
    add('$path.strokeWidth', 'Stroke width must be between 0 and 50.');
  }
  if (style.fontFamily != null && style.fontFamily!.trim().isEmpty) {
    add('$path.fontFamily', 'Font family must not be empty when set.');
  }
}

void _validateSubtitleStyle(SubtitleStyleSpec style, String path, _AddIssue add) {
  if (style.fontSize <= 0 || style.fontSize > 500) {
    add('$path.fontSize', 'Font size must be greater than 0 and at most 500.');
  }
  _validateFontWeight(style.fontWeight, '$path.fontWeight', add);
  _validateColorString(style.color, '$path.color', add);
  _validateColorString(style.outlineColor, '$path.outlineColor', add);
  _validateColorString(style.backgroundColor, '$path.backgroundColor', add);
  _validateColorString(style.shadowColor, '$path.shadowColor', add);
  _validateColorString(style.karaokeHighlightColor, '$path.karaokeHighlightColor', add);
  if (style.shadow < 0 || style.shadow > 50) {
    add('$path.shadow', 'Shadow size must be between 0 and 50.');
  }
  if (style.outlineWidth < 0 || style.outlineWidth > 50) {
    add('$path.outlineWidth', 'Outline width must be between 0 and 50.');
  }
  if (style.marginVertical < 0 || style.marginVertical > 0.5) {
    add('$path.marginVertical', 'Vertical margin must be between 0 and 0.5.');
  }
  if (style.maxLines < 1 || style.maxLines > SubtitleStyleSpec.maxAllowedLines) {
    add('$path.maxLines', 'Maximum lines must be between 1 and ${SubtitleStyleSpec.maxAllowedLines}.');
  }
  if (style.fontFamily != null && style.fontFamily!.trim().isEmpty) {
    add('$path.fontFamily', 'Font family must not be empty when set.');
  }
}

void _validateExtensions(ProjectExtensions extensions, _AddIssue add) {
  _validateEffects(extensions.effects, 'extensions.effects', add);
  _validateKeyframes(extensions.keyframes, 'extensions.keyframes', add);
  _validateTransitions(extensions.transitions, null, 'extensions.transitions', add);
  _validateColor(extensions.color.master, 'extensions.color.master', add);

  final audio = extensions.audio;
  if (audio.masterVolume < 0 || audio.masterVolume > 2) {
    add('extensions.audio.masterVolume', 'Master volume must be between 0 and 2.');
  }
  if (audio.sampleRate <= 0 || audio.sampleRate > 768000) {
    add('extensions.audio.sampleRate', 'Sample rate must be greater than 0.');
  }
  if (audio.channels < 1 || audio.channels > 8) {
    add('extensions.audio.channels', 'Channels must be between 1 and 8.');
  }
  if (audio.targetLufs < -60 || audio.targetLufs > 0) {
    add('extensions.audio.targetLufs', 'Target loudness must be between -60 and 0 LUFS.');
  }
  if (audio.duckingAmountDb < -60 || audio.duckingAmountDb > 0) {
    add('extensions.audio.duckingAmountDb', 'Ducking amount must be between -60 and 0 dB.');
  }
  if (audio.duckingAttackMs < 0.01 || audio.duckingAttackMs > 2000) {
    add('extensions.audio.duckingAttackMs', 'Ducking attack must be between 0.01 and 2000 ms.');
  }
  if (audio.duckingReleaseMs < 0.01 || audio.duckingReleaseMs > 9000) {
    add('extensions.audio.duckingReleaseMs', 'Ducking release must be between 0.01 and 9000 ms.');
  }
  if (audio.duckingThresholdDb < -60 || audio.duckingThresholdDb > 0) {
    add('extensions.audio.duckingThresholdDb', 'Ducking threshold must be between -60 and 0 dB.');
  }
  if (extensions.color.workingColorSpace.trim().isEmpty) {
    add('extensions.color.workingColorSpace', 'Working color space must not be empty.');
  }

  extensions.textStyles.forEach((name, style) {
    if (name.trim().isEmpty) {
      add('extensions.textStyles', 'Text style names must not be empty.');
    }
    _validateTextStyle(style, 'extensions.textStyles.$name', add);
  });
  extensions.subtitleStyles.forEach((name, style) {
    if (name.trim().isEmpty) {
      add('extensions.subtitleStyles', 'Subtitle style names must not be empty.');
    }
    _validateSubtitleStyle(style, 'extensions.subtitleStyles.$name', add);
  });
}

void _validateFontWeight(int weight, String path, _AddIssue add) {
  if (weight < 100 || weight > 900 || weight % 100 != 0) {
    add(path, 'Font weight must be a multiple of 100 between 100 and 900.');
  }
}

void _validateColorString(String value, String path, _AddIssue add) {
  if (!_hexColorPattern.hasMatch(value)) {
    add(path, 'Color must be a hex string like #RRGGBB or #AARRGGBB.');
  }
}

bool _isSafeProjectRelativePath(String value) {
  if (value.trim().isEmpty) return false;
  if (_absolutePathPattern.hasMatch(value)) return false;
  final segments = value.split(RegExp(r'[\\/]'));
  return !segments.contains('..');
}
