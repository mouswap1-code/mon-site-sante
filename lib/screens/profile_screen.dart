import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../config/app_info.dart';
import '../models/vpn_models.dart';
import '../services/supabase_service.dart';
import '../services/vpn_engine_service.dart';
import '../theme/kamer_design.dart';
import '../theme/tchiroma_theme.dart';
import '../widgets/quota_bar.dart';
import '../widgets/social_buttons.dart';
import 'shop_screen.dart';

/// Profil du client : abonnement, appareil, changement de code, support, déconnexion.
class ProfileScreen extends StatefulWidget {
  final SupabaseService supabaseService;
  final VpnEngineService vpnEngine;

  /// Appelé après la déconnexion (retour à l'écran d'activation).
  final VoidCallback onLoggedOut;

  const ProfileScreen({
    super.key,
    required this.supabaseService,
    required this.vpnEngine,
    required this.onLoggedOut,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool _showCode = false;
  bool _refreshing = false;

  VpnEngineService get _engine => widget.vpnEngine;

  String _mask(String code) {
    if (code.length <= 8) return code;
    return '${code.substring(0, 6)}${'•' * (code.length - 10).clamp(3, 12).toInt()}${code.substring(code.length - 4)}';
  }

  void _copy(String text, String what) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$what copié.'), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    await _engine.syncNow();
    if (!mounted) return;
    setState(() => _refreshing = false);
    final err = _engine.syncError;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(err == null ? 'Compte à jour.' : 'Actualisation échouée : $err'),
      ),
    );
  }

  /// Saisir un autre code sans se déconnecter : l'ancien reste actif si le nouveau échoue.
  Future<void> _changeCode() async {
    final ctrl = TextEditingController();
    String? error;
    bool loading = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: TchiromaColors.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            Future<void> submit() async {
              final code = ctrl.text.trim();
              if (code.isEmpty) {
                setSheet(() => error = 'Saisissez le nouveau code.');
                return;
              }
              setSheet(() {
                loading = true;
                error = null;
              });
              try {
                // Envoie d'abord la consommation en attente de l'ancien code.
                await _engine.syncNow();
                final session = await widget.supabaseService.activateCode(code);
                if (_engine.isConnected || _engine.isBusy) {
                  await _engine.disconnect();
                }
                _engine.setSession(session);
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Nouveau code activé.')),
                  );
                }
              } catch (e) {
                setSheet(() {
                  loading = false;
                  error = e.toString();
                });
              }
            }

            return Padding(
              padding: EdgeInsets.fromLTRB(
                20, 18, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Entrer un autre code',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: TchiromaColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Votre code actuel reste actif si le nouveau code est refusé.',
                    style: TextStyle(fontSize: 12.5, color: TchiromaColors.textSecondary),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: ctrl,
                    autofocus: true,
                    textCapitalization: TextCapitalization.characters,
                    autocorrect: false,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.2,
                      color: TchiromaColors.textPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: 'TCH-XXXXXXXXXXXX',
                      prefixIcon: const Icon(Icons.vpn_key_rounded, color: TchiromaColors.accentCyan),
                      suffixIcon: IconButton(
                        tooltip: 'Coller',
                        icon: const Icon(Icons.content_paste_rounded, size: 20),
                        onPressed: () async {
                          final clip = await Clipboard.getData('text/plain');
                          if (clip?.text != null) {
                            final t = clip!.text!.trim();
                            ctrl.text = SupabaseService.normalizeInput(t);
                          }
                        },
                      ),
                    ),
                    onSubmitted: (_) => submit(),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 10),
                    Text(error!, style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 13)),
                  ],
                  const SizedBox(height: 16),
                  GradientButton(
                    label: 'Activer ce code',
                    icon: Icons.check_circle_outline_rounded,
                    isLoading: loading,
                    onPressed: loading ? null : submit,
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: TchiromaColors.surfaceDark,
        title: const Text('Se déconnecter ?'),
        content: const Text(
          'Le VPN sera coupé et votre code sera retiré de cet appareil. '
          'Vous pourrez le saisir à nouveau plus tard.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Se déconnecter', style: TextStyle(color: TchiromaColors.danger)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _engine.disconnect();
    await _engine.syncNow();
    await widget.supabaseService.clearSession();
    _engine.setSession(null);
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.onLoggedOut();
  }

  Widget _section(String title, List<Widget> children) {
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                fontSize: 11.5,
                letterSpacing: 1.1,
                fontWeight: FontWeight.w700,
                color: TchiromaColors.textSecondary,
              ),
            ),
          ),
          GlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Column(children: children),
          ),
        ],
      ),
    );
  }

  Widget _row(IconData icon, String label, String value, {Widget? trailing, Color? valueColor}) {
    return ListTile(
      dense: true,
      leading: Icon(icon, color: TchiromaColors.accentCyan, size: 21),
      title: Text(label, style: const TextStyle(fontSize: 12.5, color: TchiromaColors.textSecondary)),
      subtitle: Text(
        value,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: valueColor ?? TchiromaColors.textPrimary,
        ),
      ),
      trailing: trailing,
    );
  }

  Widget _action(IconData icon, String label, VoidCallback onTap, {Color? color, String? hint}) {
    return ListTile(
      leading: Icon(icon, color: color ?? TchiromaColors.accentCyan),
      title: Text(label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
      subtitle: hint == null
          ? null
          : Text(hint, style: const TextStyle(fontSize: 12, color: TchiromaColors.textSecondary)),
      trailing: const Icon(Icons.chevron_right_rounded, color: TchiromaColors.textSecondary),
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _engine,
      builder: (context, _) {
        final session = _engine.session;
        if (session == null) return const Scaffold(body: TchiromaBackground(child: SizedBox()));

        final fmt = DateFormat('dd/MM/yyyy');
        final fmtTime = DateFormat('dd/MM/yyyy HH:mm');
        final dev = session.device;
        final suspended = _engine.accessMessage != null;
        final devExp = dev.expiresAt;
        final available = session.servers.where((s) => session.quotaState(s.id).available).length;
        final initial = session.code.nom.trim().isEmpty ? '?' : session.code.nom.trim()[0].toUpperCase();
        final last = _engine.lastSyncAt;

        return Scaffold(
          body: TchiromaBackground(
            child: SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back_rounded),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const SizedBox(width: 4),
                      Expanded(child: KvGoldText('MON PROFIL', style: Kv.c(20, ls: 1.5))),
                      IconButton(
                        tooltip: 'Actualiser',
                        onPressed: _refreshing ? null : _refresh,
                        icon: _refreshing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // En-tête
                  GlassCard(
                    child: Row(
                      children: [
                        Container(
                          width: 62,
                          height: 62,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: TchiromaColors.accentGradient,
                          ),
                          child: Text(
                            initial,
                            style: Kv.c(26, color: TchiromaColors.ink, ls: 0),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                session.code.nom.toUpperCase(),
                                style: Kv.c(18, ls: 1),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                dev.nom,
                                style: const TextStyle(fontSize: 12.5, color: TchiromaColors.textSecondary),
                              ),
                              const SizedBox(height: 8),
                              StatusBadge(
                                label: suspended
                                    ? 'Suspendu'
                                    : (dev.isExpired ? 'Expiré' : 'Abonnement actif'),
                                variant: (suspended || dev.isExpired)
                                    ? BadgeVariant.danger
                                    : BadgeVariant.success,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (suspended) ...[
                    const SizedBox(height: 10),
                    Text(
                      _engine.accessMessage!,
                      style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 13),
                    ),
                  ],

                  _section('Abonnement', [
                    _row(
                      Icons.vpn_key_rounded,
                      'Code d\'activation',
                      _showCode ? session.code.code : _mask(session.code.code),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: _showCode ? 'Masquer' : 'Afficher',
                            icon: Icon(_showCode ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 20),
                            onPressed: () => setState(() => _showCode = !_showCode),
                          ),
                          IconButton(
                            tooltip: 'Copier',
                            icon: const Icon(Icons.copy_rounded, size: 19),
                            onPressed: () => _copy(session.code.code, 'Code'),
                          ),
                        ],
                      ),
                    ),
                    _row(
                      Icons.event_rounded,
                      'Expiration de l\'appareil',
                      devExp == null
                          ? 'Illimitée'
                          : (dev.isExpired ? 'Expiré le ${fmt.format(devExp.toLocal())}' : fmt.format(devExp.toLocal())),
                      valueColor: dev.isExpired ? TchiromaColors.danger : null,
                    ),
                    _row(Icons.data_usage_rounded, 'Données utilisées (total)', formatGo(dev.dataUsedGb)),
                    _row(Icons.dns_rounded, 'Serveurs', '$available disponible(s) sur ${session.servers.length}'),
                    _row(
                      Icons.sync_rounded,
                      'Dernière synchronisation',
                      last == null ? 'Pas encore synchronisé' : fmtTime.format(last.toLocal()),
                    ),
                  ]),

                  if (session.servers.isNotEmpty)
                    _section('Consommation par serveur', [
                      for (final s in session.servers)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Text(s.flag, style: const TextStyle(fontSize: 18)),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(s.nom, style: const TextStyle(fontWeight: FontWeight.w700)),
                                  ),
                                  Text(s.typeLabel, style: const TextStyle(fontSize: 11.5, color: TchiromaColors.textSecondary)),
                                ],
                              ),
                              const SizedBox(height: 8),
                              QuotaBar(state: session.quotaState(s.id)),
                            ],
                          ),
                        ),
                    ]),

                  _section('Appareil', [
                    _row(Icons.smartphone_rounded, 'Nom de l\'appareil', dev.nom),
                    _row(
                      Icons.fingerprint_rounded,
                      'Identifiant',
                      dev.deviceId,
                      trailing: IconButton(
                        tooltip: 'Copier',
                        icon: const Icon(Icons.copy_rounded, size: 19),
                        onPressed: () => _copy(dev.deviceId, 'Identifiant'),
                      ),
                    ),
                  ]),

                  _section('Mon compte', [
                    _action(
                      Icons.swap_horiz_rounded,
                      'Entrer un autre code',
                      _changeCode,
                      hint: 'Changer de code sans vous déconnecter',
                    ),
                    _action(Icons.refresh_rounded, 'Actualiser mon compte', _refresh,
                        hint: 'Récupérer les dernières infos du serveur'),
                  ]),

                  _section('Abonnement', [
                    _action(
                      Icons.shopping_cart_rounded,
                      'Acheter / recharger un forfait',
                      () => Navigator.of(context).push<bool>(
                        MaterialPageRoute(
                          builder: (_) => ShopScreen(supabaseService: widget.supabaseService, vpnEngine: widget.vpnEngine),
                        ),
                      ),
                      color: Kv.goldText,
                      hint: 'Paiement Orange Money, Go ajoutés automatiquement',
                    ),
                  ]),

                  _section('Aide et contact', [
                    _action(
                      Icons.chat_rounded,
                      'Chaîne WhatsApp',
                      () => AppInfo.openLink(context, AppInfo.whatsappUrl),
                      color: whatsappGreen,
                      hint: 'Acheter un code, assistance, nouveautés',
                    ),
                    _action(
                      Icons.send_rounded,
                      'Canal Telegram',
                      () => AppInfo.openLink(context, AppInfo.telegramUrl),
                      color: telegramBlue,
                      hint: 't.me/moustvpn',
                    ),
                  ]),

                  _section('À propos', [
                    _row(Icons.info_outline_rounded, AppInfo.name, 'Version ${AppInfo.version} · Développé par ${AppInfo.developer}'),
                  ]),

                  const SizedBox(height: 26),
                  SizedBox(
                    height: 52,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: TchiromaColors.danger,
                        side: const BorderSide(color: TchiromaColors.danger),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      ),
                      onPressed: _logout,
                      icon: const Icon(Icons.logout_rounded),
                      label: const Text('Se déconnecter', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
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
