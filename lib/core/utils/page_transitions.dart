import 'package:flutter/material.dart';

/// Shared page transition used by the app router.
///
/// Keeps navigation consistent across screens: a short fade plus a small
/// upward slide, with a eased curve.
class AppPageTransitions {
  const AppPageTransitions._();

  static PageRouteBuilder<T> fadeSlide<T>({
    required Widget child,
    Duration duration = const Duration(milliseconds: 220),
  }) {
    return PageRouteBuilder<T>(
      pageBuilder: (_, __, ___) => child,
      transitionDuration: duration,
      transitionsBuilder: (_, animation, __, child) {
        final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(begin: const Offset(0, 0.03), end: Offset.zero).animate(curved),
            child: child,
          ),
        );
      },
    );
  }
}
