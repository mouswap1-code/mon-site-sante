import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Couleurs et styles du design doré « KAMER VPN ».
class Kv {
  // Fonds
  static const Color bg = Color(0xFF15120E);
  static const Color bgMid = Color(0xFF2A231A);
  static const Color bgTop = Color(0xFF4B3D29);
  static const Color card = Color(0xD91E1913); // rgba(30,25,19,.85)
  static const Color cardStrong = Color(0xEB1E1913); // rgba(30,25,19,.92)
  static const Color border = Color(0x38E2B04F); // rgba(226,176,79,.22)
  static const Color borderStrong = Color(0x66E2B04F); // .40
  static const Color buttonFill = Color(0x0DFFECC8); // rgba(255,236,200,.05)
  static const Color buttonBorder = Color(0x59E2B04F); // .35
  static const Color darkTile = Color(0x40000000); // rgba(0,0,0,.25)
  static const Color nav = Color(0xFF14110D);
  static const Color navBorder = Color(0x40E2B04F); // .25
  static const Color dots = Color(0xFF8C6A35);
  static const Color radioOff = Color(0xFF6E604B);

  // Textes
  static const Color text = Color(0xFFF5EBD8);
  static const Color muted = Color(0xFFB3A48A);
  static const Color soft = Color(0xFFCDBB98);

  // Or
  static const Color gold = Color(0xFFE2B04F);
  static const Color goldText = Color(0xFFE9C46A);
  static const Color goldLight = Color(0xFFF2D27A);
  static const Color goldPale = Color(0xFFFBE7A1);
  static const Color goldDeep = Color(0xFFD9A441);
  static const Color goldDark = Color(0xFFC8902F);
  static const Color ink = Color(0xFF2A1B0C);

  // États
  static const Color green = Color(0xFF3DDC97);
  static const Color red = Color(0xFFFF7A7E);
  static const Color redBase = Color(0xFFE5484D);
  static const Color orange = Color(0xFFF0A35E);

  // Polices
  static const String grotesk = 'SpaceGrotesk';
  static const String mono = 'JetBrainsMono';
  static const String cinzel = 'Cinzel';

  static const LinearGradient goldTextGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [goldPale, gold, Color(0xFFB07A2A)],
    stops: [0, 0.55, 1],
  );

  static const LinearGradient goldButton = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [goldLight, goldDark],
  );

  static const LinearGradient goldBar = LinearGradient(colors: [goldPale, goldDeep]);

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

  static TextStyle c(double size, {Color color = text, double ls = 1}) => TextStyle(
        fontFamily: cinzel,
        fontSize: size,
        fontWeight: FontWeight.w700,
        color: color,
        letterSpacing: ls,
      );

  /// Couleur du nom de protocole.
  static Color protocolColor(String protocol) {
    switch (protocol) {
      case 'v2ray':
      case 'hysteria':
      case 'udp':
      case 'singbox':
        return orange;
      default:
        return goldText;
    }
  }

  /// « 125 Mo », « 1,00 Go » (virgule française).
  static String go(double v) {
    if (v < 1) return '${(v * 1024).round()} Mo';
    return '${v.toStringAsFixed(v >= 10 ? 1 : 2).replaceAll('.', ',')} Go';
  }

  /// Fond des pages : dégradé radial brun doré.
  static BoxDecoration pageBackground({double centerY = -0.4, double radius = 1.15}) => BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0, centerY),
          radius: radius,
          colors: const [bgTop, bgMid, bg],
          stops: const [0, 0.42, 1],
        ),
      );

  static BoxDecoration cardBox({double radius = 18}) => BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: border),
      );
}

/// Texte en dégradé doré (titres en Cinzel).
class KvGoldText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final TextAlign? textAlign;

  const KvGoldText(this.text, {super.key, required this.style, this.textAlign});

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (r) => Kv.goldTextGradient.createShader(Rect.fromLTWH(0, 0, r.width, r.height)),
      child: Text(
        text,
        textAlign: textAlign,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style.copyWith(color: Colors.white),
      ),
    );
  }
}

/// Le blason KAMER VPN (proportions 120 × 132 de l'original).
class KvLogo extends StatelessWidget {
  final double width;

  const KvLogo({super.key, this.width = 40});

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'native/kamer_logo.png',
      width: width,
      height: width * 132 / 120,
      filterQuality: FilterQuality.high,
      fit: BoxFit.contain,
    );
  }
}

/// Drapeau rectangulaire aux coins arrondis (comme la maquette).
/// Dessine les drapeaux tricolores verticaux courants, sinon l'émoji.
class KvFlag extends StatelessWidget {
  final String emoji;
  final double width;
  final double height;

  const KvFlag(this.emoji, {super.key, this.width = 36, this.height = 24});

  static String? _code(String e) {
    final r = e.runes.toList();
    if (r.length < 2) return null;
    final a = r[0] - 0x1F1E6, b = r[1] - 0x1F1E6;
    if (a < 0 || a > 25 || b < 0 || b > 25) return null;
    return String.fromCharCodes([65 + a, 65 + b]);
  }

  static const Map<String, List<int>> _tricolor = {
    'CM': [0xFF0B8A5F, 0xFFCE1126, 0xFFF7C42B],
    'SN': [0xFF00853F, 0xFFFDEF42, 0xFFE31B23],
    'ML': [0xFF14B53A, 0xFFFCD116, 0xFFCE1126],
    'GN': [0xFFCE1126, 0xFFFCD116, 0xFF009460],
    'CI': [0xFFF77F00, 0xFFFFFFFF, 0xFF009E60],
    'TD': [0xFF002664, 0xFFFECB00, 0xFFC60C30],
    'NG': [0xFF008751, 0xFFFFFFFF, 0xFF008751],
    'FR': [0xFF0055A4, 0xFFFFFFFF, 0xFFEF4135],
    'BE': [0xFF000000, 0xFFFDDA24, 0xFFEF3340],
    'IT': [0xFF009246, 0xFFFFFFFF, 0xFFCE2B37],
  };

  @override
  Widget build(BuildContext context) {
    final code = _code(emoji);
    final colors = code == null ? null : _tricolor[code];
    if (colors == null) {
      return SizedBox(
        width: width,
        height: height,
        child: Center(child: Text(emoji, style: TextStyle(fontSize: height * 0.95, height: 1))),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(height * 0.2),
      child: CustomPaint(
        size: Size(width, height),
        painter: _FlagPainter(colors.map((c) => Color(c)).toList(), code == 'CM' || code == 'SN', code == 'SN'),
      ),
    );
  }
}

class _FlagPainter extends CustomPainter {
  final List<Color> colors;
  final bool star;
  final bool greenStar;

  _FlagPainter(this.colors, this.star, this.greenStar);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width / 3;
    for (var i = 0; i < 3; i++) {
      canvas.drawRect(Rect.fromLTWH(w * i, 0, w + 0.5, size.height), Paint()..color = colors[i]);
    }
    if (star) {
      final c = size.center(Offset.zero);
      final r = size.height * 0.2;
      final path = Path();
      for (var i = 0; i < 10; i++) {
        final rr = i.isEven ? r : r * 0.42;
        final a = -math.pi / 2 + i * math.pi / 5;
        final p = Offset(c.dx + rr * math.cos(a), c.dy + rr * math.sin(a));
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      path.close();
      canvas.drawPath(path, Paint()..color = greenStar ? const Color(0xFF00853F) : const Color(0xFFFCD116));
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Icônes au trait (avion en papier Telegram).
enum KvGlyph { send }

class KvIcon extends StatelessWidget {
  final KvGlyph glyph;
  final double size;
  final Color color;
  final double stroke;

  const KvIcon(this.glyph, {super.key, this.size = 24, this.color = Kv.text, this.stroke = 2});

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
    canvas.save();
    canvas.scale(size.width / 24);
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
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
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _KvIconPainter old) => old.color != color;
}

/// Carré arrondi transparent à bord doré (boutons du haut).
class KvSquareButton extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;

  const KvSquareButton({super.key, required this.child, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Kv.buttonFill,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Kv.buttonBorder),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: SizedBox(width: 44, height: 44, child: Center(child: child)),
      ),
    );
  }
}

/// Barre du bas : Serveurs · blason au centre · Profil.
class KvBottomNav extends StatelessWidget {
  final bool serversActive;
  final VoidCallback onServers;
  final VoidCallback onCenter;
  final VoidCallback onProfile;

  const KvBottomNav({
    super.key,
    required this.serversActive,
    required this.onServers,
    required this.onCenter,
    required this.onProfile,
  });

  Widget _item(IconData icon, String label, bool active, VoidCallback onTap) {
    final c = active ? Kv.goldText : Kv.muted;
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
      height: 84 + bottom + 32,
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
                  _item(Icons.dns_outlined, 'Serveurs', serversActive, onServers),
                  const SizedBox(width: 64),
                  _item(Icons.person_outline_rounded, 'Profil', false, onProfile),
                ],
              ),
            ),
          ),
          // Blason central, à cheval sur la barre
          Positioned(
            top: 30,
            left: 0,
            right: 0,
            child: Center(
              child: GestureDetector(
                onTap: onCenter,
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const RadialGradient(
                      center: Alignment(0, -0.3),
                      radius: 0.8,
                      colors: [Color(0xFF3A2F21), Color(0xFF15120E)],
                    ),
                    border: Border.all(color: Kv.goldDeep, width: 2),
                    boxShadow: const [
                      BoxShadow(color: Color(0x59D9A441), blurRadius: 30, offset: Offset(0, 10)),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: const KvLogo(width: 38),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Anneau circulaire (forfait, bouton de connexion), avec dégradé optionnel.
class KvRingPainter extends CustomPainter {
  final double fraction; // 0..1
  final double stroke;
  final Color track;
  final Gradient? gradient;
  final Color color;
  final double startAngle;

  KvRingPainter({
    required this.fraction,
    required this.stroke,
    required this.track,
    this.gradient,
    this.color = Kv.gold,
    this.startAngle = -math.pi / 2,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = (size.width - stroke) / 2;
    final rect = Rect.fromCircle(center: c, radius: r);
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = track,
    );
    if (fraction > 0) {
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round;
      if (gradient != null) {
        p.shader = gradient!.createShader(rect);
      } else {
        p.color = color;
      }
      canvas.drawArc(rect, startAngle, 2 * math.pi * fraction.clamp(0.0, 1.0), false, p);
    }
  }

  @override
  bool shouldRepaint(covariant KvRingPainter old) =>
      old.fraction != fraction || old.color != color || old.startAngle != startAngle;
}
