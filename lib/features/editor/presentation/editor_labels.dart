import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:zeron_ai_video_studio/features/projects/domain/timeline_models.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// Localized name of a track type.
String trackTypeLabel(AppLocalizations l10n, TrackType type) => switch (type) {
  TrackType.video => l10n.editorTrackVideo,
  TrackType.audio => l10n.editorTrackAudio,
  TrackType.image => l10n.editorTrackImage,
  TrackType.text => l10n.editorTrackText,
  TrackType.subtitle => l10n.editorTrackSubtitle,
  TrackType.overlay => l10n.editorTrackOverlay,
  TrackType.effect => l10n.editorTrackEffect,
  TrackType.pictureInPicture => l10n.editorTrackPip,
};

/// Icon of a track type (also drawn in the canvas track headers).
IconData trackTypeIcon(TrackType type) => switch (type) {
  TrackType.video => Symbols.movie_rounded,
  TrackType.audio => Symbols.music_note_rounded,
  TrackType.image => Symbols.image_rounded,
  TrackType.text => Symbols.title_rounded,
  TrackType.subtitle => Symbols.subtitles_rounded,
  TrackType.overlay => Symbols.layers_rounded,
  TrackType.effect => Symbols.auto_awesome_rounded,
  TrackType.pictureInPicture => Symbols.picture_in_picture_alt_rounded,
};

/// "m:ss.d" clock used by the player readout and the clip inspector.
String formatEditorTime(int ms) {
  final safe = ms < 0 ? 0 : ms;
  final totalSeconds = safe ~/ 1000;
  final minutes = totalSeconds ~/ 60;
  final seconds = totalSeconds % 60;
  final tenths = (safe % 1000) ~/ 100;
  return '$minutes:${seconds.toString().padLeft(2, '0')}.$tenths';
}

/// Label of a ruler tick for the given step, for example `0:05` or `0:02.5`.
String formatRulerLabel(int ms, int stepMs) {
  final safe = ms < 0 ? 0 : ms;
  final totalSeconds = safe ~/ 1000;
  final minutes = totalSeconds ~/ 60;
  final seconds = totalSeconds % 60;
  if (stepMs >= 1000) {
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
  final frac = safe % 1000;
  if (stepMs >= 500) {
    return '$minutes:${seconds.toString().padLeft(2, '0')}.${frac ~/ 100}';
  }
  return '$minutes:${seconds.toString().padLeft(2, '0')}.${(frac ~/ 10).toString().padLeft(2, '0')}';
}

/// Compact speed text: 0.5, 1, 1.5, 2.
String formatSpeed(double speed) {
  if ((speed - speed.roundToDouble()).abs() < 0.001) return speed.round().toString();
  var text = speed.toStringAsFixed(2);
  while (text.endsWith('0')) {
    text = text.substring(0, text.length - 1);
  }
  if (text.endsWith('.')) text = text.substring(0, text.length - 1);
  return text;
}

final RegExp _rtlChars = RegExp(r'[\u0590-\u08FF]');

/// Text direction for one label: right-to-left when it starts with a
/// right-to-left character.
TextDirection textDirectionFor(String text) {
  if (text.isEmpty) return TextDirection.ltr;
  final first = text.trimLeft().isEmpty ? text[0] : text.trimLeft()[0];
  return _rtlChars.hasMatch(first) ? TextDirection.rtl : TextDirection.ltr;
}

/// Dialog helper: picks the localized message for a rejected timeline edit.
String editErrorText(AppLocalizations l10n, String? code) => switch (code) {
  'cannot_split' => l10n.editorSplitNothing,
  'track_locked' => l10n.editorTrackLockedMessage,
  'overlap_not_allowed' => l10n.editorOverlapNotAllowed,
  _ => l10n.editorEditFailed,
};

/// Parses a `#RRGGBB` or `#AARRGGBB` colour from a style spec.
Color? parseSpecColor(String? hex) {
  if (hex == null) return null;
  var value = hex.trim();
  if (value.startsWith('#')) value = value.substring(1);
  if (value.length == 6) value = 'FF$value';
  if (value.length != 8) return null;
  final parsed = int.tryParse(value, radix: 16);
  return parsed == null ? null : Color(parsed);
}
