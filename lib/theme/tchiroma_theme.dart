import 'package:flutter/material.dart';

class TchiromaColors {
  static const Color background = Color(0xFF0B1120);
  static const Color surfaceDark = Color(0xFF111827);
  static const Color accentCyan = Color(0xFF0EA5E9);
  static const Color accentBlue = Color(0xFF3B82F6);
  static const Color glassFill = Color.fromRGBO(255, 255, 255, 0.03);
  static const Color glassFillStrong = Color.fromRGBO(255, 255, 255, 0.06);
  static const Color glassBorder = Color.fromRGBO(255, 255, 255, 0.08);
  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color success = Color(0xFF10B981);
  static const Color danger = Color(0xFFEF4444);
  static const Color warning = Color(0xFFF59E0B);

  static const LinearGradient accentGradient = LinearGradient(
    colors: [accentCyan, accentBlue],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}

ThemeData buildTchiromaTheme() {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: TchiromaColors.background,
    colorScheme: const ColorScheme.dark(
      primary: TchiromaColors.accentCyan,
      secondary: TchiromaColors.accentBlue,
      surface: TchiromaColors.surfaceDark,
      error: TchiromaColors.danger,
    ),
    fontFamily: 'Inter',
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      foregroundColor: TchiromaColors.textPrimary,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color.fromRGBO(255, 255, 255, 0.04),
      hintStyle: const TextStyle(color: TchiromaColors.textSecondary),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: TchiromaColors.glassBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: TchiromaColors.glassBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(
          color: TchiromaColors.accentCyan,
          width: 1.5,
        ),
      ),
    ),
  );
}

class TchiromaBackground extends StatelessWidget {
  final Widget child;

  const TchiromaBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    // Toujours en plein écran (sinon un écran court, comme le démarrage,
    // ne prenait que la largeur de son contenu).
    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: const BoxDecoration(
        color: TchiromaColors.background,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: -140,
            left: -100,
            child: Container(
              width: 380,
              height: 380,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    Color.fromRGBO(14, 165, 233, 0.20),
                    Color.fromRGBO(14, 165, 233, 0.0),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            bottom: -160,
            right: -120,
            child: Container(
              width: 420,
              height: 420,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    Color.fromRGBO(59, 130, 246, 0.18),
                    Color.fromRGBO(59, 130, 246, 0.0),
                  ],
                ),
              ),
            ),
          ),
          SafeArea(child: child),
        ],
      ),
    );
  }
}

class GlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final Color? borderColor;
  final Color? backgroundColor;
  final VoidCallback? onTap;

  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.margin,
    this.borderColor,
    this.backgroundColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final content = Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: backgroundColor ?? TchiromaColors.glassFill,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: borderColor ?? TchiromaColors.glassBorder,
          width: 1,
        ),
      ),
      child: child,
    );

    if (onTap == null) {
      return content;
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: content,
      ),
    );
  }
}

enum BadgeVariant { success, danger, warning, info }

class StatusBadge extends StatelessWidget {
  final String label;
  final BadgeVariant variant;
  final bool showDot;

  const StatusBadge({
    super.key,
    required this.label,
    this.variant = BadgeVariant.info,
    this.showDot = true,
  });

  @override
  Widget build(BuildContext context) {
    Color base;
    switch (variant) {
      case BadgeVariant.success:
        base = TchiromaColors.success;
        break;
      case BadgeVariant.danger:
        base = TchiromaColors.danger;
        break;
      case BadgeVariant.warning:
        base = TchiromaColors.warning;
        break;
      case BadgeVariant.info:
        base = TchiromaColors.accentCyan;
        break;
    }

    final bg = base.withValues(alpha: 0.14);
    final border = base.withValues(alpha: 0.35);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: base,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: TextStyle(
              color: base,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}

class GradientButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;
  final IconData? icon;

  const GradientButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null || isLoading;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: disabled
            ? const LinearGradient(
                colors: [Color(0xFF1E293B), Color(0xFF1E293B)],
              )
            : TchiromaColors.accentGradient,
        borderRadius: BorderRadius.circular(16),
        boxShadow: disabled
            ? null
            : const [
                BoxShadow(
                  color: Color.fromRGBO(14, 165, 233, 0.30),
                  blurRadius: 18,
                  offset: Offset(0, 6),
                ),
              ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: disabled ? null : onPressed,
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            height: 54,
            child: Center(
              child: isLoading
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[
                          Icon(icon, color: Colors.white, size: 20),
                          const SizedBox(width: 10),
                        ],
                        Text(
                          label,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class TchiromaShieldLogo extends StatelessWidget {
  final double size;

  const TchiromaShieldLogo({super.key, this.size = 64});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ShieldPainter(),
      ),
    );
  }
}

class _ShieldPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final shieldPath = Path()
      ..moveTo(w * 0.5, h * 0.06)
      ..lineTo(w * 0.88, h * 0.22)
      ..quadraticBezierTo(w * 0.89, h * 0.62, w * 0.5, h * 0.94)
      ..quadraticBezierTo(w * 0.11, h * 0.62, w * 0.12, h * 0.22)
      ..close();

    final fillPaint = Paint()
      ..shader = const LinearGradient(
        colors: [
          Color.fromRGBO(14, 165, 233, 0.28),
          Color.fromRGBO(59, 130, 246, 0.12),
        ],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    final strokePaint = Paint()
      ..shader = TchiromaColors.accentGradient
          .createShader(Rect.fromLTWH(0, 0, w, h))
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.055
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(shieldPath, fillPaint);
    canvas.drawPath(shieldPath, strokePaint);

    // Symbole éclair / bouclier interne
    final boltPath = Path()
      ..moveTo(w * 0.54, h * 0.28)
      ..lineTo(w * 0.37, h * 0.53)
      ..lineTo(w * 0.50, h * 0.53)
      ..lineTo(w * 0.45, h * 0.74)
      ..lineTo(w * 0.64, h * 0.47)
      ..lineTo(w * 0.51, h * 0.47)
      ..close();

    final boltPaint = Paint()
      ..shader = TchiromaColors.accentGradient
          .createShader(Rect.fromLTWH(0, 0, w, h))
      ..style = PaintingStyle.fill;

    canvas.drawPath(boltPath, boltPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
