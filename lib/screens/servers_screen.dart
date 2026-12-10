import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/vpn_models.dart';
import '../services/supabase_service.dart';
import '../services/vpn_engine_service.dart';
import '../config/app_info.dart';
import '../theme/tchiroma_theme.dart';
import 'profile_screen.dart';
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

  /// Logo au centre de la barre du bas : ouvre la connexion du serveur choisi.
  Widget _centerLogoButton() {
    return GestureDetector(
      onTap: () {
        if (widget.vpnEngine.selectedServer != null) widget.onSelectServer();
      },
      child: Container(
        width: 72,
        height: 72,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: TchiromaColors.accentGradient,
          boxShadow: [
            BoxShadow(
              color: TchiromaColors.accentCyan.withValues(alpha: 0.45),
              blurRadius: 18,
              spreadRadius: 1,
            ),
          ],
        ),
        child: Container(
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: TchiromaColors.surfaceDark,
          ),
          alignment: Alignment.center,
          child: const TchiromaShieldLogo(size: 40),
        ),
      ),
    );
  }

  /// Barre du bas avec un demi-cercle au milieu pour le logo.
  Widget _bottomBar() {
    Widget item(IconData icon, String label, bool active, VoidCallback onTap) {
      final c = active ? TchiromaColors.accentCyan : TchiromaColors.textSecondary;
      return Expanded(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: c, size: 25),
                const SizedBox(height: 3),
                Text(
                  label,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return BottomAppBar(
      shape: const CircularNotchedRectangle(),
      notchMargin: 8,
      color: TchiromaColors.surfaceDark,
      elevation: 12,
      height: 70,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        children: [
          item(Icons.dns_rounded, 'Serveurs', true, () {}),
          const SizedBox(width: 84), // place du logo
          item(Icons.person_rounded, 'Profil', false, _openProfile),
        ],
      ),
    );
  }

  void _openProfile() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ProfileScreen(
          supabaseService: widget.supabaseService,
          vpnEngine: widget.vpnEngine,
          onLoggedOut: widget.onDeactivate,
        ),
      ),
    );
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
          extendBody: true,
          floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
          floatingActionButton: _centerLogoButton(),
          bottomNavigationBar: _bottomBar(),
          body: TchiromaBackground(
            child: RefreshIndicator(
              onRefresh: _refresh,
              color: TchiromaColors.accentCyan,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 130),
                children: [
                  Row(
                    children: [
                      const TchiromaShieldLogo(size: 38),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          AppInfo.name,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.2,
                            color: TchiromaColors.textPrimary,
                          ),
                        ),
                      ),
                      InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _isRefreshing ? null : _refresh,
                        child: Container(
                          width: 42,
                          height: 42,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: TchiromaColors.glassFillStrong,
                            border: Border.all(color: TchiromaColors.accentCyan, width: 1.4),
                          ),
                          child: _isRefreshing
                              ? const CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: TchiromaColors.accentCyan,
                                )
                              : const Icon(
                                  Icons.refresh_rounded,
                                  size: 20,
                                  color: TchiromaColors.accentCyan,
                                ),
                        ),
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
