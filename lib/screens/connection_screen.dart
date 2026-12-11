import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../config/app_info.dart';
import '../models/vpn_models.dart';
import '../services/vpn_engine_service.dart';
import '../theme/kamer_design.dart';

/// Page d'accueil / connexion (design doré KAMER VPN).
class ConnectionScreen extends StatelessWidget {
  final VpnEngineService vpnEngine;
  final VoidCallback onBack; // vers la liste des serveurs
  final VoidCallback? onOpenProfile;

  const ConnectionScreen({
    super.key,
    required this.vpnEngine,
    required this.onBack,
    this.onOpenProfile,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: vpnEngine,
      builder: (context, _) {
        final server = vpnEngine.selectedServer;
        final session = vpnEngine.session;

        if (server == null || session == null) {
          return Scaffold(
            backgroundColor: Kv.bg,
            body: Center(
              child: TextButton(onPressed: onBack, child: const Text('Aucun serveur. Retour')),
            ),
          );
        }

        final status = vpnEngine.status;
        final stats = vpnEngine.stats;
        final name = session.code.nom.trim().isEmpty ? AppInfo.name : session.code.nom.trim();

        void toggle() {
          if (vpnEngine.isConnected) {
            vpnEngine.disconnect();
          } else if (!vpnEngine.isBusy) {
            vpnEngine.resetKillSwitch();
            vpnEngine.connect();
          }
        }

        return Scaffold(
          backgroundColor: Kv.bg,
          extendBody: true,
          bottomNavigationBar: KvBottomNav(
            serversActive: false,
            onServers: onBack,
            onCenter: toggle,
            onProfile: onOpenProfile ?? () {},
          ),
          body: Container(
            decoration: Kv.pageBackground(centerY: -0.4, radius: 1.15),
            child: Stack(
              children: [
                // Halo doré derrière l'anneau
                Positioned(
                  top: 40,
                  left: 0,
                  right: 0,
                  height: 400,
                  child: IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          radius: 0.5,
                          colors: [
                            const Color(0xFFF0BE5A).withValues(alpha: status == VpnTunnelStatus.connected ? 0.30 : 0.16),
                            const Color(0x0015120E),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                SafeArea(
                  bottom: false,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 140),
                    children: [
                      _header(context, name),
                      const SizedBox(height: 14),
                      Center(child: _PowerRing(status: status, onTap: toggle)),
                      const SizedBox(height: 12),
                      _statusLine(status),
                      Center(
                        child: Text(
                          vpnEngine.isConnected ? stats.formattedDuration : '00:00:00',
                          style: Kv.g(
                            36,
                            FontWeight.w500,
                            ls: 2,
                            color: vpnEngine.isConnected ? Kv.text : Kv.muted.withValues(alpha: 0.55),
                          ).copyWith(fontFeatures: const [FontFeature.tabularFigures()], height: 44 / 36),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Center(child: _serverPill(server)),
                      if (vpnEngine.errorMessage != null) ...[
                        const SizedBox(height: 14),
                        _errorBox(vpnEngine.errorMessage!),
                      ],
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          _stat(Icons.speed_rounded, Kv.goldText, const Color(0x29E2B04F),
                              stats.pingMs > 0 ? '${stats.pingMs}' : '—', stats.pingMs > 0 ? ' ms' : '', 'Ping'),
                          const SizedBox(width: 10),
                          _stat(Icons.arrow_downward_rounded, Kv.green, const Color(0x291FBF7A),
                              _speedValue(stats.downloadKbps), _speedUnit(stats.downloadKbps), 'Réception'),
                          const SizedBox(width: 10),
                          _stat(Icons.arrow_upward_rounded, Kv.red, const Color(0x2EE5484D),
                              _speedValue(stats.uploadKbps), _speedUnit(stats.uploadKbps), 'Envoi'),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _quotaCard(session.quotaState(server.id)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ---------- En-tête : blason, « Bienvenue », nom en or, Telegram ----------
  Widget _header(BuildContext context, String name) {
    return Row(
      children: [
        const SizedBox(width: 44, height: 44, child: Center(child: KvLogo(width: 40))),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Bienvenue', style: Kv.t(12, color: Kv.muted)),
              KvGoldText(name.toUpperCase(), style: Kv.c(20, ls: 1.5)),
            ],
          ),
        ),
        Tooltip(
          message: 'Rejoindre Telegram',
          child: KvSquareButton(
            onTap: () => AppInfo.openLink(context, AppInfo.telegramUrl),
            child: const KvIcon(KvGlyph.send, size: 20, color: Kv.gold),
          ),
        ),
      ],
    );
  }

  // ---------- « • Protégé » ----------
  Widget _statusLine(VpnTunnelStatus s) {
    late final String label;
    late final Color dot;
    late final Color color;
    switch (s) {
      case VpnTunnelStatus.connected:
        // Réseau mobile coupé un instant : le VPN reste actif et se reconnecte.
        label = widget.vpnEngine.isReconnecting ? 'Reconnexion…' : 'Protégé';
        dot = widget.vpnEngine.isReconnecting ? Kv.orange : Kv.green;
        color = Kv.goldLight;
        break;
      case VpnTunnelStatus.connecting:
        label = 'Connexion…';
        dot = Kv.orange;
        color = Kv.goldLight;
        break;
      case VpnTunnelStatus.disconnecting:
        label = 'Déconnexion…';
        dot = Kv.orange;
        color = Kv.goldLight;
        break;
      case VpnTunnelStatus.error:
      case VpnTunnelStatus.killSwitchTriggered:
        label = 'Échec de connexion';
        dot = Kv.redBase;
        color = Kv.red;
        break;
      case VpnTunnelStatus.disconnected:
        label = 'Non protégé';
        dot = Kv.muted;
        color = Kv.muted;
        break;
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: dot)),
        const SizedBox(width: 8),
        Text(label, style: Kv.g(20, FontWeight.w600, color: color)),
      ],
    );
  }

  // ---------- Pastille du serveur ----------
  Widget _serverPill(VpnServer server) {
    return Material(
      color: Kv.buttonFill,
      shape: const StadiumBorder(side: BorderSide(color: Color(0x4DE2B04F))),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onBack,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KvFlag(server.flag, width: 28, height: 20),
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Text(server.nom, maxLines: 1, overflow: TextOverflow.ellipsis, style: Kv.t(13, w: FontWeight.w600)),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: const Color(0x24E2B04F), borderRadius: BorderRadius.circular(999)),
                child: Text(server.typeLabel, style: Kv.t(11, w: FontWeight.w600, color: Kv.goldText)),
              ),
              const SizedBox(width: 10),
              const Icon(Icons.chevron_right_rounded, size: 18, color: Kv.muted),
            ],
          ),
        ),
      ),
    );
  }

  Widget _errorBox(String msg) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0x2EE5484D),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x66E5484D)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, color: Kv.red, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(msg, style: Kv.t(13, color: const Color(0xFFFFB3B5)))),
        ],
      ),
    );
  }

  // ---------- Statistiques ----------
  String _speedValue(double kbps) {
    final ko = kbps / 8;
    if (ko >= 1024) return (ko / 1024).toStringAsFixed(1).replaceAll('.', ',');
    return ko.round().toString();
  }

  String _speedUnit(double kbps) => kbps / 8 >= 1024 ? ' Mo/s' : ' Ko/s';

  Widget _stat(IconData icon, Color iconColor, Color tint, String value, String unit, String label) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
        decoration: Kv.cardBox(radius: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, size: 16, color: iconColor),
            ),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text.rich(
                TextSpan(
                  text: value,
                  style: Kv.g(20, FontWeight.w600),
                  children: [TextSpan(text: unit, style: Kv.t(12, w: FontWeight.w500, color: Kv.muted))],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(label, style: Kv.t(11, w: FontWeight.w500, color: Kv.muted)),
          ],
        ),
      ),
    );
  }

  // ---------- Forfait du serveur ----------
  Widget _quotaCard(ServerQuotaState q) {
    final exp = q.expiresAt;
    final expText = q.isFree
        ? (q.freeResetsAt == null ? 'Renouvelé chaque jour' : 'Renouv. ${DateFormat('HH:mm').format(q.freeResetsAt!.toLocal())}')
        : (exp == null ? 'Sans limite' : 'Exp. ${DateFormat('dd/MM/yyyy').format(exp.toLocal())}');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: Kv.cardBox(radius: 20),
      child: Row(
        children: [
          SizedBox(
            width: 76,
            height: 76,
            child: CustomPaint(
              painter: KvRingPainter(
                fraction: q.unlimited ? 1 : (q.isExhausted ? 1 : q.fraction),
                stroke: 8,
                track: const Color(0x59000000),
                gradient: q.isExhausted
                    ? null
                    : const LinearGradient(colors: [Kv.goldPale, Kv.goldDark], begin: Alignment.topLeft, end: Alignment.bottomRight),
                color: Kv.redBase,
              ),
              child: Center(
                child: Text(
                  q.unlimited ? '∞' : '${(q.fraction * 100).round()}%',
                  style: Kv.g(q.unlimited ? 24 : 16, FontWeight.w700),
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  q.isFree
                      ? 'GRATUIT · ${Kv.go(q.quotaGo).toUpperCase()} / JOUR'
                      : (q.unlimited ? 'FORFAIT ILLIMITÉ' : 'FORFAIT ${Kv.go(q.quotaGo).toUpperCase()}'),
                  style: Kv.t(11, w: FontWeight.w600, color: Kv.muted, ls: 1.2),
                ),
                const SizedBox(height: 4),
                if (q.unlimited)
                  Text.rich(TextSpan(
                    text: Kv.go(q.usedGo),
                    style: Kv.g(22, FontWeight.w700, color: Kv.goldText),
                    children: [TextSpan(text: ' utilisés', style: Kv.t(13, w: FontWeight.w500, color: Kv.muted))],
                  ))
                else if (q.isExhausted)
                  Text(q.isFree ? 'Épuisé pour aujourd\'hui' : 'Quota épuisé', style: Kv.g(q.isFree ? 18 : 22, FontWeight.w700, color: Kv.red))
                else
                  Text.rich(TextSpan(
                    text: Kv.go(q.remainingGo),
                    style: Kv.g(22, FontWeight.w700, color: Kv.goldText),
                    children: [TextSpan(text: ' restants', style: Kv.t(13, w: FontWeight.w500, color: Kv.muted))],
                  )),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        q.unlimited ? 'Données illimitées' : '${Kv.go(q.usedGo)} utilisés',
                        style: Kv.t(12, color: Kv.muted),
                      ),
                    ),
                    Text(expText, style: Kv.t(12, color: q.isExpired ? Kv.red : Kv.muted)),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Grand bouton : pointillés dorés qui tournent, anneau or, blason au centre.
class _PowerRing extends StatefulWidget {
  final VpnTunnelStatus status;
  final VoidCallback onTap;

  const _PowerRing({required this.status, required this.onTap});

  @override
  State<_PowerRing> createState() => _PowerRingState();
}

class _PowerRingState extends State<_PowerRing> with TickerProviderStateMixin {
  late final AnimationController _dots = AnimationController(vsync: this, duration: const Duration(seconds: 22))
    ..repeat();
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600))
    ..repeat();
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))
    ..repeat();

  @override
  void dispose() {
    _dots.dispose();
    _pulse.dispose();
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.status;
    final on = s == VpnTunnelStatus.connected;
    final busy = s == VpnTunnelStatus.connecting || s == VpnTunnelStatus.disconnecting;
    final failed = s == VpnTunnelStatus.error || s == VpnTunnelStatus.killSwitchTriggered;
    final label = on
        ? 'ARRÊTER'
        : busy
            ? (s == VpnTunnelStatus.connecting ? 'CONNEXION…' : 'ARRÊT…')
            : (failed ? 'RÉESSAYER' : 'CONNECTER');

    return SizedBox(
      width: 236,
      height: 236,
      child: AnimatedBuilder(
        animation: Listenable.merge([_dots, _pulse, _spin]),
        builder: (context, _) {
          final p = Curves.easeOut.transform(_pulse.value);
          return Stack(
            alignment: Alignment.center,
            children: [
              if (on)
                Transform.scale(
                  scale: 1 + 0.30 * p,
                  child: Opacity(
                    opacity: 0.55 * (1 - p),
                    child: Container(
                      width: 160,
                      height: 160,
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Kv.gold, width: 2)),
                    ),
                  ),
                ),
              Transform.rotate(
                angle: _dots.value * 2 * math.pi,
                child: CustomPaint(size: const Size(236, 236), painter: _DotsPainter()),
              ),
              CustomPaint(
                size: const Size(205, 205),
                painter: KvRingPainter(
                  fraction: on ? 1 : (busy ? 0.25 : 0),
                  stroke: 9,
                  track: const Color(0x59000000),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Kv.goldPale, Kv.goldDeep, Color(0xFF9A6420)],
                  ),
                  startAngle: busy ? _spin.value * 2 * math.pi : -math.pi / 2,
                ),
              ),
              // Ombre portée du bouton (calque rond séparé : plus de carré visible)
              IgnorePointer(
                child: Container(
                  width: 144,
                  height: 144,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(color: Color(0x99000000), blurRadius: 50, offset: Offset(0, 18)),
                    ],
                  ),
                ),
              ),
              Material(
                color: Colors.transparent,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: busy ? null : widget.onTap,
                  child: Ink(
                    width: 144,
                    height: 144,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const RadialGradient(
                        center: Alignment(0, -0.3),
                        radius: 0.75,
                        colors: [Color(0xFF3A2F21), Color(0xFF1B1712)],
                      ),
                      border: Border.all(color: const Color(0x73E2B04F)),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Opacity(opacity: on || busy ? 1 : 0.85, child: const KvLogo(width: 78)),
                        const SizedBox(height: 6),
                        Text(
                          label,
                          style: Kv.t(10, w: FontWeight.w700, color: failed ? Kv.red : Kv.soft, ls: 1.5),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DotsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    const r = 114.0;
    final paint = Paint()..color = Kv.dots;
    const n = 65; // un point tous les ~11 px
    for (var i = 0; i < n; i++) {
      final a = i * 2 * math.pi / n;
      canvas.drawCircle(Offset(c.dx + r * math.cos(a), c.dy + r * math.sin(a)), 1.1, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
