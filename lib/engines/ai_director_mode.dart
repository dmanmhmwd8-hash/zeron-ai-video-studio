/// Which engine produced a director plan.
enum DirectorMode {
  /// The local on-device model (Qwen3.5 4B or swapped variant).
  localModel,

  /// The deterministic rule-based fallback (used when the model is missing,
  /// too slow or out of memory).
  ruleBased,
}

/// Human-readable label for a director mode, used by the UI.
extension DirectorModeLabel on DirectorMode {
  String get arabicLabel =>
      this == DirectorMode.localModel ? 'النموذج المحلي' : 'القواعد (احتياطي)';

  String get englishLabel =>
      this == DirectorMode.localModel ? 'Local model' : 'Rule-based (fallback)';
}