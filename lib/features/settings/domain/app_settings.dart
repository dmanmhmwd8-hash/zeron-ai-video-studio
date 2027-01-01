import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';

/// Languages of the studio UI. Arabic is the primary language.
enum AppLanguage {
  ar('ar'),
  en('en');

  const AppLanguage(this.code);

  /// Language code used by `flutter_localizations` and `intl`.
  final String code;

  static AppLanguage fromCode(String? code) {
    for (final language in AppLanguage.values) {
      if (language.code == code) return language;
    }
    return AppLanguage.ar;
  }
}

/// User preferences stored outside the project folders.
class AppSettings {
  const AppSettings({
    this.language = AppLanguage.ar,
    this.accent = AccentChoice.violet,
    this.onboardingSeen = false,
    this.styleProfileId,
  });

  static const AppSettings defaults = AppSettings();

  final AppLanguage language;
  final AccentChoice accent;
  final bool onboardingSeen;

  /// Id of the learned local style profile (Phase 13), or null when no style
  /// profile is learned. The profile itself lives on disk in the app data
  /// folder; this key only points at it and is cleared on deletion.
  final String? styleProfileId;

  AppSettings copyWith({
    AppLanguage? language,
    AccentChoice? accent,
    bool? onboardingSeen,
    String? styleProfileId,
    bool clearStyleProfile = false,
  }) {
    return AppSettings(
      language: language ?? this.language,
      accent: accent ?? this.accent,
      onboardingSeen: onboardingSeen ?? this.onboardingSeen,
      styleProfileId: clearStyleProfile ? null : (styleProfileId ?? this.styleProfileId),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AppSettings &&
      other.language == language &&
      other.accent == accent &&
      other.onboardingSeen == onboardingSeen &&
      other.styleProfileId == styleProfileId;

  @override
  int get hashCode => Object.hash(language, accent, onboardingSeen, styleProfileId);
}
