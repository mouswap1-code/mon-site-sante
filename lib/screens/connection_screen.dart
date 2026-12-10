import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../config/app_info.dart';
import '../models/vpn_models.dart';
import '../services/vpn_engine_service.dart';
import '../theme/kamer_design.dart';

/// Page d'accueil / connexion (design « nouveau dashboard »).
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
            onConnection: true,
            onServers: onBack,
            onCenter: toggle,
            onProfile: onOpenProfile ?? () {},
          ),
          body: Stack(
            children: [
              // Halo vert derrière l'anneau
              Positioned(
                top: 60,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    width: 360,
                    height: 360,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          (status == VpnTunnelStatus.connected ? Kv.green : Kv.blue)
                              .withValues(alpha: status == VpnTunnelStatus.connected ? 0.22 : 0.10),
                          Kv.bg.withValues(alpha: 0),
                        ],
                        stops: const [0, 0.68],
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
                    const SizedBox(height: 18),
                    Center(child: _PowerRing(status: status, onTap: toggle)),
                    const SizedBox(height: 14),
                    _statusLine(status),
                    const SizedBox(height: 2),
                    Center(
                      child: Text(
                        vpnEngine.isConnected ? stats.formattedDuration : '00:00:00',
                        style: Kv.g(
                          36,
                          FontWeight.w500,
                          ls: 2,
                          color: vpnEngine.isConnected ? Kv.text : Kv.muted.withValues(alpha: 0.6),
                        ).copyWith(fontFeatures: const [FontFeature.tabularFigures()], height: 44 / 36),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Center(child: _serverPill(server)),
                    if (vpnEngine.errorMessage != null) ...[
                      const SizedBox(height: 14),
                      _errorBox(vpnEngine.errorMessage!),
                    ],
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        _stat(Icons.speed_rounded, Kv.blueText, Kv.blue,
                            stats.pingMs > 0 ? '${stats.pingMs}' : '—', stats.pingMs > 0 ? ' ms' : '', 'Ping'),
                        const SizedBox(width: 10),
                        _stat(Icons.arrow_downward_rounded, Kv.green, Kv.green,
                            _speedValue(stats.downloadKbps), _speedUnit(stats.downloadKbps), 'Réception'),
                        const SizedBox(width: 10),
                        _stat(Icons.arrow_upward_rounded, Kv.amber, Kv.amber,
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
        );
      },
    );
  }

  // ---------- En-tête : initiale, « Bienvenue », nom, bouton Telegram ----------
  Widget _header(BuildContext context, String name) {
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: Kv.box(color: Kv.tile, radius: 14),
          alignment: Alignment.center,
          child: Text(name[0].toUpperCase(), style: Kv.g(18, FontWeight.w700, color: Kv.green)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Bienvenue', style: Kv.t(12, color: Kv.muted)),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Kv.g(20, FontWeight.w700, ls: 0.5),
              ),
            ],
          ),
        ),
        Tooltip(
          message: 'Rejoindre Telegram',
          child: KvSquareButton(
            onTap: () => AppInfo.openLink(context, AppInfo.telegramUrl),
            child: const KvIcon(KvGlyph.send, size: 20, color: Kv.blue, stroke: 2),
          ),
        ),
      ],
    );
  }

  // ---------- « • Protégé » ----------
  Widget _statusLine(VpnTunnelStatus s) {
    late final String label;
    late final Color color;
    switch (s) {
      case VpnTunnelStatus.connected:
        label = 'Protégé';
        color = Kv.green;
        break;
      case VpnTunnelStatus.connecting:
        label = 'Connexion…';
        color = Kv.amber;
        break;
      case VpnTunnelStatus.disconnecting:
        label = 'Déconnexion…';
        color = Kv.amber;
        break;
      case VpnTunnelStatus.error:
      case VpnTunnelStatus.killSwitchTriggered:
        label = 'Échec de connexion';
        color = Kv.red;
        break;
      case VpnTunnelStatus.disconnected:
        label = 'Non protégé';
        color = Kv.muted;
        break;
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
        const SizedBox(width: 8),
        Text(label, style: Kv.g(20, FontWeight.w600, color: color)),
      ],
    );
  }

  // ---------- Pastille du serveur ----------
  Widget _serverPill(VpnServer server) {
    final pc = Kv.protocolColor(server.protocol);
    return Material(
      color: Kv.card,
      shape: const StadiumBorder(side: BorderSide(color: Kv.border)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onBack,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(server.flag, style: const TextStyle(fontSize: 18)),
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Text(
                  server.nom,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Kv.t(13, w: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: pc.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(server.typeLabel, style: Kv.t(11, w: FontWeight.w600, color: pc)),
              ),
              const SizedBox(width: 6),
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
        color: Kv.red.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Kv.red.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, color: Kv.red, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(msg, style: Kv.t(13, color: const Color(0xFFFCA5A5)))),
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
        decoration: Kv.box(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: tint.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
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
                  children: [
                    TextSpan(text: unit, style: Kv.t(12, w: FontWeight.w500, color: Kv.muted)),
                  ],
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
    final expText = exp == null ? 'Sans limite' : 'Exp. ${DateFormat('dd/MM/yyyy').format(exp.toLocal())}';
    final bad = !q.available;
    final ringColor = bad ? Kv.red : Kv.green;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: Kv.box(radius: 20),
      child: Row(
        children: [
          SizedBox(
            width: 76,
            height: 76,
            child: CustomPaint(
              painter: KvRingPainter(
                fraction: q.unlimited ? 1 : (bad && q.isExhausted ? 1 : q.fraction),
                stroke: 8,
                track: Kv.border,
                color: q.unlimited ? Kv.green.withValues(alpha: 0.35) : ringColor,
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
                  q.unlimited ? 'FORFAIT ILLIMITÉ' : 'FORFAIT ${Kv.go(q.quotaGo).toUpperCase()}',
                  style: Kv.t(11, w: FontWeight.w600, color: Kv.muted, ls: 1.2),
                ),
                const SizedBox(height: 4),
                if (q.unlimited)
                  Text.rich(TextSpan(
                    text: Kv.go(q.usedGo),
                    style: Kv.g(22, FontWeight.w700, color: Kv.green),
                    children: [TextSpan(text: ' utilisés', style: Kv.t(13, w: FontWeight.w500, color: Kv.muted))],
                  ))
                else if (q.isExhausted)
                  Text('Quota épuisé', style: Kv.g(22, FontWeight.w700, color: Kv.red))
                else
                  Text.rich(TextSpan(
                    text: Kv.go(q.remainingGo),
                    style: Kv.g(22, FontWeight.w700, color: Kv.green),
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

/// Grand bouton rond : anneau en pointillés qui tourne, anneau vert,
/// pulsation quand c'est connecté.
class _PowerRing extends StatefulWidget {
  final VpnTunnelStatus status;
  final VoidCallback onTap;

  const _PowerRing({required this.status, required this.onTap});

  @override
  State<_PowerRing> createState() => _PowerRingState();
}

class _PowerRingState extends State<_PowerRing> with TickerProviderStateMixin {
  late final AnimationController _dots = AnimationController(vsync: this, duration: const Duration(seconds: 18))
    ..repeat();
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400))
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

    final iconColor = on ? Kv.green : (busy ? Kv.amber : (failed ? Kv.red : Kv.text));
    final label = on
        ? 'ARRÊTER'
        : busy
            ? (s == VpnTunnelStatus.connecting ? 'CONNEXION…' : 'ARRÊT…')
            : (failed ? 'RÉESSAYER' : 'CONNECTER');

    return SizedBox(
      width: 232,
      height: 232,
      child: AnimatedBuilder(
        animation: Listenable.merge([_dots, _pulse, _spin]),
        builder: (context, _) {
          final p = Curves.easeOut.transform(_pulse.value);
          return Stack(
            alignment: Alignment.center,
            children: [
              // Pulsation (connecté)
              if (on)
                Transform.scale(
                  scale: 1 + 0.32 * p,
                  child: Opacity(
                    opacity: 0.5 * (1 - p),
                    child: Container(
                      width: 160,
                      height: 160,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Kv.green, width: 2),
                      ),
                    ),
                  ),
                ),
              // Pointillés qui tournent
              Transform.rotate(
                angle: _dots.value * 6.283185307,
                child: CustomPaint(size: const Size(232, 232), painter: _DotsPainter()),
              ),
              // Anneau principal
              CustomPaint(
                size: const Size(200, 200),
                painter: KvRingPainter(
                  fraction: on ? 1 : (busy ? 0.25 : 0),
                  stroke: 8,
                  track: Kv.tile,
                  color: busy ? Kv.amber : Kv.green,
                  startAngle: busy ? _spin.value * 6.283185307 : -1.5707963,
                ),
              ),
              // Bouton central
              Material(
                color: Kv.card,
                shape: const CircleBorder(side: BorderSide(color: Kv.border)),
                elevation: 0,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: busy ? null : widget.onTap,
                  child: Container(
                    width: 144,
                    height: 144,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.55),
                          blurRadius: 50,
                          offset: const Offset(0, 18),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.power_settings_new_rounded, size: 42, color: iconColor),
                        const SizedBox(height: 8),
                        Text(label, style: Kv.t(10, w: FontWeight.w700, color: Kv.muted, ls: 1.5)),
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
    const r = 112.0;
    final paint = Paint()..color = Kv.dots;
    const n = 64; // un point tous les ~11 px, comme la maquette
    for (var i = 0; i < n; i++) {
      final a = i * 6.283185307 / n;
      canvas.drawCircle(Offset(c.dx + r * math.cos(a), c.dy + r * math.sin(a)), 1.1, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
