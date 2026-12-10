import 'package:flutter/material.dart';

import '../config/app_info.dart';
import '../models/vpn_models.dart';
import '../services/vpn_engine_service.dart';
import '../theme/tchiroma_theme.dart';
import '../widgets/connect_orb.dart';
import '../widgets/quota_bar.dart';

class ConnectionScreen extends StatelessWidget {
  final VpnEngineService vpnEngine;
  final VoidCallback onBack;

  const ConnectionScreen({
    super.key,
    required this.vpnEngine,
    required this.onBack,
  });

  String _statusText(VpnTunnelStatus s) {
    switch (s) {
      case VpnTunnelStatus.connecting:
        return 'Connexion en cours…';
      case VpnTunnelStatus.connected:
        return 'Connecté';
      case VpnTunnelStatus.disconnecting:
        return 'Déconnexion…';
      case VpnTunnelStatus.error:
      case VpnTunnelStatus.killSwitchTriggered:
        return 'Échec de connexion';
      case VpnTunnelStatus.disconnected:
        return 'Non connecté';
    }
  }

  Color _statusColor(VpnTunnelStatus s) {
    switch (s) {
      case VpnTunnelStatus.connected:
        return TchiromaColors.success;
      case VpnTunnelStatus.connecting:
      case VpnTunnelStatus.disconnecting:
        return TchiromaColors.warning;
      case VpnTunnelStatus.error:
      case VpnTunnelStatus.killSwitchTriggered:
        return TchiromaColors.danger;
      case VpnTunnelStatus.disconnected:
        return TchiromaColors.textSecondary;
    }
  }

  Widget _stat(IconData icon, Color color, String value, String label) {
    return Expanded(
      child: Column(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.14),
            ),
            child: Icon(icon, size: 19, color: color),
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: TchiromaColors.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(fontSize: 11.5, color: TchiromaColors.textSecondary),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: vpnEngine,
      builder: (context, _) {
        final server = vpnEngine.selectedServer;
        final session = vpnEngine.session;
        final status = vpnEngine.status;
        final stats = vpnEngine.stats;

        if (server == null || session == null) {
          return Scaffold(
            body: TchiromaBackground(
              child: Center(
                child: TextButton(
                  onPressed: onBack,
                  child: const Text('Aucun serveur. Retour'),
                ),
              ),
            ),
          );
        }

        void toggle() {
          if (vpnEngine.isConnected) {
            vpnEngine.disconnect();
          } else {
            vpnEngine.resetKillSwitch();
            vpnEngine.connect();
          }
        }

        final clientName = session.code.nom.trim().isEmpty ? AppInfo.name : session.code.nom;
        final color = _statusColor(status);

        return Scaffold(
          floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
          floatingActionButton: TelegramJoinButton(
            onTap: () => AppInfo.openLink(context, AppInfo.telegramUrl),
          ),
          body: TchiromaBackground(
            child: SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 120),
                children: [
                  // ---- En-tête : nom du client ----
                  Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back_rounded),
                        onPressed: onBack,
                      ),
                      const SizedBox(width: 2),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Bienvenue',
                              style: TextStyle(fontSize: 12, color: TchiromaColors.textSecondary),
                            ),
                            Text(
                              clientName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                color: TchiromaColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          color: color.withValues(alpha: 0.12),
                          border: Border.all(color: color.withValues(alpha: 0.45)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              status == VpnTunnelStatus.connected ? 'En ligne' : 'Hors ligne',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // ---- Bouton rond de connexion ----
                  Center(child: ConnectOrb(status: status, onTap: toggle)),
                  const SizedBox(height: 14),
                  Text(
                    _statusText(status),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: color),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    vpnEngine.isConnected
                        ? stats.formattedDuration
                        : (vpnEngine.isBusy ? 'Veuillez patienter' : 'Touchez le bouclier pour vous connecter'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: vpnEngine.isConnected ? 18 : 13,
                      fontWeight: vpnEngine.isConnected ? FontWeight.w700 : FontWeight.w400,
                      letterSpacing: vpnEngine.isConnected ? 1.5 : 0,
                      color: TchiromaColors.textSecondary,
                    ),
                  ),

                  if (vpnEngine.errorMessage != null) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color.fromRGBO(239, 68, 68, 0.12),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color.fromRGBO(239, 68, 68, 0.35)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.error_outline_rounded, color: TchiromaColors.danger, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              vpnEngine.errorMessage!,
                              style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),

                  // ---- Statistiques ----
                  GlassCard(
                    padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 6),
                    child: Row(
                      children: [
                        _stat(Icons.speed_rounded, TchiromaColors.accentCyan,
                            stats.pingMs > 0 ? '${stats.pingMs} ms' : '—', 'Ping'),
                        _stat(Icons.arrow_downward_rounded, TchiromaColors.success,
                            VpnLiveStats.formatSpeed(stats.downloadKbps), 'Réception'),
                        _stat(Icons.arrow_upward_rounded, TchiromaColors.warning,
                            VpnLiveStats.formatSpeed(stats.uploadKbps), 'Envoi'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // ---- Serveur choisi ----
                  GlassCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Text(server.flag, style: const TextStyle(fontSize: 28)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    server.nom,
                                    style: const TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w800,
                                      color: TchiromaColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    server.typeLabel,
                                    style: const TextStyle(fontSize: 12, color: TchiromaColors.accentCyan),
                                  ),
                                ],
                              ),
                            ),
                            if (!vpnEngine.isConnected && !vpnEngine.isBusy)
                              TextButton.icon(
                                onPressed: onBack,
                                icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                                label: const Text('Changer'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        QuotaBar(state: session.quotaState(server.id)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
