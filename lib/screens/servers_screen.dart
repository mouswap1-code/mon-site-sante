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
    final session = widget.vpnEngine.session;
    if (session == null) return;
    setState(() => _isRefreshing = true);
    try {
      final updated = await widget.supabaseService.refreshSession(session);
      widget.vpnEngine.setSession(updated);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Actualisation échouée : $e')),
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
                      'Config ${server.type.toUpperCase()} — ${server.nom}',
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
        final expiryText = session.code.expiresAt != null
            ? dateFmt.format(session.code.expiresAt!.toLocal())
            : 'Illimitée';

        return Scaffold(
          body: TchiromaBackground(
            child: RefreshIndicator(
              onRefresh: _refresh,
              color: TchiromaColors.accentCyan,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
                children: [
                  Row(
                    children: [
                      const TchiromaShieldLogo(size: 38),
                      const SizedBox(width:
