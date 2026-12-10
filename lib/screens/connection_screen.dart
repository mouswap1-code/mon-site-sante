import 'package:flutter/material.dart';

import '../models/vpn_models.dart';
import '../services/vpn_engine_service.dart';
import '../theme/tchiroma_theme.dart';
import '../widgets/quota_bar.dart';

class ConnectionScreen extends StatelessWidget {
  final VpnEngineService vpnEngine;
  final VoidCallback onBack;

  const ConnectionScreen({
    super.key,
    required this.vpnEngine,
    required this.onBack,
  });

  String _statusLabel(VpnTunnelStatus s) {
    switch (s) {
      case VpnTunnelStatus.disconnected:
        return 'Déconnecté';
      case VpnTunnelStatus.connecting:
        return 'Connexion...';
      case VpnTunnelStatus.connected:
        return 'Connecté';
      case VpnTunnelStatus.disconnecting:
        return 'Déconnexion...';
      case VpnTunnelStatus.killSwitchTriggered:
        return 'Kill Switch actif';
      case VpnTunnelStatus.error:
        return 'Erreur';
    }
  }

  BadgeVariant _statusVariant(VpnTunnelStatus s) {
    switch (s) {
      case VpnTunnelStatus.connected:
        return BadgeVariant.success;
      case VpnTunnelStatus.connecting:
      case VpnTunnelStatus.disconnecting:
        return BadgeVariant.warning;
      case VpnTunnelStatus.killSwitchTriggered:
      case VpnTunnelStatus.error:
        return BadgeVariant.danger;
      case VpnTunnelStatus.disconnected:
        return BadgeVariant.info;
    }
  }

  Widget _statCard(String label, String value, IconData icon) {
    return Expanded(
      child: GlassCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: TchiromaColors.accentCyan),
            const SizedBox(height: 8),
            Text(
              value,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: TchiromaColors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: TchiromaColors.textSecondary,
              ),
            ),
          ],
        ),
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

        final String buttonLabel;
        final IconData buttonIcon;
        final VoidCallback onPressed;
        if (vpnEngine.isConnected) {
          buttonLabel = 'Déconnecter';
          buttonIcon = Icons.power_settings_new_rounded;
          onPressed = () {
            vpnEngine.disconnect();
          };
        } else {
          buttonLabel = 'Se connecter';
          buttonIcon = Icons.shield_outlined;
          onPressed = () {
            vpnEngine.resetKillSwitch();
            vpnEngine.connect();
          };
        }

        return Scaffold(
          body: TchiromaBackground(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
              children: [
                Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back_rounded),
                      onPressed: onBack,
                    ),
                    const SizedBox(width: 4),
                    const Expanded(
                      child: Text(
                        'Connexion',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: TchiromaColors.textPrimary,
                        ),
                      ),
                    ),
                    StatusBadge(
                      label: _statusLabel(status),
                      variant: _statusVariant(status),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Center(child: TchiromaShieldLogo(size: 96)),
                const SizedBox(height: 18),
                GlassCard(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(server.flag, style: const TextStyle(fontSize: 30)),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              server.nom,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: TchiromaColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            const SizedBox(height: 6),
                            StatusBadge(label: server.typeLabel, showDot: false),
                            if (vpnEngine.session != null) ...[
                              const SizedBox(height: 10),
                              QuotaBar(
                                state: vpnEngine.session!.quotaState(server.id),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                GradientButton(
                  label: buttonLabel,
                  icon: buttonIcon,
                  isLoading: vpnEngine.isBusy,
                  onPressed: onPressed,
                ),
                if (vpnEngine.errorMessage != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color.fromRGBO(239, 68, 68, 0.12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color.fromRGBO(239, 68, 68, 0.35),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          color: TchiromaColors.danger,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            vpnEngine.errorMessage!,
                            style: const TextStyle(
                              color: Color(0xFFFCA5A5),
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    _statCard('Ping', stats.pingMs > 0 ? '${stats.pingMs} ms' : '—', Icons.speed_rounded),
                    const SizedBox(width: 12),
                    _statCard('Durée', stats.formattedDuration,
                        Icons.timer_outlined),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _statCard(
                      'Téléchargement',
                      VpnLiveStats.formatSpeed(stats.downloadKbps),
                      Icons.arrow_downward_rounded,
                    ),
                    const SizedBox(width: 12),
                    _statCard(
                      'Envoi',
                      VpnLiveStats.formatSpeed(stats.uploadKbps),
                      Icons.arrow_upward_rounded,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                GlassCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.gpp_good_outlined,
                        color: TchiromaColors.accentCyan,
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Kill Switch',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: TchiromaColors.textPrimary,
                          ),
                        ),
                      ),
                      Switch(
                        value: vpnEngine.killSwitchEnabled,
                        onChanged: vpnEngine.toggleKillSwitch,
                      ),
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
}
