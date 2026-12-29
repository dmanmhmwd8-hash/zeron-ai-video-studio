import 'package:material_ui/material_ui.dart';

import 'package:zeron_ai_video_studio/core/theme/app_colors.dart';

/// The ZERON mark: a rounded square with the accent gradient and a bold "Z".
///
/// Drawn in code so it stays sharp at every size and needs no image asset.
class ZeronLogo extends StatelessWidget {
  const ZeronLogo({super.key, this.size = 48, this.accent = AccentChoice.violet});

  final double size;
  final AccentChoice accent;

  @override
  Widget build(BuildContext context) {
    final colors = accent.colors;
    return Semantics(
      label: 'ZERON',
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * 0.28),
          gradient: LinearGradient(
            begin: AlignmentDirectional.topStart,
            end: AlignmentDirectional.bottomEnd,
            colors: [colors.secondary, colors.primary, colors.deep],
          ),
          boxShadow: [
            BoxShadow(color: colors.glow, blurRadius: size * 0.45, offset: const Offset(0, 6)),
          ],
        ),
        child: CustomPaint(painter: _ZeronMarkPainter(size: size)),
      ),
    );
  }
}

class _ZeronMarkPainter extends CustomPainter {
  const _ZeronMarkPainter({required this.size});

  final double size;

  @override
  void paint(Canvas canvas, Size canvasSize) {
    final stroke = size * 0.105;
    final inset = size * 0.27;
    final left = inset;
    final right = size - inset;
    final top = size * 0.29;
    final bottom = size * 0.71;

    final path = Path()
      ..moveTo(right, top)
      ..lineTo(left, top)
      ..lineTo(right, bottom)
      ..lineTo(left, bottom);

    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, paint);

    // Small spark dot that hints at the "AI" side of the studio.
    final dotPaint = Paint()..color = Colors.white.withValues(alpha: 0.9);
    canvas.drawCircle(Offset(size * 0.79, size * 0.2), size * 0.045, dotPaint);
  }

  @override
  bool shouldRepaint(_ZeronMarkPainter oldDelegate) => oldDelegate.size != size;
}

/// Logo mark plus the wordmark and the brand line.
class ZeronLogoLockup extends StatelessWidget {
  const ZeronLogoLockup({
    super.key,
    this.accent = AccentChoice.violet,
    this.logoSize = 44,
    this.title = 'ZERON',
    this.subtitle,
    this.compact = false,
  });

  final AccentChoice accent;
  final double logoSize;
  final String title;
  final String? subtitle;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ZeronLogo(size: logoSize, accent: accent),
        const SizedBox(width: 12),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 3.2,
                  height: 1.1,
                ),
              ),
              if (subtitle != null && !compact)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
