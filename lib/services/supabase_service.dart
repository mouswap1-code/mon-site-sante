import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/vpn_models.dart';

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

  final http.Client _client;

  SupabaseService({http.Client? client}) : _client = client ?? http.Client();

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

  Future<String> getOrCreateDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getString(_prefDeviceId);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }

    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rand = Random.secure();
    final suffix = List.generate(
      10,
      (_) => chars[rand.nextInt(chars.length)],
    ).join();
    final generated = 'TCH-DEV-$suffix';
    await prefs.setString(_prefDeviceId, generated);
    return generated;
  }

  String _getDeviceDisplayName() {
    try {
      if (Platform.isAndroid) return 'Android Tchiroma Client';
      if (Platform.isIOS) return 'iOS Tchiroma Client';
    } catch (_) {}
    return 'Mobile Tchiroma Client';
  }

  Future<ClientSession?> restoreSavedSession() async {
    final prefs = await SharedPreferences.getInstance();
    final codeRaw = prefs.getString(_prefCodeJson);
    final deviceRaw = prefs.getString(_prefDeviceJson);
    final serversRaw = prefs.getString(_prefServersJson);
    final isDemo = prefs.getBool(_prefIsDemo) ?? false;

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
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSession(ClientSession session) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefCodeJson, jsonEncode(session.code.toJson()));
    await prefs.setString(_prefDeviceJson, jsonEncode(session.device.toJson()));
    await prefs.setString(
      _prefServersJson,
      jsonEncode(session.servers.map((s) => s.toJson()).toList()),
    );
    await prefs.setBool(_prefIsDemo, session.isDemo);
  }

  Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefCodeJson);
    await prefs.remove(_prefDeviceJson);
    await prefs.remove(_prefServersJson);
    await prefs.remove(_prefIsDemo);
  }

  Future<ClientSession> activateCode(String rawCode) async {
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

    // 1. Vérifier le code dans la table `codes`
    final codeUri = Uri.parse(
      '$supabaseUrl/rest/v1/codes?code=eq.${Uri.encodeComponent(normalized)}&select=*',
    );

    final http.Response codeResp;
    try {
      codeResp = await _client
          .get(codeUri, headers: _headers)
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      throw const SupabaseException(
        'Impossible de joindre le serveur Supabase. Vérifiez votre connexion internet.',
      );
    }

    if (codeResp.statusCode < 200 || codeResp.statusCode >= 300) {
      throw SupabaseException(
        'Erreur Supabase (${codeResp.statusCode}) lors de la vérification du code. ${_shortBody(codeResp.body)}',
      );
    }

    final codeRows = jsonDecode(codeResp.body) as List;
    if (codeRows.isEmpty) {
      throw const SupabaseException('Code d\'activation introuvable.');
    }

    final code = ActivationCode.fromJson(
      Map<String, dynamic>.from(codeRows.first as Map),
    );

    if (!code.actif) {
      throw const SupabaseException(
        'Ce code d\'activation a été désactivé par l\'administrateur.',
      );
    }

    if (code.isExpired) {
      throw const SupabaseException('Ce code d\'activation est expiré.');
    }

    final usedByOtherDevice = code.isUsed &&
        code.deviceActivatedId != null &&
        code.deviceActivatedId!.isNotEmpty &&
        code.deviceActivatedId != deviceId;

    if (usedByOtherDevice) {
      throw const SupabaseException(
        'Ce code est déjà activé sur un autre appareil.',
      );
    }

    // 2. Marquer is_used=true et device_activated_id=<device_id>
    if (!code.isUsed || code.deviceActivatedId != deviceId) {
      final patchCodeUri = Uri.parse(
        '$supabaseUrl/rest/v1/codes?id=eq.${Uri.encodeComponent(code.id)}',
      );
      final patchResp = await _client
          .patch(
            patchCodeUri,
            headers: _headers,
            body: jsonEncode({
              'is_used': true,
              'device_activated_id': deviceId,
            }),
          )
          .timeout(const Duration(seconds: 15));

      if (patchResp.statusCode < 200 || patchResp.statusCode >= 300) {
        throw const SupabaseException(
          'Échec de liaison du code à cet appareil.',
        );
      }
    }

    final updatedCode = ActivationCode(
      id: code.id,
      code: code.code,
      nom: code.nom,
      configs: code.configs,
      actif: code.actif,
      isUsed: true,
      deviceActivatedId: deviceId,
      expiresAt: code.expiresAt,
    );

    // 3. Créer ou récupérer l'entrée dans `devices`
    final device = await _upsertDevice(
      deviceId: deviceId,
      codesId: updatedCode.id,
    );

    if (device.bloque) {
      throw const SupabaseException(
        'Cet appareil est bloqué par l\'administrateur.',
      );
    }

    // 4. Récupérer les serveurs associés
    final servers = await _fetchServersForCode(updatedCode);
    if (servers.isEmpty) {
      throw const SupabaseException(
        'Aucun serveur VPN n\'est associé à ce code.',
      );
    }

    final session = ClientSession(
      code: updatedCode,
      device: device,
      servers: servers,
      isDemo: false,
    );
    await saveSession(session);
    return session;
  }

  Future<DeviceRecord> _upsertDevice({
    required String deviceId,
    required String codesId,
  }) async {
    final getUri = Uri.parse(
      '$supabaseUrl/rest/v1/devices?device_id=eq.${Uri.encodeComponent(deviceId)}&select=*',
    );
    final getResp = await _client
        .get(getUri, headers: _headers)
        .timeout(const Duration(seconds: 15));

    if (getResp.statusCode >= 200 && getResp.statusCode < 300) {
      final rows = jsonDecode(getResp.body) as List;
      if (rows.isNotEmpty) {
        final existing = DeviceRecord.fromJson(
          Map<String, dynamic>.from(rows.first as Map),
        );
        final patchUri = Uri.parse(
          '$supabaseUrl/rest/v1/devices?device_id=eq.${Uri.encodeComponent(deviceId)}',
        );
        final patchResp = await _client.patch(
          patchUri,
          headers: _headers,
          body: jsonEncode({
            'codes_id': codesId,
            'last_seen': DateTime.now().toUtc().toIso8601String(),
          }),
        );
        if (patchResp.statusCode >= 200 && patchResp.statusCode < 300) {
          final patchedRows = jsonDecode(patchResp.body) as List;
          if (patchedRows.isNotEmpty) {
            return DeviceRecord.fromJson(
              Map<String, dynamic>.from(patchedRows.first as Map),
            );
          }
        }
        return existing;
      }
    }

    final insertUri = Uri.parse('$supabaseUrl/rest/v1/devices');
    final insertResp = await _client
        .post(
          insertUri,
          headers: _headers,
          body: jsonEncode({
            'device_id': deviceId,
            'nom': _getDeviceDisplayName(),
            'codes_id': codesId,
            'last_seen': DateTime.now().toUtc().toIso8601String(),
            'data_used_gb': 0.0,
            'bloque': false,
          }),
        )
        .timeout(const Duration(seconds: 15));

    if (insertResp.statusCode >= 200 && insertResp.statusCode < 300) {
      final rows = jsonDecode(insertResp.body) as List;
      if (rows.isNotEmpty) {
        return DeviceRecord.fromJson(
          Map<String, dynamic>.from(rows.first as Map),
        );
      }
    }

    return DeviceRecord(
      deviceId: deviceId,
      nom: _getDeviceDisplayName(),
      codesId: codesId,
      lastSeen: DateTime.now().toUtc(),
      dataUsedGb: 0.0,
      bloque: false,
    );
  }

  Future<List<VpnServer>> _fetchServersForCode(ActivationCode code) async {
    final ids = code.configs
        .map((c) => c.serverId.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();

    final Uri uri;
    if (ids.isEmpty) {
      uri = Uri.parse('$supabaseUrl/rest/v1/servers?select=*');
    } else {
      final joined = ids.map(Uri.encodeComponent).join(',');
      uri = Uri.parse('$supabaseUrl/rest/v1/servers?id=in.($joined)&select=*');
    }

    final resp = await _client
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 15));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw SupabaseException(
        'Erreur lors de la récupération des serveurs (${resp.statusCode}).',
      );
    }

    final rows = jsonDecode(resp.body) as List;
    return rows
        .map((e) => VpnServer.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<ClientSession> refreshSession(ClientSession current) async {
    if (current.isDemo) {
      return current;
    }

    final servers = await _fetchServersForCode(current.code);
    final deviceUri = Uri.parse(
      '$supabaseUrl/rest/v1/devices?device_id=eq.${Uri.encodeComponent(current.device.deviceId)}&select=*',
    );

    DeviceRecord latestDevice = current.device;
    final devResp = await _client
        .get(deviceUri, headers: _headers)
        .timeout(const Duration(seconds: 12));
    if (devResp.statusCode >= 200 && devResp.statusCode < 300) {
      final rows = jsonDecode(devResp.body) as List;
      if (rows.isNotEmpty) {
        latestDevice = DeviceRecord.fromJson(
          Map<String, dynamic>.from(rows.first as Map),
        );
      }
    }

    final updated = current.copyWith(
      servers: servers,
      device: latestDevice,
    );
    await saveSession(updated);
    return updated;
  }

  Future<DeviceRecord> syncDeviceUsage({
    required ClientSession session,
    required double dataUsedGb,
    String? serverId,
  }) async {
    final now = DateTime.now().toUtc();
    if (session.isDemo) {
      final updatedDevice = session.device.copyWith(
        lastSeen: now,
        dataUsedGb: dataUsedGb,
        serverId: serverId,
      );
      await saveSession(session.copyWith(device: updatedDevice));
      return updatedDevice;
    }

    final patchUri = Uri.parse(
      '$supabaseUrl/rest/v1/devices?device_id=eq.${Uri.encodeComponent(session.device.deviceId)}',
    );

    final payload = <String, dynamic>{
      'last_seen': now.toIso8601String(),
      'data_used_gb': double.parse(dataUsedGb.toStringAsFixed(4)),
      if (serverId != null) 'server_id': serverId,
    };

    final resp = await _client
        .patch(patchUri, headers: _headers, body: jsonEncode(payload))
        .timeout(const Duration(seconds: 12));

    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      final rows = jsonDecode(resp.body) as List;
      if (rows.isNotEmpty) {
        final updatedDevice = DeviceRecord.fromJson(
          Map<String, dynamic>.from(rows.first as Map),
        );
        await saveSession(session.copyWith(device: updatedDevice));
        return updatedDevice;
      }
    }

    return session.device.copyWith(
      lastSeen: now,
      dataUsedGb: dataUsedGb,
      serverId: serverId,
    );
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
      nom: _getDeviceDisplayName(),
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
