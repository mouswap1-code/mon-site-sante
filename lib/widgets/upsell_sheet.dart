import 'package:flutter/material.dart';

import '../theme/kamer_design.dart';

/// Fenêtre « Passez au forfait payant » : s'affiche quand un code test ou
/// gratuit est épuisé ou expiré. Renvoie true si le client veut acheter.
Future<bool> showUpsellSheet(
  BuildContext context, {
  required bool isTest,
  required bool expired,
}) async {
  final title = isTest
      ? (expired ? 'Votre essai est terminé' : 'Votre essai est épuisé')
      : (expired ? 'Votre accès gratuit est terminé' : 'Forfait gratuit épuisé');
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
        decoration: BoxDecoration(
          color: Kv.cardStrong,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: Kv.borderStrong),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(color: Kv.border, borderRadius: BorderRadius.circular(4)),
            ),
            const SizedBox(height: 18),
            const KvLogo(width: 56),
            const SizedBox(height: 14),
            Text(title, textAlign: TextAlign.center, style: Kv.g(21, FontWeight.w700, color: Kv.goldText)),
            const SizedBox(height: 10),
            Text(
              'Merci d\'avoir essayé KAMER VPN 🇨🇲\n'
              'Pour continuer à naviguer sans coupure, passez au forfait payant : '
              'payez avec Orange Money et vos Go sont activés automatiquement, en quelques secondes.',
              textAlign: TextAlign.center,
              style: Kv.t(14, color: Kv.soft).copyWith(height: 1.45),
            ),
            const SizedBox(height: 18),
            _point('⚡', 'Activation automatique, sans code à envoyer'),
            _point('📶', 'Plus de Go, plus de vitesse, tous les serveurs du forfait'),
            _point('🔒', 'Paiement sécurisé avec votre code secret Orange Money'),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: Kv.goldButton, borderRadius: BorderRadius.circular(16)),
                child: TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: Text('🛒  Acheter un forfait', style: Kv.g(17, FontWeight.w800, color: Kv.ink)),
                ),
              ),
            ),
            const SizedBox(height: 6),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text('Plus tard', style: Kv.t(14, color: Kv.muted)),
            ),
          ],
        ),
      ),
    ),
  );
  return ok == true;
}

Widget _point(String icon, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Text(icon, style: const TextStyle(fontSize: 18)),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: Kv.t(13.5, color: Kv.text))),
        ],
      ),
    );
