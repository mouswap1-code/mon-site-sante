import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/supabase_service.dart';
import '../services/vpn_engine_service.dart';
import '../config/app_info.dart';
import '../theme/kamer_design.dart';
import '../theme/tchiroma_theme.dart';
import '../widgets/social_buttons.dart';
import 'qr_scan_screen.dart';

class ActivationScreen extends StatefulWidget {
  final SupabaseService supabaseService;
  final VpnEngineService vpnEngine;
  final VoidCallback onActivated;

  const ActivationScreen({
    super.key,
    required this.supabaseService,
    required this.vpnEngine,
    required this.onActivated,
  });

  @override
  State<ActivationScreen> createState() => _ActivationScreenState();
}

class _ActivationScreenState extends State<ActivationScreen> {
  final TextEditingController _codeController = TextEditingController();
  String _deviceId = 'Chargement...';
  bool _isLoading = false;
  String? _errorText;
  FreeOffer? _freeOffer;
  bool _freeLoading = false;

  @override
  void initState() {
    super.initState();
    _loadDeviceId();
    _loadFreeOffer();
  }

  /// Charge l'offre gratuite. La dernière offre connue s'affiche tout de suite,
  /// même sans internet ; elle est mise à jour dès que le panel répond.
  Future<void> _loadFreeOffer() async {
    final cached = await widget.supabaseService.cachedFreeOffer();
    if (mounted && cached != null) setState(() => _freeOffer = cached);
    for (final wait in const [0, 4, 12, 30, 60]) {
      if (wait > 0) await Future<void>.delayed(Duration(seconds: wait));
      if (!mounted) return;
      final offer = await widget.supabaseService.freeOffer();
      if (!mounted) return;
      setState(() => _freeOffer = offer);
      if (offer != null && !offer.fromCache) return; // réponse fraîche du panel
    }
  }

  /// Forfait gratuit quotidien : connexion sans code.
  Future<void> _startFree() async {
    if (_freeLoading || _isLoading) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _freeLoading = true;
      _errorText = null;
    });
    try {
      final session = await widget.supabaseService.activateFree();
      widget.vpnEngine.setSession(session);
      if (mounted) widget.onActivated();
    } catch (e) {
      if (mounted) setState(() => _errorText = e.toString());
    } finally {
      if (mounted) setState(() => _freeLoading = false);
    }
  }

  Widget _freeCard(FreeOffer offer) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: (_freeLoading || _isLoading) ? null : _startFree,
          child: Ink(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0x332F8F5B), Color(0x14E2B04F)],
              ),
              border: Border.all(color: const Color(0x803DDC97)),
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x293DDC97)),
                  child: _freeLoading
                      ? const Padding(
                          padding: EdgeInsets.all(11),
                          child: CircularProgressIndicator(strokeWidth: 2.4, color: Kv.green),
                        )
                      : const Icon(Icons.card_giftcard_rounded, color: Kv.green, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Connexion gratuite · ${offer.label}', style: Kv.g(15, FontWeight.w700, color: Kv.text)),
                      const SizedBox(height: 3),
                      Text(
                        offer.serverNames.isEmpty
                            ? 'Sans code, renouvelée chaque jour.'
                            : 'Sans code, renouvelée chaque jour · ${offer.serverNames.join(', ')}',
                        style: Kv.t(12, color: Kv.muted),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: Kv.green),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _loadDeviceId() async {
    final id = await widget.supabaseService.getOrCreateDeviceId();
    if (mounted) {
      setState(() => _deviceId = id);
    }
  }

  Future<void> _submitCode([String? forcedCode]) async {
    final codeToCheck = (forcedCode ?? _codeController.text).trim();
    if (codeToCheck.isEmpty) {
      setState(() {
        _errorText = 'Saisissez votre code au format TCH-XXXXXXXXXXXX.';
      });
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _isLoading = true;
      _errorText = null;
    });

    try {
      final session = await widget.supabaseService.activateCode(codeToCheck);
      widget.vpnEngine.setSession(session);
      if (mounted) {
        widget.onActivated();
      }
    } catch (e) {
      if (mounted) {
        var msg = e.toString();
        if (msg.startsWith('Impossible de joindre')) {
          msg = 'Pas de connexion internet.\n'
              'Demandez à votre revendeur la « clé hors ligne » de votre code '
              '(ou son QR code) : collez-la ici ou touchez « Scanner un QR ». '
              'Elle s\'active sans internet.';
        }
        setState(() {
          _errorText = msg;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  /// Scanne le QR code de la clé hors ligne, puis l'active directement.
  Future<void> _scanQr() async {
    final value = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const QrScanScreen()),
    );
    if (!mounted || value == null || value.trim().isEmpty) return;
    _codeController.text = SupabaseService.normalizeInput(value);
    await _submitCode();
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 14),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: const [SocialFloatingButtons()],
          ),
        ),
      ),
      body: TchiromaBackground(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: TchiromaShieldLogo(size: 96)),
                  const SizedBox(height: 18),
                  Center(child: KvGoldText(AppInfo.name, style: Kv.c(28, ls: 3))),
                  const SizedBox(height: 8),
                  const Text(
                    'Connectez votre appareil au réseau sécurisé ${AppInfo.name} avec votre code d\'activation.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.45,
                      color: TchiromaColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 28),
                  GlassCard(
                    padding: const EdgeInsets.all(22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Activation client',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: TchiromaColors.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const StatusBadge(
                              label: 'Sécurisé',
                              variant: BadgeVariant.success,
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        const Text(
                          'Code d\'activation',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: TchiromaColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _codeController,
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
                            helperText: 'Sans internet ? Collez votre clé hors ligne (KMR…) ou scannez son QR code',
                            helperMaxLines: 2,
                            prefixIcon: const Icon(
                              Icons.vpn_key_rounded,
                              color: TchiromaColors.accentCyan,
                            ),
                            suffixIcon: IconButton(
                              tooltip: 'Coller',
                              icon: const Icon(
                                Icons.content_paste_rounded,
                                color: TchiromaColors.textSecondary,
                                size: 20,
                              ),
                              onPressed: () async {
                                final clip =
                                    await Clipboard.getData('text/plain');
                                if (clip?.text != null) {
                                  final t = clip!.text!.trim();
                                  // La clé hors ligne est sensible à la casse.
                                  _codeController.text =
                                      SupabaseService.normalizeInput(t);
                                }
                              },
                            ),
                          ),
                          onSubmitted: (_) => _submitCode(),
                        ),
                        if (_errorText != null) ...[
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
                                    _errorText!,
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
                        GradientButton(
                          label: 'Activer mon code',
                          icon: Icons.shield_outlined,
                          isLoading: _isLoading,
                          onPressed: _submitCode,
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: OutlinedButton.icon(
                            onPressed: _isLoading ? null : _scanQr,
                            icon: const Icon(Icons.qr_code_scanner_rounded, color: Kv.goldText, size: 22),
                            label: Text('Scanner un QR', style: Kv.g(15, FontWeight.w700, color: Kv.goldText)),
                            style: OutlinedButton.styleFrom(
                              backgroundColor: Kv.buttonFill,
                              side: const BorderSide(color: Kv.buttonBorder),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                            ),
                          ),
                        ),
                        if (_freeOffer != null) _freeCard(_freeOffer!),
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: TchiromaColors.glassFillStrong,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: TchiromaColors.glassBorder,
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.smartphone_rounded,
                                size: 17,
                                color: TchiromaColors.textSecondary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'ID Appareil : $_deviceId',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: TchiromaColors.textSecondary,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              InkWell(
                                onTap: () {
                                  Clipboard.setData(
                                    ClipboardData(text: _deviceId),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('ID appareil copié.'),
                                      duration: Duration(seconds: 2),
                                    ),
                                  );
                                },
                                child: const Icon(
                                  Icons.copy_rounded,
                                  size: 16,
                                  color: TchiromaColors.accentCyan,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  const Text(
                    'Besoin d\'un code ? Rejoignez notre groupe WhatsApp ou Telegram.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: TchiromaColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    '${AppInfo.name} · Développé par ${AppInfo.developer}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: TchiromaColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
tDecoration(
                            hintText: 'TCH-XXXXXXXXXXXX',
                            helperText: 'Sans internet ? Collez votre clé hors ligne (KMR…) ou scannez son QR code',
                            helperMaxLines: 2,
                            prefixIcon: const Icon(
                              Icons.vpn_key_rounded,
                              color: TchiromaColors.accentCyan,
                            ),
                            suffixIcon: IconButton(
                              tooltip: 'Coller',
                              icon: const Icon(
                                Icons.content_paste_rounded,
                                color: TchiromaColors.textSecondary,
                                size: 20,
                              ),
                              onPressed: () async {
                                final clip =
                                    await Clipboard.getData('text/plain');
                                if (clip?.text != null) {
                                  final t = clip!.text!.trim();
                                  // La clé hors ligne est sensible à la casse.
                                  _codeController.text =
                                      SupabaseService.normalizeInput(t);
                                }
                              },
                            ),
                          ),
                          onSubmitted: (_) => _submitCode(),
                        ),
                        if (_errorText != null) ...[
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
                                    _errorText!,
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
                        GradientButton(
                          label: 'Activer mon code',
                          icon: Icons.shield_outlined,
                          isLoading: _isLoading,
                          onPressed: _submitCode,
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: OutlinedButton.icon(
                            onPressed: _isLoading ? null : _scanQr,
                            icon: const Icon(Icons.qr_code_scanner_rounded, color: Kv.goldText, size: 22),
                            label: Text('Scanner un QR', style: Kv.g(15, FontWeight.w700, color: Kv.goldText)),
                            style: OutlinedButton.styleFrom(
                              backgroundColor: Kv.buttonFill,
                              side: const BorderSide(color: Kv.buttonBorder),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                            ),
                          ),
                        ),
                        if (_freeOffer != null) _freeCard(_freeOffer!),
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: TchiromaColors.glassFillStrong,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: TchiromaColors.glassBorder,
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.smartphone_rounded,
                                size: 17,
                                color: TchiromaColors.textSecondary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'ID Appareil : $_deviceId',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: TchiromaColors.textSecondary,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              InkWell(
                                onTap: () {
                                  Clipboard.setData(
                                    ClipboardData(text: _deviceId),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('ID appareil copié.'),
                                      duration: Duration(seconds: 2),
                                    ),
                                  );
                                },
                                child: const Icon(
                                  Icons.copy_rounded,
                                  size: 16,
                                  color: TchiromaColors.accentCyan,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  const Text(
                    'Besoin d\'un code ? Rejoignez notre groupe WhatsApp ou Telegram.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: TchiromaColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    '${AppInfo.name} · Développé par ${AppInfo.developer}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: TchiromaColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
