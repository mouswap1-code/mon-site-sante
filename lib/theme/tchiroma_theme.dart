import 'package:flutter/material.dart';

import 'kamer_design.dart';

/// Palette dorée KAMER VPN (les anciens noms sont gardés pour tout le code).
class TchiromaColors {
  static const Color background = Color(0xFF15120E);
  static const Color surfaceDark = Color(0xFF1E1913);
  static const Color accentCyan = Color(0xFFE2B04F); // or
  static const Color accentBlue = Color(0xFFC8902F); // or foncé
  static const Color glassFill = Color(0xD91E1913); // rgba(30,25,19,.85)
  static const Color glassFillStrong = Color(0x0DFFECC8); // rgba(255,236,200,.05)
  static const Color glassBorder = Color(0x38E2B04F); // rgba(226,176,79,.22)
  static const Color textPrimary = Color(0xFFF5EBD8);
  static const Color textSecondary = Color(0xFFB3A48A);
  static const Color success = Color(0xFF3DDC97);
  static const Color danger = Color(0xFFFF7A7E);
  static const Color warning = Color(0xFFF0A35E);
  static const Color ink = Color(0xFF2A1B0C); // texte sur bouton doré

  static const LinearGradient accentGradient = LinearGradient(
    colors: [Color(0xFFF2D27A), Color(0xFFC8902F)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );
}

ThemeData buildTchiromaTheme() {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: TchiromaColors.background,
    colorScheme: const ColorScheme.dark(
      primary: TchiromaColors.accentCyan,
      onPrimary: TchiromaColors.ink,
      secondary: TchiromaColors.accentBlue,
      surface: TchiromaColors.surfaceDark,
      onSurface: TchiromaColors.textPrimary,
      error: TchiromaColors.danger,
    ),
    fontFamily: 'Inter',
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: Color(0xFF2A231A),
      contentTextStyle: TextStyle(color: TchiromaColors.textPrimary, fontFamily: 'Inter'),
      behavior: SnackBarBehavior.floating,
    ),
    dialogTheme: const DialogThemeData(backgroundColor: TchiromaColors.surfaceDark),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: TchiromaColors.surfaceDark),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: TchiromaColors.accentCyan),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: TchiromaColors.accentCyan),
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
      decoration: Kv.pageBackground(centerY: -0.4, radius: 1.15),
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
                    Color.fromRGBO(240, 190, 90, 0.16),
                    Color.fromRGBO(240, 190, 90, 0.0),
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
                    Color.fromRGBO(226, 176, 79, 0.10),
                    Color.fromRGBO(226, 176, 79, 0.0),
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
                colors: [Color(0xFF2A231A), Color(0xFF2A231A)],
              )
            : TchiromaColors.accentGradient,
        borderRadius: BorderRadius.circular(16),
        boxShadow: disabled
            ? null
            : const [
                BoxShadow(
                  color: Color.fromRGBO(217, 164, 65, 0.30),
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
                        color: TchiromaColors.ink,
                      ),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[
                          Icon(icon, color: disabled ? TchiromaColors.textSecondary : TchiromaColors.ink, size: 20),
                          const SizedBox(width: 10),
                        ],
                        Text(
                          label,
                          style: TextStyle(
                            color: disabled ? TchiromaColors.textSecondary : TchiromaColors.ink,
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

/// Le blason KAMER VPN (utilisé partout : démarrage, activation, profil...).
class TchiromaShieldLogo extends StatelessWidget {
  final double size;

  const TchiromaShieldLogo({super.key, this.size = 64});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size * 1.1,
      child: KvLogo(width: size),
    );
  }
}
