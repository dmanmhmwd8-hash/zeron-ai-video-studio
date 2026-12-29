import 'package:flutter/material.dart';

/// ZERON logo as a custom-painted widget. Painted rather than an SVG so the
/// app ships no extra asset and the logo scales crisply at every size.
class ZeronLogo extends StatelessWidget {
  const ZeronLogo({super.key, this.size = 40, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ZeronLogoPainter(color: color ?? Theme.of(context).colorScheme.primary),
      ),
    );
  }
}

class _ZeronLogoPainter extends CustomPainter {
  _ZeronLogoPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    // Outer ring.
    canvas.drawCircle(Offset(size.width / 2, size.height / 2), size.width * 0.46, paint);
    // Inner cutout.
    final cutout = Paint()..blendMode = BlendMode.clear;
    canvas.drawCircle(Offset(size.width / 2, size.height / 2), size.width * 0.22, cutout);
    // Accent dot.
    canvas.drawCircle(Offset(size.width * 0.72, size.height * 0.28), size.width * 0.10, paint);
  }

  @override
  bool shouldRepaint(covariant _ZeronLogoPainter oldDelegate) => oldDelegate.color != color;
}
