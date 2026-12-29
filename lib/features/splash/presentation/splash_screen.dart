import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/widgets/zeron_logo.dart';
import 'package:zeron_ai_video_studio/features/settings/application/settings_controller.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// Animated brand screen. Sends the user to onboarding the first time and to
/// the home dashboard afterwards.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  );
  late final Animation<double> _logoScale = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0, 0.7, curve: Curves.easeOutBack),
  );
  late final Animation<double> _fade = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.15, 1, curve: Curves.easeOut),
  );
  Timer? _exitTimer;

  @override
  void initState() {
    super.initState();
    _controller.forward();
    _exitTimer = Timer(AppMotion.splashHold, _goNext);
  }

  void _goNext() {
    if (!mounted) return;
    final settings = context.read<SettingsController>();
    context.go(settings.onboardingSeen ? AppRoutes.home : AppRoutes.onboarding);
  }

  @override
  void dispose() {
    _exitTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final accent = context.watch<SettingsController>().accent;
    final colors = accent.colors;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Soft accent glow behind the mark.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0, -0.15),
                radius: 0.9,
                colors: [colors.glow, AppColors.background.withValues(alpha: 0)],
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ScaleTransition(
                      scale: _logoScale,
                      child: FadeTransition(
                        opacity: _controller,
                        child: ZeronLogo(size: 112, accent: accent),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    FadeTransition(
                      opacity: _fade,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.25),
                          end: Offset.zero,
                        ).animate(_fade),
                        child: Column(
                          children: [
                            Text(
                              l10n.appName,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleMedium?.copyWith(
                                letterSpacing: 2.6,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            Container(
                              width: 44,
                              height: 3,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(2),
                                gradient: LinearGradient(colors: colors.gradient),
                              ),
                            ),
                            const SizedBox(height: AppSpacing.md),
                            Text(
                              l10n.tagline,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              l10n.taglineSubtitle,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
