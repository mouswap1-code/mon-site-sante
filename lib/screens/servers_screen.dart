import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../models/vpn_models.dart';
import '../services/supabase_service.dart';
import '../services/vpn_engine_service.dart';
import '../theme/tchiroma_theme.dart';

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

  void _showGeneratedConfigPreview(VpnServer server) {
    final configText = widget.vpnEngine.generateServerConfig(server);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: TchiromaColors.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(server.flag, style: const TextStyle(fontSize: 22)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Config ${server.typeLabel} — ${server.nom}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy_rounded),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: configText));
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Configuration copiée.'),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                constraints: const BoxConstraints(maxHeight: 280),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: TchiromaColors.background,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: TchiromaColors.glassBorder),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    configText,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      color: TchiromaColors.accentCyan,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        );
      },
    );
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
    final quota = session.code.quotaForServer(server.id);
    final selected = widget.vpnEngine.selectedServer?.id == server.id;
    final quotaText = (quota == null || quota.quotaGo <= 0)
        ? 'Illimité'
        : '${quota.quotaGo.toStringAsFixed(0)} Go';
    final exp = quota?.expiresAt;
    final expText = exp != null
        ? ' · Expire le ${DateFormat('dd/MM/yyyy').format(exp.toLocal())}'
        : '';

    return GlassCard(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      borderColor: selected ? TchiromaColors.accentCyan : null,
      onTap: () {
        widget.vpnEngine.selectServer(server);
        widget.onSelectServer();
      },
      child: Row(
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
                const SizedBox(height: 4),
                Text(
                  server.endpointSummary,
                  style: const TextStyle(
                    fontSize: 12,
                    color: TchiromaColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    StatusBadge(
                      label: server.typeLabel,
                      showDot: false,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Quota : $quotaText$expText',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: TchiromaColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Voir la configuration',
            icon: const Icon(
              Icons.code_rounded,
              color: TchiromaColors.textSecondary,
            ),
            onPressed: () => _showGeneratedConfigPreview(server),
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
        final expiry = session.code.effectiveExpiry;
        final expiryText =
            expiry != null ? dateFmt.format(expiry.toLocal()) : 'Illimitée';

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
                        _infoRow(Icons.event_rounded, 'Expiration', expiryText),
                        _infoRow(
                          Icons.data_usage_rounded,
                          'Données utilisées',
                          '${session.device.dataUsedGb.toStringAsFixed(2)} Go',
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
