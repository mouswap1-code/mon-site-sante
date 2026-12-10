import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config/app_info.dart';
import '../theme/kamer_design.dart';

// Couleurs officielles (gardées pour la page Profil).
const Color whatsappGreen = Color(0xFF25D366);
const Color telegramBlue = Color(0xFF229ED9);

/// Deux boutons ronds dorés, en bas au milieu, qui clignotent :
/// WhatsApp et Telegram (style du thème KAMER VPN).
class SocialFloatingButtons extends StatelessWidget {
  const SocialFloatingButtons({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _GoldSocialButton(
          label: 'WhatsApp',
          icon: const _WhatsAppGlyph(size: 26),
          onTap: () => AppInfo.openLink(context, AppInfo.whatsappUrl),
        ),
        const SizedBox(width: 34),
        _GoldSocialButton(
          label: 'Telegram',
          delay: const Duration(milliseconds: 550),
          icon: const KvIcon(KvGlyph.send, size: 24, color: Kv.gold),
          onTap: () => AppInfo.openLink(context, AppInfo.telegramUrl),
        ),
      ],
    );
  }
}

class _GoldSocialButton extends StatefulWidget {
  final String label;
  final Widget icon;
  final VoidCallback onTap;
  final Duration delay;

  const _GoldSocialButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.delay = Duration.zero,
  });

  @override
  State<_GoldSocialButton> createState() => _GoldSocialButtonState();
}

class _GoldSocialButtonState extends State<_GoldSocialButton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
  );

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(widget.delay, () {
      if (mounted) _c.repeat(reverse: true);
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.label,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, child) {
            final t = Curves.easeInOut.transform(_c.value);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Opacity(
                  opacity: 0.55 + 0.45 * t, // clignotement
                  child: Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const RadialGradient(
                        center: Alignment(0, -0.3),
                        radius: 0.8,
                        colors: [Color(0xFF3A2F21), Color(0xFF15120E)],
                      ),
                      border: Border.all(color: Kv.goldDeep, width: 1.6),
                      boxShadow: [
                        BoxShadow(
                          color: Kv.goldDeep.withValues(alpha: 0.18 + 0.32 * t),
                          blurRadius: 14 + 14 * t,
                          spreadRadius: 1 + 2 * t,
                        ),
                      ],
                    ),
                    alignment: Alignment.center,
                    child: child,
                  ),
                ),
                const SizedBox(height: 6),
                Text(widget.label, style: Kv.t(11, w: FontWeight.w600, color: Kv.muted)),
              ],
            );
          },
          child: widget.icon,
        ),
      ),
    );
  }
}

/// Logo WhatsApp dessiné au trait doré (bulle + combiné).
class _WhatsAppGlyph extends StatelessWidget {
  final double size;

  const _WhatsAppGlyph({this.size = 26});

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size(size, size), painter: _WhatsAppPainter());
}

class _WhatsAppPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24);
    final stroke = Paint()
      ..color = Kv.gold
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Bulle ronde avec la petite pointe en bas à gauche
    const c = Offset(12.6, 11.4);
    const r = 9.0;
    final bubble = Path()
      ..addArc(Rect.fromCircle(center: c, radius: r), math.pi * 0.72, math.pi * 1.86)
      ..lineTo(3.2, 21.2)
      ..lineTo(6.8, 18.3);
    canvas.drawPath(bubble, stroke);

    // Combiné de téléphone
    final fill = Paint()..color = Kv.gold;
    final phone = Path()
      ..moveTo(9.2, 7.6)
      ..cubicTo(8.5, 7.6, 7.9, 8.4, 8.1, 9.6)
      ..cubicTo(8.6, 12.4, 11.2, 15.0, 14.0, 15.5)
      ..cubicTo(15.2, 15.7, 16.0, 15.1, 16.0, 14.4)
      ..lineTo(16.0, 13.6)
      ..lineTo(14.2, 12.8)
      ..lineTo(13.3, 13.7)
      ..cubicTo(12.1, 13.1, 11.0, 12.0, 10.4, 10.8)
      ..lineTo(11.3, 9.9)
      ..lineTo(10.5, 8.1)
      ..close();
    canvas.drawPath(phone, fill);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
