import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_info.dart';
import 'security_service.dart';
import 'supabase_service.dart';

/// Notification envoyée depuis le panel.
class AppMessage {
  final int id;
  final String title;
  final String body;
  final String kind; // info / update / promo / alert
  final String? url;
  final String? urlLabel;
  final DateTime? createdAt;

  const AppMessage({
    required this.id,
    required this.title,
    required this.body,
    required this.kind,
    this.url,
    this.urlLabel,
    this.createdAt,
  });

  factory AppMessage.fromJson(Map<String, dynamic> j) => AppMessage(
        id: int.tryParse('${j['id']}') ?? 0,
        title: '${j['title'] ?? ''}',
        body: '${j['body'] ?? ''}',
        kind: '${j['kind'] ?? 'info'}',
        url: (j['url'] == null || '${j['url']}'.trim().isEmpty) ? null : '${j['url']}',
        urlLabel: (j['url_label'] == null || '${j['url_label']}'.trim().isEmpty) ? null : '${j['url_label']}',
        createdAt: j['created_at'] == null ? null : DateTime.tryParse('${j['created_at']}'),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'body': body,
        'kind': kind,
        'url': url,
        'url_label': urlLabel,
        'created_at': createdAt?.toIso8601String(),
      };
}

/// Mise à jour obligatoire + notifications du panel.
/// Les réglages sont gardés sur le téléphone : une ancienne version reste
/// bloquée même sans internet.
class AppCenter extends ChangeNotifier {
  AppCenter(this._supabase);

  final SupabaseService _supabase;
  static const MethodChannel _native = MethodChannel('com.tchiroma.vpn/engine');

  static const _prefConfig = 'kamer_app_config';
  static const _prefMessages = 'kamer_app_messages';
  static const _prefRead = 'kamer_msg_read';
  static const _prefNotified = 'kamer_msg_notified';
  static const _prefSoftShown = 'kamer_soft_update_shown';

  int versionCode = 0;
  String versionName = '';

  int minVersion = 0;
  int latestVersion = 0;
  int securityLevel = 1; // 0 off, 1 normal, 2 strict (réglé depuis le panel)

  /// Protections natives (partagées avec le moteur VPN) pour remonter l'état.
  SecurityService? security;
  String? latestName;
  String? updateUrl;
  String? updateMessage;

  List<AppMessage> messages = const [];
  final Set<int> _read = {};
  final Set<int> _notified = {};

  /// Nouveaux messages à afficher dans l'application (vidé après lecture).
  final List<AppMessage> pendingPopups = [];

  bool _softUpdatePending = false;
  bool _refreshing = false;

  /// Version installée trop ancienne : l'application est bloquée.
  bool get blocked => versionCode > 0 && versionCode < minVersion;

  /// Version plus récente disponible (pas obligatoire).
  bool get updateAvailable => versionCode > 0 && latestVersion > versionCode;

  int get unreadCount => messages.where((m) => !_read.contains(m.id)).length;
  bool isRead(AppMessage m) => _read.contains(m.id);

  /// Une seule fois par nouvelle version : proposer la mise à jour.
  bool takeSoftUpdatePrompt() {
    final v = _softUpdatePending;
    _softUpdatePending = false;
    return v;
  }

  /// Chargement rapide (téléphone uniquement), à faire au démarrage.
  Future<void> init() async {
    try {
      final v = await _native.invokeMapMethod<String, dynamic>('appVersion');
      versionCode = (v?['code'] as num?)?.toInt() ?? 0;
      // APK par processeur : Flutter ajoute 1000 (32 bits) ou 2000 (64 bits).
      // On garde le numéro du build GitHub, identique pour les deux APK.
      if (versionCode >= 1000) versionCode = versionCode % 1000;
      versionName = (v?['name'] as String?) ?? '';
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      final c = prefs.getString(_prefConfig);
      if (c != null) _applyConfig(Map<String, dynamic>.from(jsonDecode(c) as Map));
      final m = prefs.getString(_prefMessages);
      if (m != null) {
        messages = (jsonDecode(m) as List)
            .whereType<Map>()
            .map((e) => AppMessage.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
      _read.addAll((prefs.getStringList(_prefRead) ?? const []).map(int.tryParse).whereType<int>());
      _notified.addAll((prefs.getStringList(_prefNotified) ?? const []).map(int.tryParse).whereType<int>());
    } catch (_) {}
    notifyListeners();
  }

  void _applyConfig(Map<String, dynamic> m) {
    minVersion = (m['min_version'] as num?)?.toInt() ?? 0;
    latestVersion = (m['latest_version'] as num?)?.toInt() ?? 0;
    latestName = m['latest_name'] as String?;
    updateUrl = m['update_url'] as String?;
    updateMessage = m['update_message'] as String?;
    final w = m['whatsapp_url'] as String?;
    if (w != null && w.trim().isNotEmpty) AppInfo.whatsappUrl = w.trim();
    securityLevel = (m['security_level'] as num?)?.toInt() ?? securityLevel;
    security?.level = securityLevel;
  }

  /// Interroge le panel (réglages de mise à jour + messages).
  /// [kind] : 'code', 'free' ou null (pas encore activé).
  Future<void> refresh({String? kind}) async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      try {
        // On remonte au panel la signature de l'APK et l'état de sécurité
        // (utile pour repérer les clones et les téléphones à risque).
        String? sig;
        bool? rooted;
        String? tag;
        final sec = security;
        if (sec != null) {
          sec.level = securityLevel;
          final v = await sec.check();
          rooted = v.rooted;
          tag = v.tag;
          sig = await sec.signature();
        }
        final cfg = await _supabase.appConfig(
          versionCode: versionCode,
          versionName: versionName,
          kind: kind,
          signature: sig,
          rooted: rooted,
          secTag: tag,
        );
        _applyConfig(cfg);
        await prefs.setString(_prefConfig, jsonEncode(cfg));
        if (updateAvailable && !blocked && prefs.getInt(_prefSoftShown) != latestVersion) {
          await prefs.setInt(_prefSoftShown, latestVersion);
          _softUpdatePending = true;
        }
      } catch (_) {}

      try {
        final list = (await _supabase.appMessages(kind: kind)).map(AppMessage.fromJson).toList();
        messages = list;
        await prefs.setString(_prefMessages, jsonEncode(list.map((e) => e.toJson()).toList()));
        // Les messages pas encore vus : notification Android + fenêtre dans l'appli.
        final fresh = list.where((m) => !_notified.contains(m.id)).toList();
        final firstRun = !prefs.containsKey(_prefNotified);
        for (final m in fresh) {
          _notified.add(m.id);
        }
        await prefs.setStringList(_prefNotified, _notified.map((e) => '$e').toList());
        // À la toute première ouverture, on ne montre que le message le plus récent.
        final toShow = firstRun ? fresh.take(1).toList() : fresh.take(3).toList();
        for (final m in toShow.reversed) {
          pendingPopups.add(m);
          _showSystemNotification(m);
        }
        if (toShow.isNotEmpty) {
          unawaited(_supabase.markMessagesSeen(toShow.map((e) => e.id).toList()));
        }
      } catch (_) {}
    } finally {
      _refreshing = false;
      notifyListeners();
    }
  }

  Future<void> _showSystemNotification(AppMessage m) async {
    try {
      await _native.invokeMethod<void>('notify', {
        'id': m.id,
        'title': m.title,
        'body': m.body,
      });
    } catch (_) {}
  }

  Future<void> markRead(AppMessage m) async {
    if (_read.add(m.id)) await _saveRead();
  }

  Future<void> markAllRead() async {
    var changed = false;
    for (final m in messages) {
      changed = _read.add(m.id) || changed;
    }
    if (changed) await _saveRead();
  }

  Future<void> _saveRead() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefRead, _read.map((e) => '$e').toList());
    } catch (_) {}
    notifyListeners();
  }
}
