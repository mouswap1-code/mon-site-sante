import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../config/app_info.dart';
import '../services/app_center.dart';
import '../theme/kamer_design.dart';

IconData _iconFor(String kind) {
  switch (kind) {
    case 'update':
      return Icons.system_update_rounded;
    case 'promo':
      return Icons.local_offer_rounded;
    case 'alert':
      return Icons.warning_amber_rounded;
  }
  return Icons.campaign_rounded;
}

Color _colorFor(String kind) {
  switch (kind) {
    case 'update':
      return Kv.green;
    case 'promo':
      return Kv.goldText;
    case 'alert':
      return Kv.red;
  }
  return Kv.goldText;
}

/// Fenêtre d'un message reçu du panel.
Future<void> showAppMessageDialog(BuildContext context, AppCenter center, AppMessage m) async {
  await center.markRead(m);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1E1913),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: const BorderSide(color: Kv.border)),
      title: Row(
        children: [
          Icon(_iconFor(m.kind), color: _colorFor(m.kind)),
          const SizedBox(width: 10),
          Expanded(child: Text(m.title, style: Kv.g(17, FontWeight.w700))),
        ],
      ),
      content: SingleChildScrollView(child: Text(m.body, style: Kv.t(14, color: Kv.text))),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text('Fermer', style: Kv.t(14, w: FontWeight.w600, color: Kv.muted)),
        ),
        if (m.url != null)
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              AppInfo.openLink(context, m.url!);
            },
            child: Text(m.urlLabel ?? 'Ouvrir', style: Kv.t(14, w: FontWeight.w700, color: Kv.goldText)),
          ),
      ],
    ),
  );
}

/// Proposition de mise à jour (non obligatoire).
Future<void> showSoftUpdateDialog(BuildContext context, AppCenter c) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1E1913),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: const BorderSide(color: Kv.border)),
      title: Row(
        children: [
          const Icon(Icons.system_update_rounded, color: Kv.green),
          const SizedBox(width: 10),
          Expanded(child: Text('Nouvelle version ${c.latestName ?? ''}', style: Kv.g(17, FontWeight.w700))),
        ],
      ),
      content: Text(
        (c.updateMessage == null || c.updateMessage!.trim().isEmpty)
            ? 'Une nouvelle version de KAMER VPN est disponible.'
            : c.updateMessage!,
        style: Kv.t(14, color: Kv.text),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text('Plus tard', style: Kv.t(14, w: FontWeight.w600, color: Kv.muted)),
        ),
        TextButton(
          onPressed: () {
            Navigator.of(ctx).pop();
            AppInfo.openLink(context, c.updateUrl ?? AppInfo.telegramUrl);
          },
          child: Text('Mettre à jour', style: Kv.t(14, w: FontWeight.w700, color: Kv.goldText)),
        ),
      ],
    ),
  );
}

/// Bouton cloche avec le nombre de messages non lus.
class KvBellButton extends StatelessWidget {
  final AppCenter center;

  const KvBellButton({super.key, required this.center});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: center,
      builder: (context, _) {
        final n = center.unreadCount;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            KvSquareButton(
              onTap: () => showMessagesSheet(context, center),
              child: const Icon(Icons.notifications_rounded, color: Kv.goldText, size: 22),
            ),
            if (n > 0)
              Positioned(
                right: -4,
                top: -4,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: Kv.redBase, borderRadius: BorderRadius.circular(999)),
                  child: Text(n > 9 ? '9+' : '$n', style: Kv.t(11, w: FontWeight.w700, color: Colors.white)),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Liste des notifications reçues.
Future<void> showMessagesSheet(BuildContext context, AppCenter center) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF1A1611),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      maxChildSize: 0.92,
      builder: (ctx, scroll) => AnimatedBuilder(
        animation: center,
        builder: (ctx, _) {
          final list = center.messages;
          final fmt = DateFormat('dd/MM HH:mm');
          return Column(
            children: [
              const SizedBox(height: 10),
              Container(width: 40, height: 4, decoration: BoxDecoration(color: Kv.border, borderRadius: BorderRadius.circular(9))),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
                child: Row(
                  children: [
                    Expanded(child: Text('Notifications', style: Kv.g(18, FontWeight.w700))),
                    if (center.unreadCount > 0)
                      TextButton(
                        onPressed: center.markAllRead,
                        child: Text('Tout marquer lu', style: Kv.t(13, w: FontWeight.w600, color: Kv.goldText)),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? Center(child: Text('Aucune notification pour le moment.', style: Kv.t(14, color: Kv.muted)))
                    : ListView.separated(
                        controller: scroll,
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: list.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (ctx, i) {
                          final m = list[i];
                          final read = center.isRead(m);
                          return InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => showAppMessageDialog(context, center, m),
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: read ? Kv.darkTile : const Color(0x1AE2B04F),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: read ? Kv.border : Kv.borderStrong),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(_iconFor(m.kind), color: _colorFor(m.kind), size: 22),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(m.title, style: Kv.g(15, read ? FontWeight.w500 : FontWeight.w700)),
                                        const SizedBox(height: 4),
                                        Text(m.body, maxLines: 3, overflow: TextOverflow.ellipsis, style: Kv.t(13, color: Kv.muted)),
                                        if (m.createdAt != null) ...[
                                          const SizedBox(height: 6),
                                          Text(fmt.format(m.createdAt!.toLocal()), style: Kv.t(11, color: Kv.muted)),
                                        ],
                                      ],
                                    ),
                                  ),
                                  if (!read)
                                    Container(width: 8, height: 8, margin: const EdgeInsets.only(top: 6), decoration: const BoxDecoration(shape: BoxShape.circle, color: Kv.redBase)),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
