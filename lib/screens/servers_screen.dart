import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../config/app_info.dart';
import '../models/vpn_models.dart';
import '../services/supabase_service.dart';
import '../services/vpn_engine_service.dart';
import '../theme/kamer_design.dart';
import 'profile_screen.dart';

/// Liste des serveurs (design « nouveau dashboard »).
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
  String _filter = 'Tous';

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
      if (mounted) setState(() => _isRefreshing = false);
    }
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

  void _openConnection() {
    if (widget.vpnEngine.selectedServer != null) widget.onSelectServer();
  }

  // ---------- En-tête ----------
  Widget _header() {
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: Kv.green, borderRadius: BorderRadius.circular(14)),
          alignment: Alignment.center,
          child: const KvIcon(KvGlyph.shieldBolt, size: 24, color: Kv.greenInk),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(AppInfo.name, style: Kv.g(22, FontWeight.w700, ls: 1))),
        KvSquareButton(
          onTap: _isRefreshing ? null : _refresh,
          child: _isRefreshing
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: Kv.blueText),
                )
              : const Icon(Icons.refresh_rounded, size: 22, color: Kv.blueText),
        ),
      ],
    );
  }

  // ---------- Carte du compte ----------
  Widget _accountCard(ClientSession session) {
    final engine = widget.vpnEngine;
    final suspended = engine.accessMessage != null;
    final name = session.code.nom.trim().isEmpty ? '?' : session.code.nom.trim();

    final String badge;
    final Color badgeColor;
    if (suspended) {
      badge = 'Suspendu';
      badgeColor = Kv.red;
    } else if (session.device.isExpired) {
      badge = 'Expiré';
      badgeColor = Kv.red;
    } else if (session.isDemo) {
      badge = 'Démo';
      badgeColor = Kv.amber;
    } else {
      badge = 'Actif';
      badgeColor = Kv.green;
    }

    final fmt = DateFormat('dd/MM/yyyy');
    final exp = session.device.expiresAt;
    final expText = exp == null
        ? 'Illimitée'
        : (session.device.isExpired ? 'Expiré le ${fmt.format(exp.toLocal())}' : fmt.format(exp.toLocal()));

    Widget tile(String label, String value, {Color? valueColor}) => Expanded(
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(color: Kv.tile, borderRadius: BorderRadius.circular(14)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Kv.t(11, color: Kv.muted)),
                const SizedBox(height: 2),
                Text(value, style: Kv.t(14, w: FontWeight.w600, color: valueColor ?? Kv.text)),
              ],
            ),
          ),
        );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: Kv.box(radius: 22),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: Kv.tile, borderRadius: BorderRadius.circular(12)),
                alignment: Alignment.center,
                child: Text(name[0].toUpperCase(), style: Kv.g(16, FontWeight.w700, color: Kv.green)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Kv.g(18, FontWeight.w700)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(width: 6, height: 6, decoration: BoxDecoration(shape: BoxShape.circle, color: badgeColor)),
                    const SizedBox(width: 6),
                    Text(badge, style: Kv.t(12, w: FontWeight.w600, color: badgeColor)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              tile('Expiration appareil', expText, valueColor: session.device.isExpired ? Kv.red : null),
              const SizedBox(width: 8),
              tile('Données utilisées', Kv.go(session.device.dataUsedGb)),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(color: Kv.tile, borderRadius: BorderRadius.circular(14)),
            child: Row(
              children: [
                const Icon(Icons.smartphone_rounded, size: 16, color: Kv.muted),
                const SizedBox(width: 10),
                Text('Appareil', style: Kv.t(11, color: Kv.muted)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    session.device.deviceId,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: Kv.mono, fontSize: 12, fontWeight: FontWeight.w500, color: Kv.text),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------- Filtres (Tous / WebSocket / V2Ray...) ----------
  Widget _filters(List<String> labels) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: Kv.box(radius: 14),
      child: Row(
        children: [
          for (final l in labels)
            Expanded(
              child: GestureDetector(
                onTap: () => setState(() => _filter = l),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: 36,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: _filter == l ? Kv.border : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    l,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Kv.t(13, w: FontWeight.w600, color: _filter == l ? Kv.text : Kv.muted),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ---------- Carte d'un serveur ----------
  Widget _serverCard(ClientSession session, VpnServer server) {
    final q = session.quotaState(server.id);
    final selected = widget.vpnEngine.selectedServer?.id == server.id;
    final pc = Kv.protocolColor(server.protocol);
    final fmt = DateFormat('dd/MM/yyyy');
    final exp = q.expiresAt;

    Widget usage;
    if (q.unlimited) {
      usage = Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: Kv.green, borderRadius: BorderRadius.circular(999)),
            child: Text('∞ Illimité', style: Kv.t(12, w: FontWeight.w700, color: Kv.greenInk)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text('${Kv.go(q.usedGo)} utilisés', style: Kv.t(12, color: Kv.muted))),
          if (exp != null)
            Text(
              'Exp. ${fmt.format(exp.toLocal())}',
              style: Kv.t(11, color: q.isExpired ? Kv.red : Kv.muted),
            ),
        ],
      );
    } else {
      final barColor = !q.available ? Kv.red : (q.fraction >= 0.9 ? Kv.red : (q.fraction >= 0.7 ? Kv.amber : Kv.green));
      usage = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text.rich(TextSpan(
                  text: Kv.go(q.usedGo),
                  style: Kv.t(12, w: FontWeight.w600, color: Kv.text),
                  children: [TextSpan(text: ' / ${Kv.go(q.quotaGo)}', style: Kv.t(12, color: Kv.muted))],
                )),
              ),
              Text(
                q.isExhausted ? 'Quota épuisé' : '${Kv.go(q.remainingGo)} restants',
                style: Kv.t(12, w: FontWeight.w600, color: q.isExhausted ? Kv.red : Kv.green),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: q.fraction,
              minHeight: 6,
              color: barColor,
              backgroundColor: Kv.border,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            exp == null
                ? 'Sans date limite'
                : '${q.isExpired ? 'Expiré le' : 'Expire le'} ${fmt.format(exp.toLocal())}',
            style: Kv.t(11, color: q.isExpired ? Kv.red : Kv.muted),
          ),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: selected ? Kv.green.withValues(alpha: 0.06) : Kv.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: selected ? Kv.green : Kv.border, width: 1.5),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () {
            widget.vpnEngine.selectServer(server);
            widget.onSelectServer();
          },
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(server.flag, style: const TextStyle(fontSize: 24)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(server.nom, maxLines: 1, overflow: TextOverflow.ellipsis, style: Kv.g(16, FontWeight.w600)),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Text(server.typeLabel, style: Kv.t(12, w: FontWeight.w600, color: pc)),
                              if (!q.available) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Kv.red.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    q.isExpired ? 'Expiré' : 'Épuisé',
                                    style: Kv.t(10.5, w: FontWeight.w700, color: Kv.red),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    // Bouton radio
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: selected ? Kv.green : Kv.radioOff, width: 2),
                      ),
                      alignment: Alignment.center,
                      child: selected
                          ? Container(
                              width: 10,
                              height: 10,
                              decoration: const BoxDecoration(shape: BoxShape.circle, color: Kv.green),
                            )
                          : null,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                usage,
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.vpnEngine,
      builder: (context, _) {
        final session = widget.vpnEngine.session;
        if (session == null) return const SizedBox.shrink();

        final labels = <String>['Tous'];
        for (final s in session.servers) {
          if (!labels.contains(s.typeLabel)) labels.add(s.typeLabel);
        }
        if (!labels.contains(_filter)) _filter = 'Tous';
        final shown = _filter == 'Tous'
            ? session.servers
            : session.servers.where((s) => s.typeLabel == _filter).toList();

        return Scaffold(
          backgroundColor: Kv.bg,
          extendBody: true,
          bottomNavigationBar: KvBottomNav(
            onConnection: false,
            onServers: () {},
            onCenter: _openConnection,
            onProfile: _openProfile,
          ),
          body: SafeArea(
            bottom: false,
            child: RefreshIndicator(
              onRefresh: _refresh,
              color: Kv.green,
              backgroundColor: Kv.card,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 140),
                children: [
                  _header(),
                  if (widget.vpnEngine.accessMessage != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Kv.red.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Kv.red.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.block_rounded, color: Kv.red, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              widget.vpnEngine.accessMessage!,
                              style: Kv.t(13, color: const Color(0xFFFCA5A5)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  _accountCard(session),
                  const SizedBox(height: 22),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(child: Text('Serveurs disponibles', style: Kv.g(18, FontWeight.w600))),
                      Text('Tirez pour actualiser', style: Kv.t(12, color: Kv.muted)),
                    ],
                  ),
                  if (labels.length > 2) ...[
                    const SizedBox(height: 12),
                    _filters(labels),
                  ],
                  const SizedBox(height: 12),
                  if (session.servers.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 30),
                      child: Text(
                        'Aucun serveur pour ce code.\nContactez votre revendeur.',
                        textAlign: TextAlign.center,
                        style: Kv.t(13, color: Kv.muted),
                      ),
                    )
                  else
                    for (final s in shown) _serverCard(session, s),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
