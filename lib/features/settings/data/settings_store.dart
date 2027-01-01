import 'package:shared_preferences/shared_preferences.dart';

import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/features/settings/domain/app_settings.dart';

/// Persists [AppSettings].
abstract interface class SettingsStore {
  Future<AppSettings> load();

  Future<void> save(AppSettings settings);
}

/// Real store backed by `shared_preferences`.
class SharedPreferencesSettingsStore implements SettingsStore {
  SharedPreferencesSettingsStore(this._preferences);

  static const String _languageKey = 'zeron.settings.language';
  static const String _accentKey = 'zeron.settings.accent';
  static const String _onboardingKey = 'zeron.settings.onboardingSeen';

  /// Settings key that points at the learned style profile (Phase 13).
  /// Public so tests can prove the key is removed when the profile is deleted.
  static const String styleProfileKey = 'zeron.settings.styleProfileId';

  final SharedPreferences _preferences;

  @override
  Future<AppSettings> load() async {
    final language = AppLanguage.fromCode(_preferences.getString(_languageKey));
    final accentName = _preferences.getString(_accentKey);
    var accent = AccentChoice.violet;
    for (final choice in AccentChoice.values) {
      if (choice.name == accentName) accent = choice;
    }
    return AppSettings(
      language: language,
      accent: accent,
      onboardingSeen: _preferences.getBool(_onboardingKey) ?? false,
      styleProfileId: _preferences.getString(styleProfileKey),
    );
  }

  @override
  Future<void> save(AppSettings settings) async {
    await _preferences.setString(_languageKey, settings.language.code);
    await _preferences.setString(_accentKey, settings.accent.name);
    await _preferences.setBool(_onboardingKey, settings.onboardingSeen);
    final styleId = settings.styleProfileId;
    if (styleId == null) {
      await _preferences.remove(styleProfileKey);
    } else {
      await _preferences.setString(styleProfileKey, styleId);
    }
  }
}

/// In-memory store for tests and previews.
class InMemorySettingsStore implements SettingsStore {
  InMemorySettingsStore([this._settings = AppSettings.defaults]);

  AppSettings _settings;

  @override
  Future<AppSettings> load() async => _settings;

  @override
  Future<void> save(AppSettings settings) async {
    _settings = settings;
  }
}
