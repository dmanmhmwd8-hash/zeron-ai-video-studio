/// Layout and motion tokens shared by every screen.
abstract final class AppSpacing {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;
}

/// Corner radii. Cards are softly rounded, pills are fully round.
abstract final class AppRadius {
  static const double sm = 10;
  static const double md = 14;
  static const double lg = 20;
  static const double xl = 28;
  static const double pill = 999;
}

/// Animation durations. Short and calm so the app feels smooth, never busy.
abstract final class AppMotion {
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration medium = Duration(milliseconds: 280);
  static const Duration slow = Duration(milliseconds: 520);
  static const Duration splashHold = Duration(milliseconds: 2100);
}

/// Breakpoints for responsive layouts.
abstract final class AppBreakpoints {
  static const double compact = 600;
  static const double medium = 960;
  static const double expanded = 1280;
  static const double maxContentWidth = 1120;
}

/// Common widget sizes.
abstract final class AppSizes {
  static const double thumbnailSmall = 56;
  static const double thumbnailMedium = 84;
  static const double thumbnailLarge = 112;
  static const double iconSm = 18;
  static const double iconMd = 22;
  static const double iconLg = 28;
  static const double buttonHeight = 52;
}
