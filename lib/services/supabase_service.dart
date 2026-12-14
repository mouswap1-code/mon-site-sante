import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/vpn_models.dart';
import 'trusted_clock.dart';

class SupabaseException implements Exception {
  final String message;
  const SupabaseException(this.message);

  @override
  String toString() => message;
}

class SupabaseService {
  static const String supabaseUrl = 'https://qstexkucbgveakncwlmt.supabase.co';
  static const String supabaseKey =
      'sb_publishable_7C1_MDH6qDhZQf8Cofhrbw_fIx2jbEX';
  static const String demoCode = 'TCH-DEMO2025';

  static const String _prefDeviceId = 'tchiroma_device_id';
  static const String _prefCodeJson = 'tchiroma_saved_code';
  static const String _prefDeviceJson = 'tchiroma_saved_device';
  static const String _prefServersJson = 'tchiroma_saved_servers';
  static const String _prefIsDemo = 'tchiroma_is_demo';
  static const String _prefPendingActivation = 'kamer_pending_activation';

  /// Clé PUBLIQUE Ed25519 (32 octets) de vérification des clés hors ligne.
  /// Elle ne sert qu'à vérifier : impossible de forger une clé avec. La clé
  /// privée correspondante vit uniquement dans Supabase (partie 14).
  static const List<int> _offlineKeyPublic = [
    181, 196, 58, 189, 156, 164, 23, 150, 186, 49, 24, 39, 109, 94, 156, 157,
    40, 37, 171, 193, 62, 83, 18, 113, 126, 1, 128, 43, 147, 87, 54, 168,
  ];

  /// Validité d'une clé hors ligne après sa création dans le panel.
  static const Duration offlineKeyLifetime = Duration(days: 7);

  static bool isOfflineKey(String s) {
    final t = s.trim();
    return t.startsWith('KMR1.') || t.startsWith('KMR2.') || t.startsWith('KMR3.');
  }

  /// Le texte saisi/collé : la clé hors ligne garde sa casse, un code normal
  /// passe en majuscules.
  static String normalizeInput(String s) {
    final t = s.trim();
    return isOfflineKey(t) ? t.replaceAll(RegExp(r'\s'), '') : t.toUpperCase();
  }

  final http.Client _client;

  SupabaseService({http.Client? client}) : _client = client ?? http.Client();

  static const MethodChannel _native = MethodChannel('com.tchiroma.vpn/engine');

  /// Marque les valeurs chiffrées dans les préférences.
  static const String _encPrefix = 'enc1:';

  /// Chiffre une valeur sensible avec la clé de l'Android Keystore avant de la
  /// garder sur le téléphone. Si le chiffrement échoue (vieux téléphone), on
  /// garde l'ancien comportement (en clair) pour ne pas bloquer l'utilisateur.
  Future<String> _protect(String plain) async {
    try {
      final blob = await _native.invokeMethod<String>('secEncrypt', {'data': plain});
      if (blob != null && blob.isNotEmpty) return _encPrefix + blob;
    } catch (_) {}
    return plain;
  }

  /// Déchiffre une valeur lue depuis les préférences (gère l'ancien format clair).
  Future<String?> _unprotect(String? stored) async {
    if (stored == null) return null;
    if (!stored.startsWith(_encPrefix)) return stored; // ancien format en clair
    try {
      return await _native.invokeMethod<String>('secDecrypt', {'data': stored.substring(_encPrefix.length)});
    } catch (_) {
      return null;
    }
  }

  /// Indique si le tunnel VPN est actif : les requêtes passent alors par lui
  /// (sinon elles partiraient sans forfait et échoueraient).
  bool Function()? tunnelActive;

  // Les nouvelles clés Supabase (sb_publishable_...) ne sont pas des JWT :
  // elles ne doivent être envoyées que dans l'en-tête `apikey`.
  Map<String, String> get _headers => {
        'apikey': supabaseKey,
        if (!supabaseKey.startsWith('sb_'))
          'Authorization': 'Bearer $supabaseKey',
        'Content-Type': 'application/json',
        'Prefer': 'return=representation',
      };

  String _shortBody(String body) {
    final cleaned = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty) return '';
    return cleaned.length > 160 ? '${cleaned.substring(0, 160)}...' : cleaned;
  }

  /// Identifiant client du téléphone.
  ///
  /// Il est calculé à partir de l'identifiant Android, qui ne change pas quand on
  /// désinstalle l'appli, qu'on efface ses données ou son cache (seulement après une
  /// réinitialisation d'usine, ou si l'APK est signé avec une autre clé). Le même
  /// téléphone retrouve donc toujours le même identifiant.
  Future<String> getOrCreateDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_prefDeviceId);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }

    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final hw = await _hardwareId();
    String suffix;
    if (hw != null) {
      final digest = crypto.sha256.convert(utf8.encode('kamervpn-device|$hw')).bytes;
      suffix = List.generate(10, (i) => chars[digest[i] % chars.length]).join();
    } else {
      final rand = Random.secure();
      suffix = List.generate(10, (_) => chars[rand.nextInt(chars.length)]).join();
    }
    final generated = 'TCH-DEV-$suffix';
    await prefs.setString(_prefDeviceId, generated);
    return generated;
  }

  /// Enregistre « identifiant Android -> identifiant client » sur le serveur
  /// (appelé à chaque démarrage quand le client a une session).
  Future<void> syncIdentity() async {
    try {
      final hw = await _hardwareId();
      if (hw == null) return;
      await _rpc('app_identity_sync', {
        'p_hw_id': hw,
        'p_device_id': await getOrCreateDeviceId(),
        'p_update': true,
      });
    } catch (_) {}
  }

  /// Nouvelle installation (ou données effacées) : retrouve l'identifiant client
  /// d'origine de ce téléphone et réactive son code s'il en avait un.
  Future<ClientSession?> restoreIdentity() async {
    final hw = await _hardwareId();
    if (hw == null) return null;
    final local = await getOrCreateDeviceId();
    final r = await _rpc('app_identity_sync', {'p_hw_id': hw, 'p_device_id': local, 'p_update': false});
    final dev = r['device_id']?.toString() ?? '';
    if (dev.isNotEmpty && dev != local) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefDeviceId, dev);
    }
    final code = r['code']?.toString() ?? '';
    if (code.isEmpty) return null;
    // Activation normale : mêmes contrôles que si le client tapait son code.
    return activateCode(code);
  }

  String? _deviceModel;
  String? _hwId;
  bool _freeExtrasUnsupported = false;

  /// Identifiant matériel stable du téléphone (survit à une réinstallation).
  /// Sert uniquement à la règle « un seul essai par téléphone ».
  Future<String?> _hardwareId() async {
    if (_hwId != null) return _hwId;
    try {
      final v = await _native.invokeMethod<String>('hardwareId');
      if (v != null && v.trim().isNotEmpty) _hwId = v.trim();
    } catch (_) {}
    return _hwId;
  }

  /// Nom du téléphone envoyé au panel (marque + modèle, ex. « Tecno KI5k »).
  Future<String> _deviceDisplayName() async {
    if (_deviceModel != null) return _deviceModel!;
    try {
      final m = await _native.invokeMethod<String>('deviceModel');
      if (m != null && m.trim().isNotEmpty) {
        _deviceModel = m.trim();
        return _deviceModel!;
      }
    } catch (_) {}
    try {
      if (Platform.isIOS) return 'iPhone';
    } catch (_) {}
    return 'Téléphone Android';
  }

  Future<ClientSession?> restoreSavedSession() async {
    final prefs = await SharedPreferences.getInstance();
    final codeRaw = await _unprotect(prefs.getString(_prefCodeJson));
    final deviceRaw = await _unprotect(prefs.getString(_prefDeviceJson));
    final serversRaw = await _unprotect(prefs.getString(_prefServersJson));
    final isDemo = prefs.getBool(_prefIsDemo) ?? false;
    final pending = prefs.getBool(_prefPendingActivation) ?? false;

    if (codeRaw == null || deviceRaw == null || serversRaw == null) {
      return null;
    }

    try {
      final code = ActivationCode.fromJson(
        Map<String, dynamic>.from(jsonDecode(codeRaw) as Map),
      );
      final device = DeviceRecord.fromJson(
        Map<String, dynamic>.from(jsonDecode(deviceRaw) as Map),
      );
      final serverList = (jsonDecode(serversRaw) as List)
          .map((e) => VpnServer.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();

      return ClientSession(
        code: code,
        device: device,
        servers: serverList,
        isDemo: isDemo,
        pendingActivation: pending,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSession(ClientSession session) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefCodeJson, await _protect(jsonEncode(session.code.toJson())));
    await prefs.setString(_prefDeviceJson, await _protect(jsonEncode(session.device.toJson())));
    // Les identifiants serveur (SSH, SNI, payload, Xray) sont chiffrés sur le téléphone.
    await prefs.setString(
      _prefServersJson,
      await _protect(jsonEncode(session.servers.map((s) => s.toJson()).toList())),
    );
    await prefs.setBool(_prefIsDemo, session.isDemo);
    await prefs.setBool(_prefPendingActivation, session.pendingActivation);
  }

  Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefCodeJson);
    await prefs.remove(_prefDeviceJson);
    await prefs.remove(_prefServersJson);
    await prefs.remove(_prefIsDemo);
    await prefs.remove(_prefPendingActivation);
  }

  Future<Map<String, dynamic>> _rpc(
    String fn,
    Map<String, dynamic> body,
  ) async {
    final decoded = await _rpcRaw(fn, body);
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    throw const SupabaseException('Réponse Supabase invalide.');
  }

  /// Appel RPC dont la réponse peut être une liste, un objet ou vide.
  Future<dynamic> _rpcRaw(
    String fn,
    Map<String, dynamic> body,
  ) async {
    final uri = Uri.parse('$supabaseUrl/rest/v1/rpc/$fn');
    final _HttpReply resp;
    try {
      if (tunnelActive?.call() == true) {
        final m = await _native.invokeMapMethod<String, dynamic>('httpPost', {
          'url': uri.toString(),
          'headers': _headers,
          'body': jsonEncode(body),
        }).timeout(const Duration(seconds: 25));
        resp = _HttpReply((m?['status'] as num?)?.toInt() ?? 0, (m?['body'] as String?) ?? '', m?['date'] as String?);
      } else {
        final r = await _client
            .post(uri, headers: _headers, body: jsonEncode(body))
            .timeout(const Duration(seconds: 15));
        resp = _HttpReply(r.statusCode, r.body, r.headers['date']);
      }
    } catch (_) {
      throw const SupabaseException(
        'Impossible de joindre le serveur. Vérifiez votre connexion internet.',
      );
    }

    // Heure du serveur : sert d'horloge fiable pour le forfait gratuit.
    if (resp.statusCode > 0 && resp.statusCode < 500) {
      await TrustedClock.instance.recordServerDate(resp.date);
    }

    if (resp.statusCode == 404) {
      throw const SupabaseException(
        'Fonction Supabase introuvable. Exécutez le script supabase_1_roles.sql, supabase_2_etat.sql et supabase_3_appli.sql dans Supabase.',
      );
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      // Message écrit dans le script SQL (« raise exception '...' ») : affiché tel quel.
      String? sqlMessage;
      try {
        final j = jsonDecode(resp.body);
        if (j is Map && j['code'] == 'P0001' && j['message'] is String) sqlMessage = j['message'] as String;
      } catch (_) {}
      if (sqlMessage != null && sqlMessage.trim().isNotEmpty) throw SupabaseException(sqlMessage);
      throw SupabaseException(
        'Erreur Supabase (${resp.statusCode}). ${_shortBody(resp.body)}',
      );
    }

    if (resp.body.trim().isEmpty) return null;
    return jsonDecode(resp.body);
  }

  // ---------------------------------------------------------------------
  // Paiement dans l'appli (Orange Money / MTN MoMo par code USSD)
  // ---------------------------------------------------------------------

  static const String _prefPayPhone = 'kamer_pay_phone';
  static const String _prefPayPending = 'kamer_pay_pending';

  /// Forfaits à vendre + modes de paiement disponibles.
  Future<PayCatalog> payPlans() async {
    final m = await _rpc('app_pay_plans', const {});
    return PayCatalog.fromJson(m);
  }

  /// Crée la commande ; renvoie la référence et le code USSD à composer.
  Future<PayOrder> payCreate({
    required int planId,
    required String phone,
    required String operator,
    String? codeId,
    String? seller,
    String planName = '',
  }) async {
    final deviceId = await getOrCreateDeviceId();
    final m = await _rpc('app_pay_create', {
      'p_device_id': deviceId,
      'p_plan_id': planId,
      'p_phone': phone,
      'p_operator': operator,
      'p_code_id': codeId,
      'p_seller': (seller == null || seller.trim().isEmpty) ? null : seller.trim(),
    });
    final order = PayOrder.fromJson(m).withPlanName(planName);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefPayPhone, phone);
    await prefs.setString(_prefPayPending, jsonEncode(order.toJson()));
    return order;
  }

  /// État d'une commande : pending, paid, expired, cancelled, unknown.
  Future<PayStatus> payStatus(String ref) async {
    final deviceId = await getOrCreateDeviceId();
    final m = await _rpc('app_pay_status', {'p_ref': ref, 'p_device_id': deviceId});
    return PayStatus.fromJson(m);
  }

  /// Le client dit avoir payé : l'admin est prévenu (Telegram) et peut confirmer dans le panel.
  Future<void> payClaim(String ref) async {
    final deviceId = await getOrCreateDeviceId();
    await _rpc('app_pay_claim', {'p_ref': ref, 'p_device_id': deviceId});
  }

  Future<String?> lastPayPhone() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefPayPhone);
  }

  /// Commande en cours gardée sur le téléphone (appli fermée pendant le paiement).
  Future<PayOrder?> pendingPayOrder() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefPayPending);
      if (raw == null) return null;
      return PayOrder.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (_) {
      return null;
    }
  }

  Future<void> clearPendingPayOrder() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefPayPending);
  }

  static const String _prefRefCode = 'kamer_ref_code';

  /// Code revendeur de ce téléphone : reçu par le lien du revendeur (kamervpn://achat?r=CODE),
  /// ou copié par la page du lien avant l'installation (« KAMERVPN-REF:CODE »).
  Future<String?> referralCode({bool readClipboard = false}) async {
    final fromLink = await referralFromLink();
    if (fromLink != null) return fromLink;
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefRefCode);
    if (saved != null && saved.isNotEmpty) return saved;
    if (readClipboard) {
      try {
        final clip = await Clipboard.getData('text/plain');
        final m = RegExp(r'KAMERVPN-REF:([A-Za-z0-9_-]{3,20})').firstMatch(clip?.text ?? '');
        if (m != null) {
          final code = m.group(1)!.toUpperCase();
          await prefs.setString(_prefRefCode, code);
          return code;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Code reçu à l'instant par un lien revendeur (null s'il n'y en a pas).
  Future<String?> referralFromLink() async {
    try {
      final fromLink = await _native.invokeMethod<String>('takeReferral');
      if (fromLink != null && fromLink.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefRefCode, fromLink);
        return fromLink;
      }
    } catch (_) {}
    return null;
  }

  /// Le code revendeur existe-t-il, et ce téléphone a-t-il déjà un revendeur (à vie) ?
  Future<Map<String, dynamic>> checkSeller(String code) async {
    final deviceId = await getOrCreateDeviceId();
    return _rpc('app_pay_seller', {'p_code': code, 'p_device_id': deviceId});
  }

  /// Lance le code USSD (#150*46*...#) : le client n'a plus qu'à taper son code secret.
  Future<void> dialUssd(String code) async {
    await _native.invokeMethod<String>('dialUssd', {'code': code});
  }

  // ---------------------------------------------------------------------
  // Mise à jour obligatoire et notifications (partie 11)
  // ---------------------------------------------------------------------

  /// Réglages de mise à jour ; enregistre aussi la version de ce téléphone.
  Future<Map<String, dynamic>> appConfig({
    required int versionCode,
    required String versionName,
    String? kind,
    String? signature,
    bool? rooted,
    String? secTag,
  }) async {
    return _rpc('app_config', {
      'p_device_id': await getOrCreateDeviceId(),
      'p_version_code': versionCode,
      'p_version_name': versionName,
      'p_kind': kind,
      'p_signature': signature,
      'p_rooted': rooted,
      'p_sec_tag': secTag,
    });
  }

  /// Notifications envoyées depuis le panel.
  Future<List<Map<String, dynamic>>> appMessages({String? kind}) async {
    final r = await _rpcRaw('app_messages_list', {'p_kind': kind});
    if (r is! List) return const [];
    return r.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> markMessagesSeen(List<int> ids) async {
    if (ids.isEmpty) return;
    try {
      await _rpcRaw('app_messages_seen', {'p_ids': ids});
    } catch (_) {}
  }

  SyncResult _parseResult(Map<String, dynamic> m) {
    final status = syncStatusFromString((m['status'] ?? '').toString());
    ClientSession? session;
    final c = m['code'];
    final d = m['device'];
    if (c is Map && d is Map) {
      final servers = <VpnServer>[];
      final raw = m['servers'];
      if (raw is List) {
        for (final e in raw) {
          if (e is Map) {
            servers.add(VpnServer.fromJson(Map<String, dynamic>.from(e)));
          }
        }
      }
      session = ClientSession(
        code: ActivationCode.fromJson(Map<String, dynamic>.from(c)),
        device: DeviceRecord.fromJson(Map<String, dynamic>.from(d)),
        servers: servers,
        isDemo: false,
      );
    }
    return SyncResult(status, session);
  }

  /// Clé hors ligne signée Ed25519 (KMR3) :
  ///   base64url( deflate( signature 64 octets + contenu JSON ) ).
  /// La vérification utilise UNIQUEMENT la clé publique : il est impossible de
  /// fabriquer une fausse clé en lisant l'application.
  Future<Map<String, dynamic>> _readKeyV3(String key) async {
    final List<int> raw;
    try {
      final b64 = key.substring(5);
      final packed = base64Url.decode(base64Url.normalize(b64));
      raw = ZLibDecoder(raw: true).convert(packed);
    } catch (_) {
      throw const SupabaseException('Clé hors ligne illisible ou incomplète.');
    }
    if (raw.length < 66) {
      throw const SupabaseException('Clé hors ligne invalide.');
    }
    final sig = raw.sublist(0, 64);
    final body = raw.sublist(64);

    final algo = Ed25519();
    final ok = await algo.verify(
      body,
      signature: Signature(
        sig,
        publicKey: SimplePublicKey(_offlineKeyPublic, type: KeyPairType.ed25519),
      ),
    );
    if (!ok) {
      throw const SupabaseException('Clé hors ligne invalide ou modifiée.');
    }
    try {
      final data = Map<String, dynamic>.from(jsonDecode(utf8.decode(body)) as Map);
      return {'iat': data['i'], 'code': data['c'], 'servers': data['s']};
    } catch (_) {
      throw const SupabaseException('Clé hors ligne illisible.');
    }
  }

  /// Activation SANS internet avec la clé signée fournie par le panel.
  /// Le panel confirmera ensuite l'activation (première connexion VPN).
  Future<ClientSession> importOfflineKey(String rawKey) async {
    final key = rawKey.trim().replaceAll(RegExp(r'\s'), '');
    if (key.startsWith('KMR1.') || key.startsWith('KMR2.')) {
      throw const SupabaseException(
        'Cette clé est d\'un ancien format. Demandez une nouvelle clé à votre revendeur.',
      );
    }
    if (!key.startsWith('KMR3.')) {
      throw const SupabaseException('Clé hors ligne invalide.');
    }
    final data = await _readKeyV3(key);

    final iat = DateTime.fromMillisecondsSinceEpoch(((data['iat'] as num?) ?? 0).toInt() * 1000);
    if (DateTime.now().difference(iat) > offlineKeyLifetime) {
      throw const SupabaseException(
        'Cette clé hors ligne a expiré. Demandez une nouvelle clé à votre revendeur.',
      );
    }

    final code = ActivationCode.fromJson(Map<String, dynamic>.from(data['code'] as Map));
    if (!code.actif) {
      throw const SupabaseException('Ce code est désactivé.');
    }
    if (code.isExpired) {
      throw const SupabaseException('Ce code a expiré.');
    }
    final servers = ((data['servers'] as List?) ?? const [])
        .map((e) => VpnServer.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    if (servers.isEmpty) {
      throw const SupabaseException('Aucun serveur VPN n\'est associé à ce code.');
    }

    final deviceId = await getOrCreateDeviceId();
    final session = ClientSession(
      code: code,
      device: DeviceRecord(
        deviceId: deviceId,
        nom: await _deviceDisplayName(),
        codesId: code.id,
        dataUsedGb: 0,
        bloque: false,
      ),
      servers: servers,
      pendingActivation: true,
    );
    await saveSession(session);
    return session;
  }

  static const String _prefFreeOffer = 'kamer_free_offer';

  FreeOffer? _offerFrom(Map<String, dynamic> m, {required bool cached}) {
    if (m['enabled'] != true) return null;
    final names = <String>[];
    final raw = m['servers'];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map && e['nom'] != null) names.add(e['nom'].toString());
      }
    }
    return FreeOffer(
      dailyMb: double.tryParse((m['daily_mb'] ?? '0').toString()) ?? 0,
      serverNames: names,
      message: (m['message'] == null || m['message'].toString().trim().isEmpty) ? null : m['message'].toString(),
      fromCache: cached,
    );
  }

  /// Dernière offre gratuite connue (gardée sur le téléphone), même sans internet.
  Future<FreeOffer?> cachedFreeOffer() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefFreeOffer);
      if (raw == null) return null;
      return _offerFrom(Map<String, dynamic>.from(jsonDecode(raw) as Map), cached: true);
    } catch (_) {
      return null;
    }
  }

  /// Offre gratuite affichée sur l'écran d'activation (null = pas d'offre).
  /// Sans internet : la dernière offre connue est renvoyée.
  Future<FreeOffer?> freeOffer() async {
    Map<String, dynamic> m;
    try {
      m = await _rpc('app_free_info', const {});
    } catch (_) {
      return cachedFreeOffer();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (m['enabled'] == true) {
        await prefs.setString(_prefFreeOffer, jsonEncode(m));
      } else {
        await prefs.remove(_prefFreeOffer); // gratuit désactivé dans le panel
      }
    } catch (_) {}
    return _offerFrom(m, cached: false);
  }

  /// Démarre le forfait gratuit quotidien (sans code).
  /// Sans internet : démarre avec la dernière offre connue ; le panel vérifie
  /// dès que le VPN est connecté (le gratuit passe par le tunnel).
  Future<ClientSession> activateFree() async {
    final deviceId = await getOrCreateDeviceId();
    Map<String, dynamic> reply;
    try {
      reply = await _rpc('app_free', {
        'p_device_id': deviceId,
        'p_hw_id': await _hardwareId(),
        'p_device_name': await _deviceDisplayName(),
        'p_delta_mb': 0,
      });
    } on SupabaseException catch (e) {
      if (!e.message.startsWith('Impossible de joindre')) rethrow;
      final offline = await _offlineFreeSnapshot(deviceId);
      if (offline == null) rethrow;
      reply = offline;
    }
    final result = _parseResult(reply);
    final session = result.session;
    // « quota » est accepté : l'appli affiche alors l'heure du renouvellement.
    if (session == null || (result.status != SyncStatus.ok && result.status != SyncStatus.quota)) {
      throw SupabaseException(result.message);
    }
    if (session.servers.isEmpty) {
      throw const SupabaseException('Aucun serveur gratuit pour le moment.');
    }
    await saveSession(session);
    return session;
  }

  /// Session gratuite construite avec l'offre gardée sur le téléphone.
  Future<Map<String, dynamic>?> _offlineFreeSnapshot(String deviceId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefFreeOffer);
      if (raw == null) return null;
      final m = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      final full = m['servers_full'];
      if (m['enabled'] != true || full is! List || full.isEmpty) return null;
      final daily = double.tryParse('${m['daily_mb'] ?? 150}') ?? 150;
      // Heure du prochain renouvellement (heure fiable si connue)
      DateTime? reset;
      final cachedReset = DateTime.tryParse('${m['resets_at'] ?? ''}');
      if (cachedReset != null) {
        final now = TrustedClock.instance.now() ?? DateTime.now().toUtc();
        var r = cachedReset;
        while (!now.isBefore(r)) {
          r = r.add(const Duration(days: 1));
        }
        reset = r;
      }
      return {
        'status': 'ok',
        'code': {
          'id': 'free',
          'code': 'KAMER-GRATUIT',
          'nom': 'Forfait gratuit',
          'actif': true,
          'is_used': true,
          'is_free': true,
          'free_daily_mb': daily,
          'free_used_mb': 0,
          'free_resets_at': reset?.toUtc().toIso8601String(),
          'free_message': m['message'],
          'configs': [
            for (final x in full)
              if (x is Map) {'server_id': x['id'], 'jours': 1, 'quota_go': daily / 1024},
          ],
        },
        'device': {
          'device_id': deviceId,
          'nom': await _deviceDisplayName(),
          'code_id': 'free',
          'data_used_gb': 0,
          'server_usage': <String, dynamic>{},
          'bloque': false,
        },
        'servers': full,
      };
    } catch (_) {
      return null;
    }
  }

  Future<ClientSession> activateCode(String rawCode) async {
    if (isOfflineKey(rawCode)) return importOfflineKey(rawCode);
    final normalized = rawCode.trim().toUpperCase();
    if (normalized.isEmpty) {
      throw const SupabaseException('Veuillez saisir un code d\'activation.');
    }

    final deviceId = await getOrCreateDeviceId();

    if (normalized == demoCode) {
      final demoSession = _buildDemoSession(deviceId);
      await saveSession(demoSession);
      return demoSession;
    }

    final body = <String, dynamic>{
      'p_code': normalized,
      'p_device_id': deviceId,
      'p_device_name': await _deviceDisplayName(),
    };
    final hw = await _hardwareId();
    Map<String, dynamic> reply;
    try {
      reply = await _rpc('app_activate', hw == null ? body : {...body, 'p_hw_id': hw});
    } on SupabaseException catch (e) {
      // Panel pas encore mis à jour (partie 7 non exécutée) : ancien format.
      if (hw == null || !e.message.startsWith('Fonction Supabase introuvable')) rethrow;
      reply = await _rpc('app_activate', body);
    }
    final result = _parseResult(reply);

    final session = result.session;
    if (!result.isOk || session == null) {
      throw SupabaseException(result.message);
    }
    if (session.servers.isEmpty) {
      throw const SupabaseException(
        'Aucun serveur VPN n\'est associé à ce code.',
      );
    }

    await saveSession(session);
    // Récupère aussi les serveurs gratuits offerts en plus (si activés).
    try {
      final r = await syncSession(session);
      if (r.isOk && r.session != null && r.session!.servers.isNotEmpty) return r.session!;
    } catch (_) {}
    return session;
  }

  /// Synchronise l'état avec le panel : blocage, désactivation, expiration,
  /// quota, suppression, serveurs. `deltaGb` = consommation depuis la
  /// dernière synchro (ajoutée côté serveur, sans écraser le panel).
  Future<SyncResult> syncSession(
    ClientSession current, {
    double deltaGb = 0,
    String? serverId,
  }) async {
    if (current.isDemo) {
      return SyncResult(SyncStatus.ok, current);
    }

    // Forfait gratuit quotidien : compteur du jour côté panel.
    if (current.code.isFree) {
      final r = _parseResult(await _rpc('app_free', {
        'p_device_id': current.device.deviceId,
        'p_hw_id': await _hardwareId(),
        'p_device_name': await _deviceDisplayName(),
        'p_delta_mb': double.parse((deltaGb * 1024).toStringAsFixed(4)),
      }));
      if (r.session != null) await saveSession(r.session!);
      return r;
    }

    // Conso sur un serveur GRATUIT offert en plus de l'abonnement :
    // elle va au compteur gratuit du jour, pas sur l'abonnement.
    var subDelta = deltaGb;
    final onFreeExtra = serverId != null && current.isFreeExtra(serverId);
    if (onFreeExtra && deltaGb > 0) {
      await _rpc('app_free', {
        'p_device_id': current.device.deviceId,
        'p_hw_id': await _hardwareId(),
        'p_device_name': await _deviceDisplayName(),
        'p_delta_mb': double.parse((deltaGb * 1024).toStringAsFixed(4)),
      });
      subDelta = 0;
    }

    final body = <String, dynamic>{
      'p_code': current.code.code,
      'p_device_id': current.device.deviceId,
      'p_delta_gb': double.parse(subDelta.toStringAsFixed(6)),
      'p_server_id': onFreeExtra ? null : serverId,
    };
    Map<String, dynamic> reply;
    if (_freeExtrasUnsupported) {
      reply = await _rpc('app_sync', body);
    } else {
      try {
        reply = await _rpc('app_sync', {...body, 'p_free': true});
      } on SupabaseException catch (e) {
        // Partie 9 pas encore exécutée dans Supabase : ancien format.
        if (!e.message.startsWith('Fonction Supabase introuvable')) rethrow;
        _freeExtrasUnsupported = true;
        reply = await _rpc('app_sync', body);
      }
    }
    final result = _parseResult(reply);

    final session = result.session;
    if (session != null) {
      await saveSession(session);
    }
    return result;
  }

  ClientSession _buildDemoSession(String deviceId) {
    final expiry = DateTime.now().add(const Duration(days: 30));
    final code = ActivationCode(
      id: 'demo-code-01',
      code: demoCode,
      nom: 'Pass VIP Multi-Protocoles',
      actif: true,
      isUsed: true,
      deviceActivatedId: deviceId,
      expiresAt: expiry,
      configs: [
        ServerConfigQuota(
          serverId: 'srv-fr-v2ray',
          jours: 30,
          quotaGo: 50,
          expiresAt: expiry,
        ),
        ServerConfigQuota(
          serverId: 'srv-de-ssh',
          jours: 30,
          quotaGo: 50,
          expiresAt: expiry,
        ),
        ServerConfigQuota(
          serverId: 'srv-us-slowdns',
          jours: 30,
          quotaGo: 25,
          expiresAt: expiry,
        ),
        ServerConfigQuota(
          serverId: 'srv-sg-hysteria',
          jours: 30,
          quotaGo: 50,
          expiresAt: expiry,
        ),
      ],
    );

    final device = DeviceRecord(
      id: 'demo-device-01',
      deviceId: deviceId,
      nom: _deviceModel ?? 'Téléphone Android',
      codesId: code.id,
      lastSeen: DateTime.now().toUtc(),
      dataUsedGb: 1.42,
      bloque: false,
    );

    const servers = [
      VpnServer(
        id: 'srv-fr-v2ray',
        nom: 'Paris Premium WS',
        type: 'V2Ray',
        data: {
          'Flag': '🇫🇷',
          'ServerIP': 'fr1.tchiroma.net',
          'ServerPort': '443',
          'wsHost': 'cdn-fr.tchiroma.net',
          'wsPort': '443',
          'wsPath': '/tchiroma-ws',
          'SNI': 'cdn-fr.tchiroma.net',
          'ServerUser': 'b8f4e2a1-9c12-4d34-9b10-tchiroma0001',
        },
      ),
      VpnServer(
        id: 'srv-de-ssh',
        nom: 'Francfort SSH + SSL',
        type: 'SSH',
        data: {
          'Flag': '🇩🇪',
          'ServerIP': 'de1.tchiroma.net',
          'ServerPort': '22',
          'SSLPort': '443',
          'SNI': 'm.google.com',
          'ServerUser': 'tch_vip01',
          'ServerPass': '••••••••',
          'Payload':
              'GET wss://[host]/ HTTP/1.1[crlf]Host: [host][crlf]Upgrade: websocket[crlf][crlf]',
        },
      ),
      VpnServer(
        id: 'srv-us-slowdns',
        nom: 'New York SlowDNS',
        type: 'SlowDNS',
        data: {
          'Flag': '🇺🇸',
          'ServerIP': 'us1.tchiroma.net',
          'ServerPort': '5300',
          'SlowDns': 'ns1.tchiroma.net',
          'ServerUser': 'tch_dns01',
          'ServerPass': '••••••••',
        },
      ),
      VpnServer(
        id: 'srv-sg-hysteria',
        nom: 'Singapour Hysteria UDP',
        type: 'Hysteria',
        data: {
          'Flag': '🇸🇬',
          'ServerIP': 'sg1.tchiroma.net',
          'ServerPort': '36712',
          'SNI': 'bing.com',
          'ServerUser': 'tch_hy_auth_9981',
        },
      ),
    ];

    return ClientSession(
      code: code,
      device: device,
      servers: servers,
      isDemo: true,
    );
  }
}


class _HttpReply {
  final int statusCode;
  final String body;
  final String? date; // heure du serveur (en-tête HTTP « Date »)
  const _HttpReply(this.statusCode, this.body, [this.date]);
}

/// Offre du forfait gratuit quotidien.
class FreeOffer {
  final double dailyMb;
  final List<String> serverNames;
  final String? message;
  final bool fromCache; // offre gardée sur le téléphone (pas d'internet)

  const FreeOffer({required this.dailyMb, required this.serverNames, this.message, this.fromCache = false});

  String get label {
    final mb = dailyMb % 1 == 0 ? dailyMb.toStringAsFixed(0) : dailyMb.toStringAsFixed(1);
    return '$mb Mo / jour';
  }
}
