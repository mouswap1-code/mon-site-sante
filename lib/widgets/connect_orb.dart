import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/vpn_models.dart';
import '../theme/tchiroma_theme.dart';

/// Gros bouton rond avec le logo : on touche pour se connecter / déconnecter.
/// Un anneau tourne pendant la connexion, il brille en vert une fois connecté.
class ConnectOrb extends StatefulWidget {
  final VpnTunnelStatus status;
  final VoidCallback onTap;
  final double size;

  const ConnectOrb({
    super.key,
    required this.status,
    required this.onTap,
    this.size = 220,
  });

  @override
  State<ConnectOrb> createState() => _ConnectOrbState();
}

class _ConnectOrbState extends State<ConnectOrb> with TickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _spin.dispose();
    _pulse.dispose();
    super.dispose();
  }

  bool get _busy =>
      widget.status == VpnTunnelStatus.connecting ||
      widget.status == VpnTunnelStatus.disconnecting;

  bool get _on => widget.status == VpnTunnelStatus.connected;

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final accent = _on ? TchiromaColors.success : TchiromaColors.accentCyan;

    return GestureDetector(
      onTap: _busy ? null : widget.onTap,
      child: AnimatedBuilder(
        animation: Listenable.merge([_spin, _pulse]),
        builder: (context, _) {
          final p = Curves.easeInOut.transform(_pulse.value);
          return SizedBox(
            width: size,
            height: size,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Halo
                Container(
                  width: size * 0.78,
                  height: size * 0.78,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: accent.withValues(
                          alpha: _on ? 0.30 + 0.25 * p : (_busy ? 0.30 : 0.12 + 0.08 * p),
                        ),
                        blurRadius: 40 + 20 * p,
                        spreadRadius: 4 + 8 * p,
                      ),
                    ],
                  ),
                ),
                // Anneau (tourne pendant la connexion)
                CustomPaint(
                  size: Size(size, size),
                  painter: _RingPainter(
                    color: accent,
                    rotation: _spin.value * 2 * math.pi,
                    busy: _busy,
                    on: _on,
                  ),
                ),
                // Disque central
                Container(
                  width: size * 0.70,
                  height: size * 0.70,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        accent.withValues(alpha: 0.22),
                        TchiromaColors.surfaceDark,
                      ],
                    ),
                    border: Border.all(
                      color: accent.withValues(alpha: 0.45),
                      width: 1.5,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      TchiromaShieldLogo(size: size * 0.32),
                      const SizedBox(height: 8),
                      Icon(
                        Icons.power_settings_new_rounded,
                        size: 22,
                        color: accent,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final Color color;
  final double rotation;
  final bool busy;
  final bool on;

  _RingPainter({
    required this.color,
    required this.rotation,
    required this.busy,
    required this.on,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width * 0.43;
    final rect = Rect.fromCircle(center: c, radius: r);

    // Piste
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..color = const Color.fromRGBO(255, 255, 255, 0.07),
    );

    if (busy) {
      // Arc dégradé qui tourne
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(rotation);
      canvas.translate(-c.dx, -c.dy);
      final arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round
        ..shader = SweepGradient(
          colors: [color.withValues(alpha: 0), color],
        ).createShader(rect);
      canvas.drawArc(rect, 0, math.pi * 1.5, false, arc);
      canvas.restore();
    } else if (on) {
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..color = color,
      );
    }

    // Petits points décoratifs autour
    final dot = Paint()..color = color.withValues(alpha: on ? 0.8 : 0.35);
    for (var i = 0; i < 24; i++) {
      final a = i * 2 * math.pi / 24 + (busy ? rotation * 0.3 : 0);
      final pos = Offset(c.dx + math.cos(a) * r * 1.13, c.dy + math.sin(a) * r * 1.13);
      canvas.drawCircle(pos, i % 2 == 0 ? 2.2 : 1.3, dot);
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.rotation != rotation || old.busy != busy || old.on != on || old.color != color;
}

/// Bouton flottant « Rejoindre Telegram » qui va et vient et clignote.
class TelegramJoinButton extends StatefulWidget {
  final VoidCallback onTap;

  const TelegramJoinButton({super.key, required this.onTap});

  @override
  State<TelegramJoinButton> createState() => _TelegramJoinButtonState();
}

class _TelegramJoinButtonState extends State<TelegramJoinButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const blue = Color(0xFF229ED9);
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = Curves.easeInOut.transform(_c.value);
        // va et vient horizontal + clignotement
        final dx = (t - 0.5) * 70;
        final blink = 0.65 + 0.35 * (0.5 + 0.5 * math.sin(_c.value * math.pi * 6));
        return Transform.translate(
          offset: Offset(dx, 0),
          child: Opacity(
            opacity: blink,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(30),
                boxShadow: [
                  BoxShadow(
                    color: blue.withValues(alpha: 0.35 + 0.35 * t),
                    blurRadius: 14 + 10 * t,
                    spreadRadius: 1 + 3 * t,
                  ),
                ],
              ),
              child: child,
            ),
          ),
        );
      },
      child: Material(
        color: blue,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: widget.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Transform.rotate(
                  angle: -math.pi / 6,
                  child: const Icon(Icons.send_rounded, color: Colors.white, size: 20),
                ),
                const SizedBox(width: 10),
                const Text(
                  'Rejoindre Telegram',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
