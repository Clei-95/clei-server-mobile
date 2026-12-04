import 'package:flutter/material.dart';

import '../theme.dart';

/// Cores fixas da marca (iguais ao ícone do app).
const brandStart = Color(0xFF14B8A6);
const brandEnd = Color(0xFF2563EB);

/// O "C" feito de gavetas de servidor, no espaço 0..100 (caixa 24..76 x 26..74).
Path _glyph() {
  RRect r(double x, double y, double w, double h, double rad) =>
      RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(rad));
  Path drawer(double y, double ledY, double slotY) => Path()
    ..fillType = PathFillType.evenOdd
    ..addRRect(r(24, y, 52, 15, 4.5))
    ..addOval(Rect.fromCircle(center: Offset(68, ledY), radius: 2.8))
    ..addRRect(r(47, slotY, 12, 3, 1.5));
  final spine = Path()..addRRect(r(24, 26, 17, 48, 4.5));
  return Path.combine(PathOperation.union, Path.combine(PathOperation.union, drawer(26, 33.5, 32), drawer(59, 66.5, 65)), spine);
}

final _glyphPath = _glyph();

class _GlyphPainter extends CustomPainter {
  final Color color;
  final bool tile;
  _GlyphPainter(this.color, this.tile);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 100;
    canvas.scale(s);
    if (tile) {
      const rect = Rect.fromLTWH(0, 0, 100, 100);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(24)),
        Paint()..shader = const LinearGradient(colors: [brandStart, brandEnd], begin: Alignment.topLeft, end: Alignment.bottomRight)
            .createShader(rect),
      );
    } else {
      // Só o glifo: amplia para ocupar a caixa toda.
      canvas.translate(50, 50);
      canvas.scale(100 / 52);
      canvas.translate(-50, -50);
    }
    canvas.drawPath(_glyphPath, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.color != color || old.tile != tile;
}

/// Logo completo: quadrado arredondado em degradê com o glifo branco.
class CleiLogo extends StatelessWidget {
  final double size;
  const CleiLogo({super.key, this.size = 40});
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _GlyphPainter(Colors.white, true));
}

/// Só o glifo, numa cor (padrão: acento do tema).
class CleiGlyph extends StatelessWidget {
  final double size;
  final Color? color;
  const CleiGlyph({super.key, this.size = 24, this.color});
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _GlyphPainter(color ?? CleiColors.accent, false));
}

/// Logo + "Clei Server" (com "Server" na cor de acento).
class CleiWordmark extends StatelessWidget {
  final double size;
  const CleiWordmark({super.key, this.size = 30});
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        CleiLogo(size: size),
        SizedBox(width: size * 0.36),
        Text.rich(
          TextSpan(children: [
            const TextSpan(text: 'Clei '),
            TextSpan(text: 'Server', style: TextStyle(color: CleiColors.accent, fontWeight: FontWeight.w600)),
          ]),
          style: TextStyle(fontSize: size * 0.7, fontWeight: FontWeight.w800, color: CleiColors.text, letterSpacing: -0.3),
        ),
      ]);
}
