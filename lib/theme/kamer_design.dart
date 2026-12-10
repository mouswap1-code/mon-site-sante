import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Couleurs du design « KAMER VPN – nouveau dashboard ».
class Kv {
  static const Color bg = Color(0xFF070B14);
  static const Color card = Color(0xFF0F1522);
  static const Color tile = Color(0xFF151D2E);
  static const Color border = Color(0xFF1E2940);
  static const Color nav = Color(0xFF0B101B);
  static const Color navBorder = Color(0xFF1A2338);
  static const Color dots = Color(0xFF2A3753);
  static const Color radioOff = Color(0xFF3A4866);

  static const Color text = Color(0xFFEEF2F8);
  static const Color muted = Color(0xFF8A97AE);

  static const Color green = Color(0xFF2EE59D);
  static const Color greenInk = Color(0xFF06231A);
  static const Color blue = Color(0xFF4C8DFF);
  static const Color blueText = Color(0xFF6FA4FF);
  static const Color amber = Color(0xFFFFB547);
  static const Color purple = Color(0xFFB08CFF);
  static const Color red = Color(0xFFEF4444);

  static const String grotesk = 'SpaceGrotesk';
  static const String mono = 'JetBrainsMono';

  static TextStyle g(double size, FontWeight w, {Color color = text, double ls = 0}) => TextStyle(
        fontFamily: grotesk,
        fontSize: size,
        fontWeight: w,
        color: color,
        letterSpacing: ls,
      );

  static TextStyle t(double size, {FontWeight w = FontWeight.w400, Color color = text, double ls = 0}) => TextStyle(
        fontFamily: 'Inter',
        fontSize: size,
        fontWeight: w,
        color: color,
        letterSpacing: ls,
      );

  /// Couleur du nom de protocole (WebSocket bleu, V2Ray violet...).
  static Color protocolColor(String protocol) {
    switch (protocol) {
      case 'v2ray':
        return purple;
      case 'hysteria':
      case 'udp':
        return amber;
      case 'slowdns':
        return const Color(0xFF22D3EE);
      default:
        return blueText;
    }
  }

  /// « 125 Mo », « 1,00 Go » (virgule française).
  static String go(double v) {
    if (v < 1) return '${(v * 1024).round()} Mo';
    return '${v.toStringAsFixed(v >= 10 ? 1 : 2).replaceAll('.', ',')} Go';
  }

  static BoxDecoration box({Color color = card, double radius = 18, Color? borderColor, double borderWidth = 1}) =>
      BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? border, width: borderWidth),
      );
}

/// Icônes du design (traits arrondis, comme sur la maquette).
enum KvGlyph { shieldBolt, send }

class KvIcon extends StatelessWidget {
  final KvGlyph glyph;
  final double size;
  final Color color;
  final double stroke;

  const KvIcon(this.glyph, {super.key, this.size = 24, this.color = Kv.text, this.stroke = 2.2});

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size(size, size),
        painter: _KvIconPainter(glyph, color, stroke),
      );
}

class _KvIconPainter extends CustomPainter {
  final KvGlyph glyph;
  final Color color;
  final double stroke;

  _KvIconPainter(this.glyph, this.color, this.stroke);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    canvas.save();
    canvas.scale(s);
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    switch (glyph) {
      case KvGlyph.shieldBolt:
        canvas.drawPath(
          Path()
            ..moveTo(12, 22)
            ..cubicTo(12, 22, 20, 18, 20, 12)
            ..lineTo(20, 5)
            ..lineTo(12, 2)
            ..lineTo(4, 5)
            ..lineTo(4, 12)
            ..cubicTo(4, 18, 12, 22, 12, 22)
            ..close(),
          p,
        );
        canvas.drawPath(
          Path()
            ..moveTo(13, 7)
            ..lineTo(10, 12)
            ..lineTo(14, 12)
            ..lineTo(11, 17),
          p,
        );
        break;
      case KvGlyph.send:
        canvas.drawLine(const Offset(22, 2), const Offset(11, 13), p);
        canvas.drawPath(
          Path()
            ..moveTo(22, 2)
            ..lineTo(15, 22)
            ..lineTo(11, 13)
            ..lineTo(2, 9)
            ..close(),
          p,
        );
        break;
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _KvIconPainter old) => old.color != color || old.glyph != glyph;
}

/// Carré arrondi avec une icône (boutons du haut de page).
class KvSquareButton extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final Color color;
  final Color? borderColor;
  final double size;

  const KvSquareButton({
    super.key,
    required this.child,
    this.onTap,
    this.color = Kv.tile,
    this.borderColor = Kv.border,
    this.size = 44,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: borderColor == null ? BorderSide.none : BorderSide(color: borderColor!),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: SizedBox(width: size, height: size, child: Center(child: child)),
      ),
    );
  }
}

/// Barre du bas : Serveurs · bouclier au centre · Profil.
/// [onConnection] = true sur la page de connexion (bouclier vert plein).
class KvBottomNav extends StatelessWidget {
  final bool onConnection;
  final VoidCallback onServers;
  final VoidCallback onCenter;
  final VoidCallback onProfile;

  const KvBottomNav({
    super.key,
    required this.onConnection,
    required this.onServers,
    required this.onCenter,
    required this.onProfile,
  });

  Widget _item(IconData icon, String label, bool active, VoidCallback onTap) {
    final c = active ? Kv.green : Kv.muted;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: 80,
        height: 52,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 22, color: c),
            const SizedBox(height: 4),
            Text(label, style: Kv.t(11, w: FontWeight.w600, color: c)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return SizedBox(
      height: 84 + bottom + 30,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 84 + bottom,
            child: Container(
              padding: EdgeInsets.only(left: 24, right: 24, bottom: bottom),
              decoration: const BoxDecoration(
                color: Kv.nav,
                border: Border(top: BorderSide(color: Kv.navBorder)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _item(Icons.dns_outlined, 'Serveurs', !onConnection, onServers),
                  const SizedBox(width: 60),
                  _item(Icons.person_outline_rounded, 'Profil', false, onProfile),
                ],
              ),
            ),
          ),
          // Bouton central (dépasse de 30 px au-dessus de la barre)
          Positioned(
            top: 28, // aligné sur le haut de la barre, comme la maquette
            left: 0,
            right: 0,
            child: Center(
              child: GestureDetector(
                onTap: onCenter,
                child: Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    color: onConnection ? Kv.green : Kv.tile,
                    border: onConnection ? null : Border.all(color: Kv.green),
                    boxShadow: [
                      BoxShadow(
                        color: onConnection
                            ? Kv.green.withValues(alpha: 0.35)
                            : Colors.black.withValues(alpha: 0.5),
                        blurRadius: 30,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: KvIcon(
                    KvGlyph.shieldBolt,
                    size: 26,
                    color: onConnection ? Kv.greenInk : Kv.green,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Anneau de progression circulaire (forfait, bouton de connexion).
class KvRingPainter extends CustomPainter {
  final double fraction; // 0..1
  final double stroke;
  final Color track;
  final Color color;
  final double startAngle;

  KvRingPainter({
    required this.fraction,
    required this.stroke,
    required this.track,
    required this.color,
    this.startAngle = -math.pi / 2,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = (size.width - stroke) / 2;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = track,
    );
    if (fraction > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        startAngle,
        2 * math.pi * fraction.clamp(0.0, 1.0),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(covariant KvRingPainter old) =>
      old.fraction != fraction || old.color != color || old.startAngle != startAngle || old.track != track;
}
