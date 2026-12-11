import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../config/app_info.dart';
import '../models/vpn_models.dart';
import '../services/supabase_service.dart';
import '../services/app_center.dart';
import '../services/vpn_engine_service.dart';
import '../theme/kamer_design.dart';
import '../widgets/messages_ui.dart';
import 'profile_screen.dart';

/// Liste des serveurs (design doré KAMER VPN).
class ServersScreen extends StatefulWidget {
  final SupabaseService supabaseService;
  final VpnEngineService vpnEngine;
  final VoidCallback onSelectServer;
  final VoidCallback onDeactivate;
  final AppCenter? appCenter;

  const ServersScreen({
    super.key,
    required this.supabaseService,
    required this.vpnEngine,
    required this.onSelectServer,
    required this.onDeactivate,
    this.appCenter,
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
        const SizedBox(width: 44, height: 44, child: Center(child: KvLogo(width: 42))),
        const SizedBox(width: 12),
        Expanded(child: KvGoldText(AppInfo.name, style: Kv.c(22, ls: 2))),
        if (widget.appCenter != null) ...[
          KvBellButton(center: widget.appCenter!),
          const SizedBox(width: 10),
        ],
        KvSquareButton(
          onTap: _isRefreshing ? null : _refresh,
          child: _isRefreshing
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: Kv.gold),
                )
              : const Icon(Icons.refresh_rounded, size: 22, color: Kv.gold),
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
    final Color badgeBg;
    if (suspended || session.device.isExpired) {
      badge = suspended ? 'Suspendu' : 'Expiré';
      badgeColor = Kv.red;
      badgeBg = const Color(0x2EE5484D);
    } else if (session.code.isFree) {
      badge = 'Gratuit';
      badgeColor = Kv.green;
      badgeBg = const Color(0x241FBF7A);
    } else if (session.code.isTest) {
      badge = 'Essai gratuit';
      badgeColor = Kv.goldText;
      badgeBg = const Color(0x2EE2B04F);
    } else if (session.isDemo) {
      badge = 'Démo';
      badgeColor = Kv.orange;
      badgeBg = const Color(0x24F0A35E);
    } else {
      badge = 'Actif';
      badgeColor = Kv.green;
      badgeBg = const Color(0x241FBF7A);
    }

    // Un essai peut durer quelques heures : on affiche aussi l'heure.
    final fmt = DateFormat(session.code.isTest ? 'dd/MM HH:mm' : 'dd/MM/yyyy');
    final exp = session.device.expiresAt;
    final expText = exp == null
        ? 'Illimitée'
        : (session.device.isExpired ? 'Expiré le ${fmt.format(exp.toLocal())}' : fmt.format(exp.toLocal()));

    Widget tile(String label, String value, Color valueColor) => Expanded(
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(color: Kv.darkTile, borderRadius: BorderRadius.circular(14)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: Kv.t(11, color: Kv.muted)),
                const SizedBox(height: 2),
                Text(value, style: Kv.t(14, w: FontWeight.w600, color: valueColor)),
              ],
            ),
          ),
        );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Kv.borderStrong),
        gradient: const LinearGradient(
          begin: Alignment(-0.6, -1),
          end: Alignment(0.6, 1),
          colors: [Color(0x29E2B04F), Color(0xE61E1913)],
          stops: [0, 0.55],
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFF1B1712),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0x73E2B04F)),
                ),
                alignment: Alignment.center,
                child: Text(name[0].toUpperCase(), style: Kv.c(17, color: Kv.goldText, ls: 0)),
              ),
              const SizedBox(width: 12),
              Expanded(
                // Le nom se réduit pour tenir en entier (ex. « FORFAIT GRATUIT »)
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(name.toUpperCase(), maxLines: 1, style: Kv.c(18, ls: 1)),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(999)),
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
              if (session.code.isFree) ...[
                tile('Renouvellement',
                    session.code.freeResetsAt == null ? 'Chaque jour' : DateFormat('dd/MM HH:mm').format(session.code.freeResetsAt!.toLocal()),
                    Kv.goldLight),
                const SizedBox(width: 8),
                tile('Utilisé aujourd\'hui', '${Kv.go(session.device.dataUsedGb)} / ${Kv.go(session.code.freeDailyMb / 1024)}',
                    session.device.dataUsedGb * 1024 >= session.code.freeDailyMb ? Kv.red : Kv.text),
              ] else ...[
                tile(session.code.isTest ? 'Fin de l\'essai' : 'Expiration appareil', expText, session.device.isExpired ? Kv.red : Kv.goldLight),
                const SizedBox(width: 8),
                tile('Données utilisées', Kv.go(session.device.dataUsedGb), Kv.text),
              ],
            ],
          ),
          if (session.code.isFree && session.code.freeMessage != null) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                color: const Color(0x14E2B04F),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Kv.border),
              ),
              child: Text(session.code.freeMessage!, style: Kv.t(12, w: FontWeight.w500, color: Kv.goldText)),
            ),
          ],
          if (session.code.isFree) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: Kv.goldButton, borderRadius: BorderRadius.circular(14)),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: _openProfile,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.workspace_premium_rounded, color: Kv.ink, size: 20),
                        const SizedBox(width: 8),
                        Text('J\'ai un code d\'abonnement', style: Kv.g(14, FontWeight.w700, color: Kv.ink)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(color: Kv.darkTile, borderRadius: BorderRadius.circular(14)),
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

  // ---------- Filtres ----------
  Widget _filters(List<String> labels) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: Kv.cardBox(radius: 14),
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
                    gradient: _filter == l ? Kv.goldButton : null,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    l,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Kv.t(13, w: FontWeight.w600, color: _filter == l ? Kv.ink : Kv.muted),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ---------- Carte d'un serveur ----------
  /// Titre de la partie « Forfait gratuit » (clients avec code).
  Widget _freeHeader(ClientSession session, {required bool hasPaid}) {
    final mb = session.code.freeDailyMb;
    final mbText = mb % 1 == 0 ? mb.toStringAsFixed(0) : mb.toStringAsFixed(1);
    return Padding(
      padding: EdgeInsets.only(top: hasPaid ? 14 : 0, bottom: 10),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x243DDC97)),
            child: const Icon(Icons.card_giftcard_rounded, color: Kv.green, size: 19),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Forfait gratuit · $mbText Mo / jour', style: Kv.g(16, FontWeight.w600, color: Kv.text)),
                const SizedBox(height: 2),
                Text(session.code.isFree ? 'Sans code · renouvelé chaque jour' : 'Offert en plus de votre abonnement',
                    style: Kv.t(12, color: Kv.green)),
              ],
            ),
          ),
        ],
      ),
    );
  }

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
            decoration: BoxDecoration(gradient: Kv.goldButton, borderRadius: BorderRadius.circular(999)),
            child: Text('∞ Illimité', style: Kv.t(12, w: FontWeight.w700, color: Kv.ink)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text('${Kv.go(q.usedGo)} utilisés', style: Kv.t(12, color: Kv.muted))),
          if (exp != null)
            Text('Exp. ${fmt.format(exp.toLocal())}', style: Kv.t(11, color: q.isExpired ? Kv.red : Kv.muted)),
        ],
      );
    } else {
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
                q.isExhausted ? (q.isFree ? 'Épuisé aujourd\'hui' : 'Quota épuisé') : '${Kv.go(q.remainingGo)} restants',
                style: Kv.t(12, w: FontWeight.w600, color: q.isExhausted ? Kv.red : Kv.goldText),
              ),
            ],
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, c) => Stack(
              children: [
                Container(
                  height: 6,
                  decoration: BoxDecoration(color: const Color(0x66000000), borderRadius: BorderRadius.circular(999)),
                ),
                Container(
                  height: 6,
                  width: q.fraction <= 0 ? 0.0 : (c.maxWidth * q.fraction).clamp(6.0, c.maxWidth).toDouble(),
                  decoration: BoxDecoration(
                    gradient: q.available
                        ? Kv.goldBar
                        : const LinearGradient(colors: [Kv.red, Kv.redBase]),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            q.isFree
                ? 'Gratuit chaque jour · ${freeRenewText(q.freeResetsAt)}'
                : (exp == null ? 'Sans date limite' : '${q.isExpired ? 'Expiré le' : 'Expire le'} ${fmt.format(exp.toLocal())}'),
            style: Kv.t(11, color: q.isExpired ? Kv.red : (q.isFree ? Kv.green : Kv.muted)),
          ),
        ],
      );
    }

    final freeCard = server.isFreeServer || session.code.isFree;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: selected
              ? [BoxShadow(color: freeCard ? const Color(0x2E3DDC97) : const Color(0x2ED9A441), blurRadius: 30, offset: const Offset(0, 10))]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: freeCard
                  ? (selected ? Kv.green : const Color(0x663DDC97))
                  : (selected ? Kv.goldDeep : Kv.border),
              width: 1.5,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: BoxDecoration(
              color: (selected || freeCard) ? null : Kv.card,
              gradient: (selected || freeCard)
                  ? LinearGradient(
                      begin: const Alignment(-0.6, -1),
                      end: const Alignment(0.6, 1),
                      colors: [
                        freeCard ? Color(selected ? 0x2E3DDC97 : 0x143DDC97) : const Color(0x24E2B04F),
                        Kv.cardStrong,
                      ],
                      stops: const [0, 0.6],
                    )
                  : null,
            ),
            child: InkWell(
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
                        KvFlag(server.flag),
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
                                  if (q.isFree) ...[
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0x293DDC97),
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: Text('GRATUIT', style: Kv.t(10.5, w: FontWeight.w700, color: Kv.green)),
                                    ),
                                  ],
                                  if (!q.available) ...[
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0x2EE5484D),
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
                        Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: selected ? Kv.gold : Kv.radioOff, width: 2),
                          ),
                          alignment: Alignment.center,
                          child: selected
                              ? Container(
                                  width: 10,
                                  height: 10,
                                  decoration: const BoxDecoration(shape: BoxShape.circle, color: Kv.gold),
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
        final shown = _filter == 'Tous' ? session.servers : session.servers.where((s) => s.typeLabel == _filter).toList();

        return Scaffold(
          backgroundColor: Kv.bg,
          extendBody: true,
          bottomNavigationBar: KvBottomNav(
            serversActive: true,
            onServers: () {},
            onCenter: _openConnection,
            onProfile: _openProfile,
          ),
          body: Container(
            decoration: Kv.pageBackground(centerY: -1.0, radius: 1.3),
            child: SafeArea(
              bottom: false,
              child: RefreshIndicator(
                onRefresh: _refresh,
                color: Kv.gold,
                backgroundColor: const Color(0xFF1E1913),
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
                          color: const Color(0x2EE5484D),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0x66E5484D)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.block_rounded, color: Kv.red, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(widget.vpnEngine.accessMessage!, style: Kv.t(13, color: const Color(0xFFFFB3B5))),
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
                    else ...[
                      for (final s in shown.where((x) => !x.isFreeServer && !session.code.isFree)) _serverCard(session, s),
                      if (shown.any((x) => x.isFreeServer || session.code.isFree)) ...[
                        _freeHeader(session, hasPaid: shown.any((x) => !x.isFreeServer && !session.code.isFree)),
                        for (final s in shown.where((x) => x.isFreeServer || session.code.isFree)) _serverCard(session, s),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
