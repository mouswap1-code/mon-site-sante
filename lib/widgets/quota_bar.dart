import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/vpn_models.dart';
import '../theme/tchiroma_theme.dart';

/// Affiche "0,22 Go = 220 Mo" de façon lisible.
String formatGo(double go) {
  if (go < 1) return '${(go * 1024).toStringAsFixed(0)} Mo';
  return '${go.toStringAsFixed(go >= 10 ? 1 : 2)} Go';
}

/// Barre de consommation d'un serveur : utilisé / restant / quota.
class QuotaBar extends StatelessWidget {
  final ServerQuotaState state;

  const QuotaBar({super.key, required this.state});

  Color get _color {
    if (!state.available) return TchiromaColors.danger;
    if (state.fraction >= 0.9) return TchiromaColors.danger;
    if (state.fraction >= 0.7) return TchiromaColors.warning;
    return TchiromaColors.success;
  }

  @override
  Widget build(BuildContext context) {
    const small = TextStyle(fontSize: 11.5, color: TchiromaColors.textSecondary);
    final exp = state.expiresAt;
    final expText = exp == null
        ? 'Sans date limite'
        : (state.isExpired
            ? 'Expiré le ${DateFormat('dd/MM/yyyy').format(exp.toLocal())}'
            : 'Expire le ${DateFormat('dd/MM/yyyy').format(exp.toLocal())}');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!state.unlimited) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: state.fraction,
              minHeight: 7,
              color: _color,
              backgroundColor: const Color.fromRGBO(255, 255, 255, 0.08),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Utilisé ${formatGo(state.usedGo)}',
                  style: small,
                ),
              ),
              Text(
                state.isExhausted
                    ? 'Quota épuisé'
                    : 'Restant ${formatGo(state.remainingGo)} / ${formatGo(state.quotaGo)}',
                style: small.copyWith(
                  color: state.isExhausted ? TchiromaColors.danger : null,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ] else
          Text('Données illimitées · ${formatGo(state.usedGo)} utilisés', style: small),
        const SizedBox(height: 3),
        Text(
          expText,
          style: small.copyWith(
            color: state.isExpired ? TchiromaColors.danger : null,
          ),
        ),
      ],
    );
  }
}
