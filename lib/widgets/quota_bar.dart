import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/vpn_models.dart';
import '../theme/tchiroma_theme.dart';

/// Affiche "0,22 Go" sous forme lisible (Mo en dessous de 1 Go).
String formatGo(double go) {
  if (go < 1) return '${(go * 1024).toStringAsFixed(0)} Mo';
  return '${go.toStringAsFixed(go >= 10 ? 1 : 2)} Go';
}

/// Carte de consommation d'un serveur : jauge dégradée lumineuse,
/// pourcentage, utilisé / restant et date d'expiration.
class QuotaBar extends StatelessWidget {
  final ServerQuotaState state;

  /// true = style simple (liste des serveurs) : fine barre + texte.
  final bool compact;

  const QuotaBar({super.key, required this.state, this.compact = false});

  Color get _simpleColor {
    if (!state.available || state.fraction >= 0.9) return TchiromaColors.danger;
    if (state.fraction >= 0.7) return TchiromaColors.warning;
    return TchiromaColors.accentCyan;
  }

  Widget _buildCompact() {
    const small = TextStyle(fontSize: 11.5, color: TchiromaColors.textSecondary);
    final exp = state.expiresAt;
    final expText = exp == null
        ? 'Sans date limite'
        : '${state.isExpired ? 'Expiré le' : 'Expire le'} ${DateFormat('dd/MM/yyyy').format(exp.toLocal())}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!state.unlimited) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: state.fraction,
              minHeight: 7,
              color: _simpleColor,
              backgroundColor: const Color.fromRGBO(255, 255, 255, 0.08),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(child: Text('Utilisé ${formatGo(state.usedGo)}', style: small)),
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
          style: small.copyWith(color: state.isExpired ? TchiromaColors.danger : null),
        ),
      ],
    );
  }

  List<Color> get _colors {
    if (!state.available || state.fraction >= 0.9) {
      return const [Color(0xFFF97316), Color(0xFFEF4444)];
    }
    if (state.fraction >= 0.7) {
      return const [Color(0xFFFACC15), Color(0xFFF59E0B)];
    }
    return const [Color(0xFFFBE7A1), Color(0xFFD9A441)];
  }

  Widget _value(String label, String value, {Color? color, CrossAxisAlignment align = CrossAxisAlignment.start}) {
    return Column(
      crossAxisAlignment: align,
      children: [
        Text(
          label.toUpperCase(),
          style: const TextStyle(
            fontSize: 9.5,
            letterSpacing: 1.1,
            fontWeight: FontWeight.w600,
            color: TchiromaColors.textSecondary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: color ?? TchiromaColors.textPrimary,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (compact) return _buildCompact();
    final colors = _colors;
    final exp = state.expiresAt;
    final expText = exp == null
        ? 'Sans date limite'
        : '${state.isExpired ? 'Expiré le' : 'Expire le'} ${DateFormat('dd/MM/yyyy').format(exp.toLocal())}';
    final pct = (state.fraction * 100).round();

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: const Color.fromRGBO(255, 255, 255, 0.035),
        border: Border.all(color: const Color.fromRGBO(255, 255, 255, 0.07)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!state.unlimited) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: _value('Utilisé', formatGo(state.usedGo))),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    gradient: LinearGradient(colors: colors),
                  ),
                  child: Text(
                    state.isExhausted ? 'ÉPUISÉ' : '$pct %',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF2A1B0C),
                    ),
                  ),
                ),
                Expanded(
                  child: _value(
                    'Restant',
                    state.isExhausted ? '0 Mo' : formatGo(state.remainingGo),
                    color: state.isExhausted ? TchiromaColors.danger : colors.last,
                    align: CrossAxisAlignment.end,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 9),
            // Jauge
            LayoutBuilder(
              builder: (context, c) {
                final w = c.maxWidth * state.fraction;
                return Stack(
                  children: [
                    Container(
                      height: 9,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(9),
                        color: const Color.fromRGBO(255, 255, 255, 0.08),
                      ),
                    ),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 500),
                      curve: Curves.easeOut,
                      height: 9,
                      width: state.fraction <= 0 ? 0.0 : w.clamp(9.0, c.maxWidth).toDouble(),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(9),
                        gradient: LinearGradient(colors: colors),
                        boxShadow: [
                          BoxShadow(
                            color: colors.last.withValues(alpha: 0.55),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.data_usage_rounded, size: 13, color: TchiromaColors.textSecondary.withValues(alpha: 0.9)),
                const SizedBox(width: 4),
                Text(
                  'Forfait ${formatGo(state.quotaGo)}',
                  style: const TextStyle(fontSize: 11.5, color: TchiromaColors.textSecondary),
                ),
                const SizedBox(width: 10),
                const Spacer(),
                Icon(Icons.event_rounded, size: 13,
                    color: state.isExpired ? TchiromaColors.danger : TchiromaColors.textSecondary),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    expText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: state.isExpired ? TchiromaColors.danger : TchiromaColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ] else ...[
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    gradient: const LinearGradient(colors: [Color(0xFFFBE7A1), Color(0xFFD9A441)]),
                  ),
                  child: const Text(
                    '∞ ILLIMITÉ',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF2A1B0C)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${formatGo(state.usedGo)} utilisés',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: TchiromaColors.textPrimary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.event_rounded, size: 13,
                    color: state.isExpired ? TchiromaColors.danger : TchiromaColors.textSecondary),
                const SizedBox(width: 4),
                Text(
                  expText,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: state.isExpired ? TchiromaColors.danger : TchiromaColors.textSecondary,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
