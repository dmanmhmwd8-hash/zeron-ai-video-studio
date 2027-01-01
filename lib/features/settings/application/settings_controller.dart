import 'package:flutter/foundation.dart';

import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/features/settings/data/settings_store.dart';
import 'package:zeron_ai_video_studio/features/settings/domain/app_settings.dart';

/// Holds the live [AppSettings]. Changing language or accent rebuilds the
/// whole app, and every change is written to the store immediately.
class SettingsController extends ChangeNotifier {
  SettingsController({required this.store, AppSettings initial = AppSettings.defaults})
    : _settings = initial;

  final SettingsStore store;
  AppSettings _settings;
  Object? _lastSaveError;

  AppSettings get settings => _settings;
  AppLanguage get language => _settings.language;
  AccentChoice get accent => _settings.accent;
  bool get onboardingSeen => _settings.onboardingSeen;

  /// Error of the most recent failed save, if any.
  Object? get lastSaveError => _lastSaveError;

  /// Loads settings from the store. Falls back to the defaults on error.
  Future<void> load() async {
    try {
      _settings = await store.load();
      _lastSaveError = null;
    } catch (error) {
      _lastSaveError = error;
    }
    notifyListeners();
  }

  Future<void> setLanguage(AppLanguage language) => _update(_settings.copyWith(language: language));

  Future<void> setAccent(AccentChoice accent) => _update(_settings.copyWith(accent: accent));

  Future<void> completeOnboarding() => _update(_settings.copyWith(onboardingSeen: true));

  Future<void> resetOnboarding() => _update(_settings.copyWith(onboardingSeen: false));

  /// Points settings at the learned style profile, or clears the pointer when
  /// [id] is null (the profile was deleted).
  Future<void> setStyleProfile(String? id) => _update(
    id == null
        ? _settings.copyWith(clearStyleProfile: true)
        : _settings.copyWith(styleProfileId: id),
  );

  Future<void> _update(AppSettings next) async {
    if (next == _settings) return;
    _settings = next;
    _lastSaveError = null;
    notifyListeners();
    try {
      await store.save(next);
    } catch (error) {
      // The UI keeps working with the in-memory value; report the failure.
      _lastSaveError = error;
      notifyListeners();
    }
  }
}
