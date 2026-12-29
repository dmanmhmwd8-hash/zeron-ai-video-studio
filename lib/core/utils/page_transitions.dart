import 'package:flutter/material.dart';

/// Reusable page transitions for the app.
///
/// Phase 1 only: fade + slide. Other transitions land with their screens.
class AppPageTransitions {
  static const Duration duration = Duration(milliseconds: 240);
  static const Curve curve = Curves.easeOutCubic;

  static Widget fadeSlide(Widget child, Animation<double> animation) {
    final slide = Tween<Offset>(begin: const Offset(0, 0.04), end: Offset.zero).animate(
      CurvedAnimation(parent: animation, curve: curve),
    );
    final fade = CurvedAnimation(parent: animation, curve: Curves.easeOut);
    return SlideTransition(
      position: slide,
      child: FadeTransition(opacity: fade, child: child),
    );
  }
}
