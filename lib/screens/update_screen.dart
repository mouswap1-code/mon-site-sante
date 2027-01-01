import 'dart:async';

import 'package:flutter/material.dart';

import '../config/app_info.dart';
import '../services/app_center.dart';
import '../theme/kamer_design.dart';

/// Écran affiché quand la version installée est trop ancienne :
/// l'application ne fonctionne plus tant qu'elle n'est pas mise à jour.
class UpdateRequiredScreen extends StatefulWidget {
  final AppCenter appCenter;
  final String? kind;

  const UpdateRequiredScreen({super.key, required this.appCenter, this.kind});

  @override
  State<UpdateRequiredScreen> createState() => _UpdateRequiredScreenState();
}

class _UpdateRequiredScreenState extends State<UpdateRequiredScreen> {
  bool _checking = false;
  bool _downloading = false;

  Future<void> _retry() async {
    setState(() => _checking = true);
    await widget.appCenter.refresh(kind: widget.kind);
    if (mounted) setState(() => _checking = false);
  }

  /// Télécharge et installe la mise à jour directement dans l'application.
  Future<void> _startUpdate() async {
    final c = widget.appCenter;
    final url = c.updateUrl ?? AppInfo.whatsappUrl;
    setState(() => _downloading = true);
    final ok = await AppInfo.downloadAndInstall(url);
    if (!mounted) return;
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Téléchargement lancé. L\'installation démarrera toute seule — suivez la barre de notification.'),
        duration: Duration(seconds: 6),
      ));
      // On laisse _downloading à true : le téléchargement continue en arrière-plan.
    } else {
      setState(() => _downloading = false);
      // Repli : ouvrir le lien dans le navigateur si le téléchargement in-app échoue.
      await AppInfo.openLink(context, url);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.appCenter;
    final rawUrl = c.updateUrl;
    // Mode « indisponible » : aucun lien de téléchargement défini dans le panel.
    final maintenance = rawUrl == null || rawUrl.trim().isEmpty;
    final defaultMsg = maintenance
        ? 'Service temporairement indisponible. Merci de réessayer plus tard.'
        : 'Une nouvelle version de KAMER VPN est disponible. Cette version n\'est plus prise en charge : '
            'installez la mise à jour pour continuer à vous connecter.';
    final msg = (c.updateMessage == null || c.updateMessage!.trim().isEmpty)
        ? defaultMsg
        : c.updateMessage!;

    return Scaffold(
      backgroundColor: Kv.bg,
      body: Container(
        decoration: Kv.pageBackground(),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const KvLogo(width: 92),
                  const SizedBox(height: 22),
                  KvGoldText(
                    maintenance ? 'INDISPONIBLE' : 'MISE À JOUR\nOBLIGATOIRE',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontFamily: Kv.cinzel, fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: 1.5, height: 1.25),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: Kv.cardBox(radius: 20),
                    child: Column(
                      children: [
                        Text(msg, textAlign: TextAlign.center, style: Kv.t(14, color: Kv.text)),
                        if (!maintenance) const SizedBox(height: 14),
                        if (!maintenance)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _chip('Votre version', c.versionName.isEmpty ? '${c.versionCode}' : '${c.versionName} (${c.versionCode})', Kv.red),
                            const SizedBox(width: 8),
                            _chip('Nouvelle', c.latestName ?? '${c.latestVersion > 0 ? c.latestVersion : c.minVersion}', Kv.green),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (!maintenance)
                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: DecoratedBox(
                      decoration: BoxDecoration(gradient: Kv.goldButton, borderRadius: BorderRadius.circular(16)),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: _downloading ? null : _startUpdate,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(_downloading ? Icons.downloading_rounded : Icons.system_update_rounded, color: Kv.ink),
                              const SizedBox(width: 10),
                              Text(_downloading ? 'Téléchargement…' : 'Télécharger et installer', style: Kv.g(16, FontWeight.w700, color: Kv.ink)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextButton.icon(
                    onPressed: _checking ? null : _retry,
                    icon: _checking
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Kv.goldText))
                        : const Icon(Icons.refresh_rounded, color: Kv.goldText),
                    label: Text('Vérifier à nouveau', style: Kv.t(14, w: FontWeight.w600, color: Kv.goldText)),
                  ),
                  if (!maintenance) const SizedBox(height: 6),
                  if (!maintenance)
                  Text(
                    'Après l\'installation, ouvrez simplement la nouvelle application :\nvotre code reste activé.',
                    textAlign: TextAlign.center,
                    style: Kv.t(12, color: Kv.muted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _chip(String label, String value, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: Kv.darkTile, borderRadius: BorderRadius.circular(12)),
        child: Column(
          children: [
            Text(label, style: Kv.t(11, color: Kv.muted)),
            const SizedBox(height: 2),
            Text(value, style: Kv.g(14, FontWeight.w700, color: color)),
          ],
        ),
      );
}
