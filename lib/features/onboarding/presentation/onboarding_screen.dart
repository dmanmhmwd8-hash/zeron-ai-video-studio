import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

import 'package:zeron_ai_video_studio/core/routing/app_routes.dart';
import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';
import 'package:zeron_ai_video_studio/core/theme/app_tokens.dart';
import 'package:zeron_ai_video_studio/core/widgets/zeron_logo.dart';
import 'package:zeron_ai_video_studio/features/settings/application/settings_controller.dart';
import 'package:zeron_ai_video_studio/l10n/generated/app_localizations.dart';

/// Three-page introduction shown once after the first launch.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _pageController = PageController();
  int _index = 0;
  bool _finishing = false;

  static const int _pageCount = 3;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    if (_finishing) return;
    setState(() => _finishing = true);
    await context.read<SettingsController>().completeOnboarding();
    if (!mounted) return;
    context.go(AppRoutes.home);
  }

  void _next() {
    if (_index >= _pageCount - 1) {
      _finish();
      return;
    }
    _pageController.nextPage(duration: AppMotion.medium, curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final accent = context.watch<SettingsController>().accent;
    final colors = accent.colors;
    final isLast = _index == _pageCount - 1;

    final pages = <_OnboardingPageData>[
      _OnboardingPageData(
        icon: Symbols.movie_creation_rounded,
        title: l10n.onboardingTitle1,
        body: l10n.onboardingBody1,
      ),
      _OnboardingPageData(
        icon: Symbols.perm_media,
        title: l10n.onboardingTitle2,
        body: l10n.onboardingBody2,
      ),
      _OnboardingPageData(
        icon: Symbols.shield_rounded,
        title: l10n.onboardingTitle3,
        body: l10n.onboardingBody3,
      ),
    ];

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              child: Row(
                children: [
                  ZeronLogoLockup(accent: accent, logoSize: 36, title: l10n.appNameShort, compact: true),
                  const Spacer(),
                  AnimatedOpacity(
                    opacity: isLast ? 0 : 1,
                    duration: AppMotion.fast,
                    child: TextButton(
                      onPressed: isLast || _finishing ? null : _finish,
                      style: TextButton.styleFrom(foregroundColor: AppColors.textSecondary),
                      child: Text(l10n.actionSkip),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _pageCount,
                onPageChanged: (index) => setState(() => _index = index),
                itemBuilder: (context, index) => _OnboardingPage(
                  data: pages[index],
                  accentColors: colors,
                  fontSize: MediaQuery.sizeOf(context).width >= AppBreakpoints.compact ? 30 : 24,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.sm, AppSpacing.xl, AppSpacing.xl),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Column(
                  children: [
                    Semantics(
                      label: l10n.onboardingPageLabel(_index + 1, _pageCount),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (var i = 0; i < _pageCount; i++)
                            AnimatedContainer(
                              duration: AppMotion.medium,
                              curve: Curves.easeOut,
                              margin: const EdgeInsets.symmetric(horizontal: 4),
                              width: i == _index ? 26 : 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: i == _index ? colors.primary : AppColors.outline,
                                borderRadius: BorderRadius.circular(AppRadius.pill),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _finishing ? null : _next,
                        child: Text(isLast ? l10n.actionGetStarted : l10n.actionNext),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      l10n.taglineSubtitle,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OnboardingPageData {
  const _OnboardingPageData({required this.icon, required this.title, required this.body});

  final IconData icon;
  final String title;
  final String body;
}

class _OnboardingPage extends StatelessWidget {
  const _OnboardingPage({required this.data, required this.accentColors, required this.fontSize});

  final _OnboardingPageData data;
  final AccentColors accentColors;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl, vertical: AppSpacing.md),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 132,
                height: 132,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [accentColors.primary.withValues(alpha: 0.28), AppColors.surfaceHigh],
                  ),
                  border: Border.all(color: accentColors.primary.withValues(alpha: 0.45)),
                  boxShadow: [BoxShadow(color: accentColors.glow, blurRadius: 36, offset: const Offset(0, 12))],
                ),
                child: Icon(data.icon, size: 56, color: accentColors.secondary),
              ),
              const SizedBox(height: AppSpacing.xxl),
              Text(
                data.title,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium?.copyWith(fontSize: fontSize, height: 1.25),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                data.body,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(color: AppColors.textSecondary, height: 1.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
