import 'package:zeron_ai_video_studio/features/media/application/media_import_engine.dart';
import 'package:zeron_ai_video_studio/features/media/data/media_permission_gate.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/aspect_ratio.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/media_source.dart';
import 'package:zeron_ai_video_studio/features/projects/domain/resolution.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// Maps domain values to localized labels from the ARB files.
extension L10nLabels on AppLocalizations {
  String aspectRatioPresetLabel(AspectRatioPreset preset) => switch (preset) {
    AspectRatioPreset.portrait9x16 => ratio9x16,
    AspectRatioPreset.landscape16x9 => ratio16x9,
    AspectRatioPreset.square1x1 => ratio1x1,
    AspectRatioPreset.portrait4x5 => ratio4x5,
    AspectRatioPreset.cinema21x9 => ratio21x9,
    AspectRatioPreset.custom => ratioCustom,
  };

  String aspectRatioOrientationLabel(AspectRatioSpec spec) {
    if (spec.isSquare) return ratioOrientationSquare;
    return spec.isLandscape ? ratioOrientationLandscape : ratioOrientationPortrait;
  }

  String resolutionPresetLabel(ResolutionPreset preset) => switch (preset) {
    ResolutionPreset.p480 => res480p,
    ResolutionPreset.p720 => res720p,
    ResolutionPreset.p1080 => res1080p,
    ResolutionPreset.p1440 => res1440p,
    ResolutionPreset.p4k => res4k,
    ResolutionPreset.custom => '${preset.shortEdge}',
  };

  /// Media type used after "access to your ..." in permission messages.
  String mediaTypeAccessLabel(MediaType type) => switch (type) {
    MediaType.video => mediaTypeVideo,
    MediaType.image => mediaTypeImage,
    MediaType.audio => mediaTypeAudio,
  };

  /// Short badge label for one media item.
  String mediaTypeBadgeLabel(MediaType type) => switch (type) {
    MediaType.video => mediaTypeVideoLabel,
    MediaType.image => mediaTypeImageLabel,
    MediaType.audio => mediaTypeAudioLabel,
  };

  String importStageLabel(ImportStage stage) => switch (stage) {
    ImportStage.copying => mediaStageCopy,
    ImportStage.analyzing => mediaStageAnalyze,
    ImportStage.thumbnail => mediaStageThumbnail,
    ImportStage.checksum => mediaStageChecksum,
    ImportStage.finalizing => mediaStageFinalize,
  };

  String importFailureReasonLabel(ImportFailureReason reason) => switch (reason) {
    ImportFailureReason.unsupportedType => mediaImportReasonUnsupported,
    ImportFailureReason.sourceMissing => mediaImportReasonSourceMissing,
    ImportFailureReason.readFailed => mediaImportReasonReadFailed,
    ImportFailureReason.storageError => mediaImportReasonStorageError,
    ImportFailureReason.toolMissing => 'FFmpeg or FFprobe is missing',
  };

  String permissionStatusLabel(MediaAccessStatus status) => switch (status) {
    MediaAccessStatus.granted => settingsPermissionGranted,
    MediaAccessStatus.limited => settingsPermissionLimited,
    MediaAccessStatus.denied => settingsPermissionDenied,
    MediaAccessStatus.permanentlyDenied => settingsPermissionPermanentlyDenied,
    MediaAccessStatus.restricted => settingsPermissionRestricted,
    MediaAccessStatus.notDetermined => settingsPermissionNotDetermined,
  };
}
