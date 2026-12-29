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
  });

  static const AppSettings defaults = AppSettings();

  final AppLanguage language;
  final AccentChoice accent;
  final bool onboardingSeen;

  AppSettings copyWith({
    AppLanguage? language,
    AccentChoice? accent,
    bool? onboardingSeen,
  }) {
    return AppSettings(
      language: language ?? this.language,
      accent: accent ?? this.accent,
      onboardingSeen: onboardingSeen ?? this.onboardingSeen,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AppSettings &&
      other.language == language &&
      other.accent == accent &&
      other.onboardingSeen == onboardingSeen;

  @override
  int get hashCode => Object.hash(language, accent, onboardingSeen);
}
