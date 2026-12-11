import 'dart:io' show HttpDate;

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Heure FIABLE pour le forfait gratuit.
///
/// L'heure du téléphone peut être changée dans les réglages : on ne s'en sert
/// pas. On garde l'heure donnée par le serveur Supabase (en-tête « Date » des
/// réponses) et le chronomètre interne d'Android (temps depuis l'allumage,
/// impossible à modifier). Heure fiable = heure du serveur + temps écoulé.
/// Après un redémarrage du téléphone, l'heure n'est plus connue tant que
/// l'application n'a pas reparlé au serveur ([now] renvoie null).
class TrustedClock {
  TrustedClock._();
  static final TrustedClock instance = TrustedClock._();

  static const MethodChannel _native = MethodChannel('com.tchiroma.vpn/engine');
  static const _pref = 'kamer_trusted_clock';

  final Stopwatch _sw = Stopwatch();
  int? _elapsedAtInit; // chronomètre Android au lancement de l'appli
  int? _boot; // numéro de démarrage du téléphone
  int? _srvMs; // heure serveur (ms)
  int? _srvElapsed; // chronomètre Android au moment de cette heure
  int? _srvBoot;
  bool _ready = false;

  /// Chronomètre Android actuel (ms depuis l'allumage), ou null.
  int? get elapsedNow => _elapsedAtInit == null ? null : _elapsedAtInit! + _sw.elapsedMilliseconds;

  /// Numéro de démarrage du téléphone (change à chaque redémarrage).
  int? get boot => _boot;

  Future<void> init() async {
    if (_ready) return;
    _ready = true;
    try {
      final m = await _native.invokeMapMethod<String, dynamic>('clock');
      _elapsedAtInit = (m?['elapsed'] as num?)?.toInt();
      _boot = (m?['boot'] as num?)?.toInt();
      _sw.start();
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      final parts = (prefs.getString(_pref) ?? '').split(',');
      if (parts.length == 3) {
        _srvMs = int.tryParse(parts[0]);
        _srvElapsed = int.tryParse(parts[1]);
        _srvBoot = int.tryParse(parts[2]);
      }
    } catch (_) {}
  }

  /// À appeler avec l'en-tête « Date » de chaque réponse du serveur.
  Future<void> recordServerDate(String? httpDate) async {
    if (httpDate == null || httpDate.trim().isEmpty) return;
    final e = elapsedNow;
    if (e == null) return;
    try {
      final d = HttpDate.parse(httpDate.trim());
      _srvMs = d.millisecondsSinceEpoch;
      _srvElapsed = e;
      _srvBoot = _boot;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_pref, '$_srvMs,$_srvElapsed,${_srvBoot ?? -1}');
    } catch (_) {}
  }

  /// Heure fiable, ou null si elle n'est pas connue (téléphone redémarré
  /// depuis le dernier contact avec le serveur, ou jamais connecté).
  DateTime? now() {
    final e = elapsedNow;
    if (e == null || _srvMs == null || _srvElapsed == null) return null;
    if ((_srvBoot ?? -1) != (_boot ?? -1)) return null; // redémarré entre-temps
    if (e < _srvElapsed!) return null; // chronomètre remis à zéro : redémarrage
    return DateTime.fromMillisecondsSinceEpoch(_srvMs! + (e - _srvElapsed!), isUtc: true);
  }
}
