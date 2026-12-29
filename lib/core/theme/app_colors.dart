import 'package:material_ui/material_ui.dart';

/// Raw color values of the ZERON dark studio look.
///
/// The palette is near-black with dark grey surfaces and one consistent
/// accent (violet by default). Screens must use these tokens instead of
/// literal colors.
abstract final class AppColors {
  static const Color background = Color(0xFF07070C);
  static const Color surface = Color(0xFF101018);
  static const Color surfaceHigh = Color(0xFF16161F);
  static const Color surfaceHighest = Color(0xFF1E1E2A);
  static const Color outline = Color(0xFF2B2B3A);
  static const Color outlineSoft = Color(0xFF1F1F2B);

  static const Color textPrimary = Color(0xFFF4F4FA);
  static const Color textSecondary = Color(0xFFA6A6BC);
  static const Color textTertiary = Color(0xFF74748D);

  static const Color success = Color(0xFF34D399);
  static const Color warning = Color(0xFFFBBF24);
  static const Color error = Color(0xFFF87171);
  static const Color info = Color(0xFF60A5FA);

  static const Color scrim = Color(0xCC000000);

  /// Timeline playhead. A warm pink that stands out on every track colour.
  static const Color playhead = Color(0xFFFF6B8B);
}

/// Selectable accent colors. Violet is the brand accent; the others keep the
/// same roles so every screen stays consistent.
enum AccentChoice { violet, blue, cyan }

/// Color roles for one accent choice.
class AccentColors {
  const AccentColors({
    required this.primary,
    required this.secondary,
    required this.deep,
    required this.glow,
  });

  final Color primary;
  final Color secondary;
  final Color deep;
  final Color glow;

  List<Color> get gradient => [primary, secondary];
}

extension AccentChoiceColors on AccentChoice {
  AccentColors get colors => switch (this) {
    AccentChoice.violet => const AccentColors(
      primary: Color(0xFF8B5CF6),
      secondary: Color(0xFFC4B5FD),
      deep: Color(0xFF5B21B6),
      glow: Color(0x408B5CF6),
    ),
    AccentChoice.blue => const AccentColors(
      primary: Color(0xFF3B82F6),
      secondary: Color(0xFF93C5FD),
      deep: Color(0xFF1D4ED8),
      glow: Color(0x403B82F6),
    ),
    AccentChoice.cyan => const AccentColors(
      primary: Color(0xFF06B6D4),
      secondary: Color(0xFF67E8F9),
      deep: Color(0xFF0E7490),
      glow: Color(0x4006B6D4),
    ),
  };
}
