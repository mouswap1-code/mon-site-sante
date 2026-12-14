import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/vpn_models.dart';
import '../services/supabase_service.dart';
import '../services/vpn_engine_service.dart';
import '../theme/kamer_design.dart';
import '../theme/tchiroma_theme.dart';

/// Achat d'un forfait : le client choisit, l'appli compose le code USSD
/// Orange Money (ou MoMo) avec le bon montant, le client tape son code secret,
/// et les Go arrivent automatiquement dès que le SMS de confirmation est reçu.
///
/// Renvoie `true` (Navigator.pop) quand un nouveau code a été activé.
class ShopScreen extends StatefulWidget {
  final SupabaseService supabaseService;
  final VpnEngineService vpnEngine;

  const ShopScreen({super.key, required this.supabaseService, required this.vpnEngine});

  @override
  State<ShopScreen> createState() => _ShopScreenState();
}

enum _Step { loading, plans, waiting, done, error }

class _ShopScreenState extends State<ShopScreen> with WidgetsBindingObserver {
  SupabaseService get _api => widget.supabaseService;

  _Step _step = _Step.loading;
  PayCatalog? _catalog;
  PayPlan? _selected;
  String _operator = 'om';
  final _phone = TextEditingController();
  final _seller = TextEditingController();
  bool _showSeller = false;
  String? _attachedSeller; // revendeur à vie de ce téléphone (le code tapé ne change rien)
  bool _busy = false;
  String? _error;

  PayOrder? _order;
  Timer? _poll;
  Timer? _tick;
  int _secondsLeft = 0;
  bool _checking = false;
  String _doneMessage = '';
  bool _late = false; // délai dépassé : on continue d'attendre la confirmation d'Orange
  bool _claiming = false; // « J'ai payé » : on laisse 30 s au SMS d'Orange avant de prévenir le vendeur
  bool _claimed = false;  // le vendeur a été prévenu

  // Le VPN était connecté quand le code USSD a été lancé : pendant l'appel, le
  // réseau mobile coupe les données, donc on relance le tunnel au retour dans l'appli.
  bool _restartVpnOnResume = false;
  bool _restarting = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _restartVpnOnResume && _step == _Step.waiting) {
      _restartVpnOnResume = false;
      _restartVpn();
    }
  }

  Future<void> _restartVpn() async {
    if (_restarting) return;
    _restarting = true;
    if (mounted) setState(() {});
    try {
      // Petit délai : le réseau mobile revient quelques secondes après la fin du code USSD
      await Future<void>.delayed(const Duration(seconds: 2));
      await widget.vpnEngine.restartTunnel();
    } catch (_) {
    } finally {
      _restarting = false;
      if (mounted) setState(() {});
      unawaited(_check());
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _tick?.cancel();
    _phone.dispose();
    _seller.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final saved = await _api.lastPayPhone();
    if (saved != null) _phone.text = saved;
    unawaited(_loadReferral());
    // Paiement commencé avant (appli fermée pendant la validation) : on reprend le suivi.
    final pending = await _api.pendingPayOrder();
    if (pending != null && !pending.isExpiredLocally) {
      _order = pending;
      _startWaiting(dial: false);
      return;
    }
    if (pending != null) await _api.clearPendingPayOrder();
    await _loadPlans();
  }

  /// Code du revendeur : lien ouvert, page du lien (presse-papiers) ou revendeur déjà attaché.
  Future<void> _loadReferral() async {
    final ref = await _api.referralCode(readClipboard: true);
    try {
      final info = await _api.checkSeller(ref ?? '');
      if (!mounted) return;
      setState(() {
        if (info['attached'] == true) {
          _attachedSeller = info['code']?.toString();
          _showSeller = false;
        } else if (ref != null && info['valid'] == true) {
          _seller.text = ref;
          _showSeller = true;
        }
      });
    } catch (_) {
      if (ref != null && mounted) {
        setState(() {
          _seller.text = ref;
          _showSeller = true;
        });
      }
    }
  }

  Future<void> _loadPlans() async {
    setState(() {
      _step = _Step.loading;
      _error = null;
    });
    try {
      final c = await _api.payPlans();
      if (!mounted) return;
      setState(() {
        _catalog = c;
        _operator = c.om ? 'om' : 'momo';
        _step = (c.enabled && c.plans.isNotEmpty && (c.om || c.momo)) ? _Step.plans : _Step.error;
        if (_step == _Step.error) {
          _error = 'L\'achat dans l\'appli n\'est pas encore disponible. Contactez-nous sur WhatsApp.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _step = _Step.error;
        _error = e.toString();
      });
    }
  }

  /// Code payant actuel (pour une recharge), ou null pour un nouveau client.
  String? get _rechargeCodeId {
    final s = widget.vpnEngine.session;
    if (s == null || s.isDemo || s.code.isFree || s.code.isTest || s.pendingActivation) return null;
    return s.code.id.isEmpty ? null : s.code.id;
  }

  Future<void> _pay() async {
    final plan = _selected;
    if (plan == null || _busy) return;
    final digits = _phone.text.replaceAll(RegExp(r'[^0-9]'), '');
    final phone = digits.length == 12 && digits.startsWith('237') ? digits.substring(3) : digits;
    if (!RegExp(r'^6[0-9]{8}$').hasMatch(phone)) {
      setState(() => _error = 'Entrez votre numéro ${_operator == 'om' ? 'Orange' : 'MTN'} à 9 chiffres (6XXXXXXXX).');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final order = await _api.payCreate(
        planId: plan.id,
        phone: phone,
        operator: _operator,
        codeId: _rechargeCodeId,
        seller: (_attachedSeller == null && _showSeller) ? _seller.text : null,
        planName: plan.nom,
      );
      if (!mounted) return;
      _order = order;
      _startWaiting(dial: true);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _startWaiting({required bool dial}) {
    final o = _order!;
    final end = o.createdAtMs + o.minutes * 60 * 1000;
    setState(() {
      _step = _Step.waiting;
      _secondsLeft = ((end - DateTime.now().millisecondsSinceEpoch) / 1000).round().clamp(0, 99999);
    });
    if (dial) _dial();
    _poll?.cancel();
    _late = DateTime.now().millisecondsSinceEpoch > end;
    _claimed = false;
    _claiming = false;
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => _check());
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _secondsLeft = (_secondsLeft - 1).clamp(0, 99999));
    });
  }

  Future<void> _dial() async {
    final o = _order;
    if (o == null) return;
    if (widget.vpnEngine.isConnected) _restartVpnOnResume = true;
    try {
      await _api.dialUssd(o.ussd);
    } catch (_) {
      if (!mounted) return;
      // Pas de lancement automatique possible : le client compose le code lui-même.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Composez ${o.ussd} sur votre téléphone.')),
      );
    }
  }

  Future<void> _check() async {
    final o = _order;
    if (o == null || _checking) return;
    _checking = true;
    try {
      final st = await _api.payStatus(o.ref);
      if (!mounted) return;
      if (st.isPaid) {
        await _onPaid(st);
      } else if (st.status == 'expired') {
        // Le téléphone qui reçoit les paiements a peut-être été sans internet :
        // la confirmation peut arriver plus tard, le paiement sera alors crédité.
        if (!_late) setState(() => _late = true);
      } else if (st.isFinal) {
        _poll?.cancel();
        _tick?.cancel();
        await _api.clearPendingPayOrder();
        setState(() {
          _step = _Step.plans;
          _order = null;
          _error = st.status == 'expired'
              ? 'Délai dépassé : aucun paiement reçu. Si vous avez été débité, contactez-nous avec le SMS Orange.'
              : 'Paiement annulé.';
        });
        if (_catalog == null) await _loadPlans();
      }
    } catch (_) {
      // Réseau coupé un instant : on réessaie au prochain passage.
    } finally {
      _checking = false;
    }
  }

  Future<void> _onPaid(PayStatus st) async {
    _poll?.cancel();
    _tick?.cancel();
    await _api.clearPendingPayOrder();
    final planName = _order?.planName ?? '';
    try {
      if (st.isNew && st.code != null) {
        // Nouveau client : le code acheté est activé sur ce téléphone.
        final session = await _api.activateCode(st.code!);
        widget.vpnEngine.setSession(session);
        _doneMessage = 'Votre forfait ${planName.isEmpty ? '' : '« $planName » '}est actif.\n'
            'Votre code : ${st.code}\nGardez-le précieusement.';
      } else {
        await widget.vpnEngine.syncNow();
        _doneMessage = 'Vos Go ${planName.isEmpty ? '' : '(« $planName ») '}ont été ajoutés à votre compte.';
      }
    } catch (e) {
      _doneMessage = 'Paiement reçu. Code : ${st.code ?? '—'}\n'
          'Activation impossible pour l\'instant ($e). Saisissez ce code dans l\'appli.';
    }
    if (!mounted) return;
    setState(() => _step = _Step.done);
  }

  /// « J'ai payé » : si la confirmation d'Orange n'arrive pas dans les 30 s,
  /// le vendeur est prévenu et confirme lui-même la commande dans le panel.
  Future<void> _iPaid() async {
    final o = _order;
    if (o == null || _claiming || _claimed) return;
    setState(() => _claiming = true);
    await _check();
    for (var i = 0; i < 10 && mounted && _step == _Step.waiting; i++) {
      await Future<void>.delayed(const Duration(seconds: 3));
    }
    if (!mounted || _step != _Step.waiting || _order?.ref != o.ref) return;
    try {
      await _api.payClaim(o.ref);
      _claimed = true;
    } catch (_) {
      // Pas de réseau : le client pourra réappuyer
    }
    if (mounted) setState(() => _claiming = false);
  }

  Future<void> _cancelWaiting() async {
    _poll?.cancel();
    _tick?.cancel();
    await _api.clearPendingPayOrder();
    if (!mounted) return;
    setState(() {
      _order = null;
      _step = _Step.plans;
    });
    if (_catalog == null) await _loadPlans();
  }

  // ---------------------------------------------------------------------
  // Affichage
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _step != _Step.done,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step == _Step.done) Navigator.of(context).pop(true);
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: Text('Acheter un forfait', style: Kv.g(18, FontWeight.w700)),
        ),
        extendBodyBehindAppBar: true,
        body: TchiromaBackground(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: _body(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body() => switch (_step) {
        _Step.loading => const Center(child: CircularProgressIndicator(color: Kv.gold)),
        _Step.error => _errorView(),
        _Step.plans => _plansView(),
        _Step.waiting => _waitingView(),
        _Step.done => _doneView(),
      };

  Widget _errorView() => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.storefront_outlined, color: Kv.muted, size: 48),
            const SizedBox(height: 14),
            Text(_error ?? 'Erreur.', textAlign: TextAlign.center, style: Kv.t(14, color: Kv.soft)),
            const SizedBox(height: 18),
            GradientButton(label: 'Réessayer', icon: Icons.refresh_rounded, onPressed: _loadPlans),
          ],
        ),
      );

  Widget _plansView() {
    final c = _catalog;
    final plans = c?.plans ?? const <PayPlan>[];
    final recharge = _rechargeCodeId != null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
      children: [
        Text(
          recharge
              ? 'Les Go et les jours achetés s\'ajoutent à votre abonnement actuel.'
              : 'Choisissez un forfait. Votre accès s\'active tout seul après le paiement.',
          style: Kv.t(13.5, color: Kv.muted),
        ),
        const SizedBox(height: 14),
        for (final p in plans) _planTile(p),
        if (_selected != null) ...[
          const SizedBox(height: 10),
          _payForm(c!),
        ],
      ],
    );
  }

  Widget _planTile(PayPlan p) {
    final sel = _selected?.id == p.id;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => setState(() {
            _selected = p;
            _error = null;
          }),
          child: Ink(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: sel ? const Color(0x24E2B04F) : Kv.card,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: sel ? Kv.gold : Kv.border, width: sel ? 1.6 : 1),
            ),
            child: Row(
              children: [
                Icon(sel ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                    color: sel ? Kv.gold : Kv.radioOff),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.nom, style: Kv.g(16, FontWeight.w700)),
                      const SizedBox(height: 3),
                      Text('${p.quotaLabel} · ${p.daysLabel}', style: Kv.t(13, color: Kv.goldText, w: FontWeight.w600)),
                      if (p.description.isNotEmpty || p.servers.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          p.description.isNotEmpty ? p.description : p.servers.join(' · '),
                          style: Kv.t(12, color: Kv.muted),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(p.priceLabel, style: Kv.g(17, FontWeight.w800, color: Kv.goldLight)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _payForm(PayCatalog c) {
    final isOm = _operator == 'om';
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (c.om && c.momo) ...[
            Row(
              children: [
                Expanded(child: _opChip('om', 'Orange Money', const Color(0xFFFF7900))),
                const SizedBox(width: 10),
                Expanded(child: _opChip('momo', 'MTN MoMo', const Color(0xFFFFCC00))),
              ],
            ),
            const SizedBox(height: 14),
          ],
          Text('Votre numéro ${isOm ? 'Orange Money' : 'MTN MoMo'}', style: Kv.t(13, color: Kv.soft, w: FontWeight.w600)),
          const SizedBox(height: 6),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))],
            style: Kv.g(16, FontWeight.w700),
            decoration: const InputDecoration(
              hintText: '6XXXXXXXX',
              prefixIcon: Icon(Icons.phone_android_rounded, color: Kv.goldText),
            ),
          ),
          const SizedBox(height: 8),
          if (_attachedSeller != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  const Icon(Icons.verified_rounded, color: Kv.green, size: 18),
                  const SizedBox(width: 6),
                  Expanded(child: Text('Votre revendeur : $_attachedSeller', style: Kv.t(13, color: Kv.soft))),
                ],
              ),
            )
          else if (!_showSeller)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _showSeller = true),
                child: Text('J\'ai un code revendeur', style: Kv.t(13, color: Kv.goldText)),
              ),
            )
          else
            TextField(
              controller: _seller,
              textCapitalization: TextCapitalization.characters,
              style: Kv.g(15, FontWeight.w600),
              decoration: const InputDecoration(
                hintText: 'Code revendeur (facultatif)',
                prefixIcon: Icon(Icons.storefront_rounded, color: Kv.goldText),
              ),
            ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 13)),
          ],
          const SizedBox(height: 14),
          GradientButton(
            label: 'Payer ${_selected!.priceLabel} avec ${isOm ? 'Orange Money' : 'MoMo'}',
            icon: Icons.lock_rounded,
            isLoading: _busy,
            onPressed: _busy ? null : _pay,
          ),
          const SizedBox(height: 8),
          Text(
            'Le code de paiement s\'ouvre tout seul : tapez simplement votre code secret pour valider.',
            textAlign: TextAlign.center,
            style: Kv.t(11.5, color: Kv.muted),
          ),
        ],
      ),
    );
  }

  Widget _opChip(String op, String label, Color color) {
    final sel = _operator == op;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => setState(() => _operator = op),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: sel ? color.withValues(alpha: 0.16) : Kv.darkTile,
          border: Border.all(color: sel ? color : Kv.border, width: sel ? 1.6 : 1),
        ),
        alignment: Alignment.center,
        child: Text(label, style: Kv.g(14, FontWeight.w700, color: sel ? color : Kv.soft)),
      ),
    );
  }

  Widget _waitingView() {
    final o = _order!;
    final mm = (_secondsLeft ~/ 60).toString().padLeft(2, '0');
    final ss = (_secondsLeft % 60).toString().padLeft(2, '0');
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 30, 22, 28),
      children: [
        const Center(
          child: SizedBox(
            width: 64,
            height: 64,
            child: CircularProgressIndicator(strokeWidth: 4, color: Kv.gold),
          ),
        ),
        const SizedBox(height: 22),
        Text(_late ? 'Confirmation en attente' : 'En attente du paiement', textAlign: TextAlign.center, style: Kv.g(20, FontWeight.w800)),
        if (_late) ...[
          const SizedBox(height: 10),
          Text(
            'Si vous avez déjà payé, ne repayez pas : vos Go arriveront automatiquement '
            'dès que nous recevrons la confirmation d\'Orange, même plus tard. '
            'Vous pouvez fermer cet écran et revenir dans « Acheter un forfait ».',
            textAlign: TextAlign.center,
            style: Kv.t(13, color: Kv.goldText),
          ),
        ],
        const SizedBox(height: 10),
        Text(
          'Tapez votre code secret ${o.operator == 'om' ? 'Orange Money' : 'MoMo'} pour payer '
          '${PayPlan(id: 0, nom: '', description: '', prix: o.prix, quotaGo: null, jours: 1, servers: const []).priceLabel}.\n'
          'Vos Go arrivent automatiquement quelques secondes après.',
          textAlign: TextAlign.center,
          style: Kv.t(14, color: Kv.soft),
        ),
        const SizedBox(height: 18),
        GlassCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              Text('Code à composer', style: Kv.t(12, color: Kv.muted)),
              const SizedBox(height: 4),
              SelectableText(o.ussd, textAlign: TextAlign.center, style: Kv.g(17, FontWeight.w700, color: Kv.goldLight)),
              const SizedBox(height: 6),
              Text(_late ? 'Commande ${o.ref}' : 'Commande ${o.ref} · reste $mm:$ss', style: Kv.t(11.5, color: Kv.muted)),
            ],
          ),
        ),
        if (_restarting) ...[
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Kv.green)),
              const SizedBox(width: 10),
              Text('Reconnexion du VPN…', style: Kv.t(13, color: Kv.green)),
            ],
          ),
        ],
        const SizedBox(height: 18),
        if (_claimed) ...[
          GlassCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                const Icon(Icons.notifications_active_rounded, color: Kv.green),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Le vendeur a été prévenu et va confirmer votre paiement. '
                    'Vos Go arriveront automatiquement, restez sur cet écran ou revenez plus tard.',
                    style: Kv.t(13, color: Kv.soft),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ] else ...[
          GradientButton(
            label: _claiming ? 'Vérification du paiement…' : 'J\'ai payé',
            icon: Icons.check_circle_rounded,
            isLoading: _claiming,
            onPressed: _claiming ? null : _iPaid,
          ),
          const SizedBox(height: 10),
        ],
        TextButton(
          onPressed: _dial,
          child: Text('Relancer le code de paiement', style: Kv.t(14, color: Kv.goldText, w: FontWeight.w600)),
        ),
        TextButton(
          onPressed: _cancelWaiting,
          child: Text('Annuler', style: Kv.t(13, color: Kv.muted)),
        ),
      ],
    );
  }

  Widget _doneView() => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.check_circle_rounded, color: Kv.green, size: 72),
            const SizedBox(height: 16),
            Text('Paiement réussi', style: Kv.g(22, FontWeight.w800)),
            const SizedBox(height: 10),
            SelectableText(_doneMessage, textAlign: TextAlign.center, style: Kv.t(14, color: Kv.soft)),
            const SizedBox(height: 24),
            GradientButton(
              label: 'Continuer',
              icon: Icons.arrow_forward_rounded,
              onPressed: () => Navigator.of(context).pop(true),
            ),
          ],
        ),
      );
}
