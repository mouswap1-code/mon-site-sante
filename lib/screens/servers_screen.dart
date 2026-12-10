import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/vpn_models.dart';
import '../services/supabase_service.dart';
import '../services/vpn_engine_service.dart';
import '../theme/tchiroma_theme.dart';
import '../widgets/quota_bar.dart';

class ServersScreen extends StatefulWidget {
  final SupabaseService supabaseService;
  final VpnEngineService vpnEngine;
  final VoidCallback onSelectServer;
  final VoidCallback onDeactivate;

  const ServersScreen({
    super.key,
    required this.supabaseService,
    required this.vpnEngine,
    required this.onSelectServer,
    required this.onDeactivate,
  });

  @override
  State<ServersScreen> createState() => _ServersScreenState();
}

class _ServersScreenState extends State<ServersScreen> {
  bool _isRefreshing = false;

  Future<void> _refresh() async {
    setState(() => _isRefreshing = true);
    try {
      await widget.vpnEngine.syncNow();
      final err = widget.vpnEngine.syncError;
      if (err != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Actualisation échouée : $err')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  Future<void> _confirmLogout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: TchiromaColors.surfaceDark,
        title: const Text('Changer de code ?'),
        content: const Text(
          'La connexion VPN active sera fermée et ce code sera retiré de l\'application.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Confirmer',
              style: TextStyle(color: TchiromaColors.danger),
            ),
          ),
        ],
      ),
    );
    if (ok == true) {
      await widget.vpnEngine.disconnect();
      await widget.supabaseService.clearSession();
      widget.vpnEngine.setSession(null);
      widget.onDeactivate();
    }
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Icon(icon, size: 17, color: TchiromaColors.textSecondary),
          const SizedBox(width: 8),
          Text(
            '$label : ',
            style: const TextStyle(
              fontSize: 13,
              color: TchiromaColors.textSecondary,
            ),
          ),
          Expanded(
            child: Text(
              value,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: TchiromaColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _serverTile(ClientSession session, VpnServer server) {
    final q = session.quotaState(server.id);
    final selected = widget.vpnEngine.selectedServer?.id == server.id;

    return GlassCard(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      borderColor: selected ? TchiromaColors.accentCyan : null,
      onTap: () {
        widget.vpnEngine.selectServer(server);
        widget.onSelectServer();
      },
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
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: TchiromaColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    StatusBadge(label: server.typeLabel, showDot: false),
                    if (!q.available) ...[
                      const SizedBox(width: 8),
                      StatusBadge(
                        label: q.isExpired ? 'Expiré' : 'Épuisé',
                        variant: BadgeVariant.danger,
                        showDot: false,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                QuotaBar(state: q),
              ],
            ),
          ),
          const SizedBox(width: 6),
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Icon(
              Icons.chevron_right_rounded,
              color: TchiromaColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.vpnEngine,
      builder: (context, _) {
        final session = widget.vpnEngine.session;
        if (session == null) {
          return const SizedBox.shrink();
        }

        final dateFmt = DateFormat('dd/MM/yyyy');
        // Date d'expiration de l'appareil (définie dans le panel).
        final expiry = session.device.expiresAt;
        final expiryText = expiry == null
            ? 'Illimitée'
            : (session.device.isExpired
                ? 'Expiré le ${dateFmt.format(expiry.toLocal())}'
                : dateFmt.format(expiry.toLocal()));

        return Scaffold(
          body: TchiromaBackground(
            child: RefreshIndicator(
              onRefresh: _refresh,
              color: TchiromaColors.accentCyan,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
                children: [
                  Row(
                    children: [
                      const TchiromaShieldLogo(size: 38),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'TCHIROMA VPN',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.2,
                            color: TchiromaColors.textPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Changer de code',
                        icon: const Icon(
                          Icons.logout_rounded,
                          color: TchiromaColors.textSecondary,
                        ),
                        onPressed: _confirmLogout,
                      ),
                    ],
                  ),
                  if (_isRefreshing) ...[
                    const SizedBox(height: 10),
                    const LinearProgressIndicator(
                      color: TchiromaColors.accentCyan,
                      backgroundColor: TchiromaColors.surfaceDark,
                    ),
                  ],
                  if (widget.vpnEngine.accessMessage != null) ...[
                    const SizedBox(height: 16),
                    GlassCard(
                      borderColor: TchiromaColors.danger,
                      backgroundColor: const Color.fromRGBO(239, 68, 68, 0.10),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.block_rounded,
                            color: TchiromaColors.danger,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              widget.vpnEngine.accessMessage!,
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
                  const SizedBox(height: 20),
                  GlassCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                session.code.nom,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: TchiromaColors.textPrimary,
                                ),
                              ),
                            ),
                            StatusBadge(
                              label: widget.vpnEngine.accessMessage != null
                                  ? 'Suspendu'
                                  : (session.isDemo ? 'Démo' : 'Actif'),
                              variant: widget.vpnEngine.accessMessage != null
                                  ? BadgeVariant.danger
                                  : (session.isDemo
                                      ? BadgeVariant.warning
                                      : BadgeVariant.success),
                            ),
                          ],
                        ),
                        _infoRow(Icons.event_rounded, 'Expiration appareil', expiryText),
                        _infoRow(
                          Icons.data_usage_rounded,
                          'Données utilisées',
                          formatGo(session.device.dataUsedGb),
                        ),
                        _infoRow(
                          Icons.smartphone_rounded,
                          'Appareil',
                          session.device.deviceId,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  const Text(
                    'Serveurs disponibles',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: TchiromaColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Touchez un serveur pour continuer. Tirez vers le bas pour actualiser.',
                    style: TextStyle(
                      fontSize: 12,
                      color: TchiromaColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (session.servers.isEmpty &&
                      widget.vpnEngine.accessMessage == null)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: Text(
                        'Aucun serveur disponible pour le moment.',
                        style: TextStyle(
                          fontSize: 13,
                          color: TchiromaColors.textSecondary,
                        ),
                      ),
                    ),
                  for (final server in session.servers)
                    _serverTile(session, server),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
