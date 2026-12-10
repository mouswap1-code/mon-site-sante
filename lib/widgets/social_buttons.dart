import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config/app_info.dart';

const Color whatsappGreen = Color(0xFF25D366);
const Color telegramBlue = Color(0xFF229ED9);

/// Deux boutons flottants qui clignotent : WhatsApp et Telegram.
class SocialFloatingButtons extends StatelessWidget {
  const SocialFloatingButtons({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        PulsingSocialButton(
          color: telegramBlue,
          icon: Icons.send_rounded,
          iconAngle: -math.pi / 6,
          tooltip: 'Telegram',
          delay: const Duration(milliseconds: 600),
          onTap: () => AppInfo.openLink(context, AppInfo.telegramUrl),
        ),
        const SizedBox(height: 14),
        PulsingSocialButton(
          color: whatsappGreen,
          icon: Icons.chat_rounded,
          tooltip: 'WhatsApp',
          onTap: () => AppInfo.openLink(context, AppInfo.whatsappUrl),
        ),
      ],
    );
  }
}

class PulsingSocialButton extends StatefulWidget {
  final Color color;
  final IconData icon;
  final double iconAngle;
  final String tooltip;
  final VoidCallback onTap;
  final Duration delay;

  const PulsingSocialButton({
    super.key,
    required this.color,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.iconAngle = 0,
    this.delay = Duration.zero,
  });

  @override
  State<PulsingSocialButton> createState() => _PulsingSocialButtonState();
}

class _PulsingSocialButtonState extends State<PulsingSocialButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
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
      message: widget.tooltip,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          final t = Curves.easeInOut.transform(_c.value);
          return Transform.scale(
            scale: 1 + 0.08 * t,
            child: Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.color,
                boxShadow: [
                  BoxShadow(
                    color: widget.color.withValues(alpha: 0.25 + 0.45 * t),
                    blurRadius: 10 + 16 * t,
                    spreadRadius: 1 + 5 * t,
                  ),
                ],
              ),
              child: child,
            ),
          );
        },
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: widget.onTap,
            child: Center(
              child: Transform.rotate(
                angle: widget.iconAngle,
                child: Icon(widget.icon, color: Colors.white, size: 28),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
