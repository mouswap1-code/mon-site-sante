import 'dart:convert';

// Pays africains : nom (sans accents ni espaces) -> code ISO à 2 lettres.
const Map<String, String> _africanCountryCodes = {
  'algerie': 'DZ',
  'algeria': 'DZ',
  'angola': 'AO',
  'benin': 'BJ',
  'botswana': 'BW',
  'burkinafaso': 'BF',
  'burundi': 'BI',
  'capvert': 'CV',
  'caboverde': 'CV',
  'capeverde': 'CV',
  'cameroun': 'CM',
  'cameroon': 'CM',
  'centrafrique': 'CF',
  'republiquecentrafricaine': 'CF',
  'centralafricanrepublic': 'CF',
  'tchad': 'TD',
  'chad': 'TD',
  'comores': 'KM',
  'comoros': 'KM',
  'congo': 'CG',
  'congobrazzaville': 'CG',
  'republiqueducongo': 'CG',
  'republicofthecongo': 'CG',
  'rdcongo': 'CD',
  'rdc': 'CD',
  'congokinshasa': 'CD',
  'drcongo': 'CD',
  'democraticrepublicofthecongo': 'CD',
  'republiquedemocratiqueducongo': 'CD',
  'cotedivoire': 'CI',
  'ivorycoast': 'CI',
  'djibouti': 'DJ',
  'egypte': 'EG',
  'egypt': 'EG',
  'guineeequatoriale': 'GQ',
  'equatorialguinea': 'GQ',
  'erythree': 'ER',
  'eritrea': 'ER',
  'eswatini': 'SZ',
  'swaziland': 'SZ',
  'ethiopie': 'ET',
  'ethiopia': 'ET',
  'gabon': 'GA',
  'gambie': 'GM',
  'gambia': 'GM',
  'ghana': 'GH',
  'guinee': 'GN',
  'guinea': 'GN',
  'guineebissau': 'GW',
  'guineabissau': 'GW',
  'kenya': 'KE',
  'lesotho': 'LS',
  'liberia': 'LR',
  'libye': 'LY',
  'libya': 'LY',
  'madagascar': 'MG',
  'malawi': 'MW',
  'mali': 'ML',
  'mauritanie': 'MR',
  'mauritania': 'MR',
  'maurice': 'MU',
  'mauritius': 'MU',
  'maroc': 'MA',
  'morocco': 'MA',
  'mozambique': 'MZ',
  'namibie': 'NA',
  'namibia': 'NA',
  'niger': 'NE',
  'nigeria': 'NG',
  'rwanda': 'RW',
  'saotomeetprincipe': 'ST',
  'saotomeandprincipe': 'ST',
  'senegal': 'SN',
  'seychelles': 'SC',
  'sierraleone': 'SL',
  'somalie': 'SO',
  'somalia': 'SO',
  'afriquedusud': 'ZA',
  'southafrica': 'ZA',
  'soudandusud': 'SS',
  'southsudan': 'SS',
  'soudan': 'SD',
  'sudan': 'SD',
  'tanzanie': 'TZ',
  'tanzania': 'TZ',
  'togo': 'TG',
  'tunisie': 'TN',
  'tunisia': 'TN',
  'ouganda': 'UG',
  'uganda': 'UG',
  'zambie': 'ZM',
  'zambia': 'ZM',
  'zimbabwe': 'ZW',
};

String _normalizeCountryName(String input) {
  const from = 'àáâãäçèéêëìíîïñòóôõöùúûü';
  const to = 'aaaaaceeeeiiiinooooouuuu';
  final buf = StringBuffer();
  for (final ch in input.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    buf.write(i >= 0 ? to[i] : ch);
  }
  return buf.toString().replaceAll(RegExp(r'[^a-z]'), '');
}

String _codeToFlagEmoji(String code) {
  return String.fromCharCodes(
    code.toUpperCase().codeUnits.map((c) => 0x1F1E6 + c - 0x41),
  );
}

class ServerConfigQuota {
  final String serverId;
  final int jours;
  final double quotaGo;
  final DateTime? expiresAt;

  const ServerConfigQuota({
    required this.serverId,
    required this.jours,
    required this.quotaGo,
    this.expiresAt,
  });

  factory ServerConfigQuota.fromJson(Map<String, dynamic> json) {
    return ServerConfigQuota(
      serverId: (json['server_id'] ?? '').toString(),
      jours: int.tryParse((json['jours'] ?? '30').toString()) ?? 30,
      quotaGo: double.tryParse((json['quota_go'] ?? '0').toString()) ?? 0.0,
      expiresAt: json['expires_at'] != null
          ? DateTime.tryParse(json['expires_at'].toString())
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'server_id': serverId,
        'jours': jours,
        'quota_go': quotaGo,
        'expires_at': expiresAt?.toIso8601String(),
      };

  bool get isExpired => expiresAt != null && DateTime.now().isAfter(expiresAt!);
}

class ActivationCode {
  final String id;
  final String code;
  final String nom;
  final List<ServerConfigQuota> configs;
  final bool actif;
  final bool isUsed;
  final String? deviceActivatedId;
  final DateTime? expiresAt;

  /// Code test partagé (essai gratuit).
  final bool isTest;

  /// Forfait gratuit quotidien (sans code).
  final bool isFree;
  final double freeDailyMb;
  final double freeUsedMb; // conso gratuite du jour (clients avec code)
  final DateTime? freeResetsAt;
  final String? freeMessage;

  const ActivationCode({
    required this.id,
    required this.code,
    required this.nom,
    required this.configs,
    required this.actif,
    required this.isUsed,
    this.deviceActivatedId,
    this.expiresAt,
    this.isTest = false,
    this.isFree = false,
    this.freeDailyMb = 0,
    this.freeUsedMb = 0,
    this.freeResetsAt,
    this.freeMessage,
  });

  /// Copie avec une nouvelle heure de renouvellement (forfait gratuit).
  ActivationCode withFreeResetsAt(DateTime at, {double? usedMb}) => ActivationCode(
        id: id,
        code: code,
        nom: nom,
        configs: configs,
        actif: actif,
        isUsed: isUsed,
        deviceActivatedId: deviceActivatedId,
        expiresAt: expiresAt,
        isTest: isTest,
        isFree: isFree,
        freeDailyMb: freeDailyMb,
        freeUsedMb: usedMb ?? freeUsedMb,
        freeResetsAt: at,
        freeMessage: freeMessage,
      );

  factory ActivationCode.fromJson(Map<String, dynamic> json) {
    final rawConfigs = json['configs'];
    final parsedConfigs = <ServerConfigQuota>[];
    if (rawConfigs is List) {
      for (final item in rawConfigs) {
        if (item is Map<String, dynamic>) {
          parsedConfigs.add(ServerConfigQuota.fromJson(item));
        } else if (item is Map) {
          parsedConfigs.add(
            ServerConfigQuota.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    return ActivationCode(
      id: (json['id'] ?? '').toString(),
      code: (json['code'] ?? '').toString(),
      nom: (json['nom'] ?? 'Accès Tchiroma').toString(),
      configs: parsedConfigs,
      actif: json['actif'] == true,
      isUsed: json['is_used'] == true,
      deviceActivatedId: json['device_activated_id']?.toString(),
      expiresAt: json['expires_at'] != null
          ? DateTime.tryParse(json['expires_at'].toString())
          : null,
      isTest: json['is_test'] == true,
      isFree: json['is_free'] == true,
      freeDailyMb: double.tryParse((json['free_daily_mb'] ?? '0').toString()) ?? 0,
      freeUsedMb: double.tryParse((json['free_used_mb'] ?? '0').toString()) ?? 0,
      freeResetsAt: json['free_resets_at'] != null
          ? DateTime.tryParse(json['free_resets_at'].toString())
          : null,
      freeMessage: (json['free_message'] == null || json['free_message'].toString().trim().isEmpty)
          ? null
          : json['free_message'].toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'nom': nom,
        'configs': configs.map((c) => c.toJson()).toList(),
        'actif': actif,
        'is_used': isUsed,
        'device_activated_id': deviceActivatedId,
        'expires_at': expiresAt?.toIso8601String(),
        'is_test': isTest,
        'is_free': isFree,
        'free_daily_mb': freeDailyMb,
        'free_used_mb': freeUsedMb,
        'free_resets_at': freeResetsAt?.toIso8601String(),
        'free_message': freeMessage,
      };

  ServerConfigQuota? quotaForServer(String serverId) {
    for (final cfg in configs) {
      if (cfg.serverId == serverId) {
        return cfg;
      }
    }
    return null;
  }

  /// Date d'expiration globale : celle du code, sinon la plus lointaine des
  /// expirations par serveur (le panel enregistre la durée par serveur).
  DateTime? get effectiveExpiry {
    if (expiresAt != null) return expiresAt;
    if (configs.isEmpty) return null;
    DateTime? latest;
    for (final cfg in configs) {
      final e = cfg.expiresAt;
      if (e == null) return null; // un serveur sans limite => pas d'expiration globale
      if (latest == null || e.isAfter(latest)) latest = e;
    }
    return latest;
  }

  bool get isExpired {
    final e = effectiveExpiry;
    if (e == null) return false;
    return DateTime.now().isAfter(e);
  }
}

class VpnServer {
  final String id;
  final String nom;
  final String type;
  final Map<String, dynamic> data;

  /// Serveur du forfait gratuit quotidien, offert en plus de l'abonnement.
  final bool isFreeServer;

  const VpnServer({
    required this.id,
    required this.nom,
    required this.type,
    required this.data,
    this.isFreeServer = false,
  });

  factory VpnServer.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic> parsedData = {};
    final rawData = json['data'];
    if (rawData is Map<String, dynamic>) {
      parsedData = rawData;
    } else if (rawData is Map) {
      parsedData = Map<String, dynamic>.from(rawData);
    } else if (rawData is String && rawData.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawData);
        if (decoded is Map) {
          parsedData = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }

    return VpnServer(
      id: (json['id'] ?? '').toString(),
      nom: (json['nom'] ?? parsedData['MyServer'] ?? 'Serveur VPN').toString(),
      type: (json['type'] ?? 'SSH').toString(),
      data: parsedData,
      isFreeServer: json['is_free_server'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'nom': nom,
        'type': type,
        'data': data,
        'is_free_server': isFreeServer,
      };

  String _str(String key, [String fallback = '']) {
    final v = data[key];
    if (v == null) return fallback;
    final t = v.toString().trim();
    return t.isEmpty ? fallback : t;
  }

  /// Protocole normalisé. Le panel enregistre D, H, S, P, L, U, V, Y, WS, RT.
  String get protocol {
    final t = type.trim().toUpperCase();
    switch (t) {
      case 'D':
        return 'ssh';
      case 'H':
        return 'ssh_proxy';
      case 'S':
        return 'ssh_ssl';
      case 'P':
        return 'ssh_ssl_payload';
      case 'L':
        return 'slowdns';
      case 'U':
        return 'udp';
      case 'V':
        return 'v2ray';
      case 'Y':
        return 'hysteria';
      case 'WS':
        return 'websocket';
      case 'RT':
        return 'request';
      case 'SB':
        return 'singbox';
    }
    if (t.contains('SING')) return 'singbox';
    if (t.contains('V2RAY') ||
        t.contains('XRAY') ||
        t.contains('VLESS') ||
        t.contains('VMESS')) {
      return 'v2ray';
    }
    if (t.contains('SLOWDNS')) return 'slowdns';
    if (t.contains('HYSTERIA')) return 'hysteria';
    if (t.contains('UDP')) return 'udp';
    if (t.contains('WEBSOCKET') || t.contains('WS')) return 'websocket';
    if (t.contains('SSL')) return 'ssh_ssl';
    return 'ssh';
  }

  String get typeLabel {
    switch (protocol) {
      case 'ssh':
        return 'SSH';
      case 'ssh_proxy':
        return 'SSH + Proxy';
      case 'ssh_ssl':
        return 'SSH + SSL';
      case 'ssh_ssl_payload':
        return 'SSH + SSL + Payload';
      case 'slowdns':
        return 'SlowDNS';
      case 'udp':
        return 'UDP';
      case 'v2ray':
        return 'V2Ray';
      case 'hysteria':
        return 'Hysteria';
      case 'websocket':
        return 'WebSocket';
      case 'request':
        return 'HTTP Request';
      case 'singbox':
        return _singboxLabel();
    }
    return type.toUpperCase();
  }

  String get flag {
    final f = (data['Flag'] ??
            data['flag'] ??
            data['Country'] ??
            data['country'] ??
            data['Pays'] ??
            data['pays'] ??
            '')
        .toString()
        .trim();
    if (f.isEmpty) return '🌐';
    // Code pays à 2 lettres (ex. "Cm", "FR", "SN") -> emoji drapeau
    if (RegExp(r'^[A-Za-z]{2}$').hasMatch(f)) {
      return _codeToFlagEmoji(f);
    }
    // Nom de pays africain (ex. "Cameroun", "Côte d'Ivoire")
    final code = _africanCountryCodes[_normalizeCountryName(f)];
    if (code != null) return _codeToFlagEmoji(code);
    return f;
  }

  String get serverIp => _str('ServerIP', _str('host', '0.0.0.0'));
  String get serverPort => _str('ServerPort', _str('port', '443'));
  String get sslPort => _str('SSLPort', '443');
  String get sni => _str('SNI', _str('sni'));
  String get serverUser => _str('ServerUser');
  String get serverPass => _str('ServerPass');
  String get payload => _str('Payload');
  String get proxyIp => _str('ProxyIP');
  String get proxyPort => _str('ProxyPort');
  String get slowDns => _str('SlowDns');
  String get slowChave => _str('SlowChave');
  String get nameServer => _str('NameServer', slowDns);
  String get v2rayJson => _str('v2rayJson');
  String get wsHost => _str('wsHost');
  String get wsPort => _str('wsPort', '80');
  String get wsPath => _str('wsPath', '/');
  String get wsBackend => _str('wsBackend');
  String get wsExtraHeaders => _str('wsExtraHeaders');
  String get wsPayload => _str('wsPayload');
  String get rtHost => _str('rtHost');
  String get rtPort => _str('rtPort', '80');
  String get rtPayload => _str('rtPayload');
  String get udpServer => _str('udpserver');
  String get udpAuth => _str('udpauth');
  String get udpObfs => _str('udpobfs');
  String get udpBuffer => _str('udpbuffer');
  String get udpDown => _str('udpdown');
  String get udpUp => _str('udpup');
  String get hysteriaServer => _str('hysteriaServer');
  String get hysteriaAuth => _str('hysteriaAuth');
  String get hysteriaSni => _str('hysteriaSNI', sni);
  String get hysteriaReceiveWindow => _str('hysteriaReceiveWindow');
  String get hysteriaObfs => _str('hysteriaObfs');
  String get hysteriaVersion => _str('hysteriaVersion', '2');

  /// Type SB du panel : lien (vless://, hy2://...) ou JSON sing-box.
  String get singboxConfig => _str('sbConfig');

  /// Nom lisible du protocole d'un serveur sing-box (VLESS, Hysteria 2...).
  String _singboxLabel() {
    final c = singboxConfig.trim();
    final i = c.indexOf('://');
    String k = '';
    if (i > 0) {
      k = c.substring(0, i).toLowerCase();
    } else {
      final m = RegExp(r'"type"\s*:\s*"([a-z0-9]+)"').firstMatch(c);
      k = m?.group(1) ?? '';
    }
    const names = {
      'vless': 'VLESS', 'vmess': 'VMess', 'trojan': 'Trojan', 'ss': 'Shadowsocks',
      'shadowsocks': 'Shadowsocks', 'hysteria2': 'Hysteria 2', 'hy2': 'Hysteria 2',
      'hysteria': 'Hysteria', 'tuic': 'TUIC', 'anytls': 'AnyTLS', 'ssh': 'SSH',
    };
    return names[k] ?? 'sing-box';
  }

  String _singboxEndpoint() {
    final c = singboxConfig.trim();
    final i = c.indexOf('://');
    if (i > 0) {
      var b = c.substring(i + 3).split('#').first.split('?').first.split('/').first;
      final at = b.lastIndexOf('@');
      if (at >= 0) b = b.substring(at + 1);
      if (!c.startsWith('vmess')) return b;
    }
    try {
      final j = jsonDecode(c);
      Map? o = j is Map ? j : null;
      if (o != null && o['outbounds'] is List) {
        o = (o['outbounds'] as List).whereType<Map>().firstWhere(
              (x) => x['server'] != null,
              orElse: () => const {},
            );
      }
      if (o != null && o['server'] != null) return '${o['server']}:${o['server_port'] ?? ''}';
    } catch (_) {}
    return 'sing-box';
  }

  String _v2rayEndpoint() {
    if (v2rayJson.isEmpty) return '$serverIp:$serverPort';
    try {
      final decoded = jsonDecode(v2rayJson);
      final outbounds = decoded['outbounds'] as List;
      for (final ob in outbounds) {
        final vnext = ob['settings']?['vnext'];
        if (vnext is List && vnext.isNotEmpty) {
          return '${vnext.first['address']}:${vnext.first['port']}';
        }
        final servers = ob['settings']?['servers'];
        if (servers is List && servers.isNotEmpty) {
          return '${servers.first['address']}:${servers.first['port']}';
        }
      }
    } catch (_) {}
    return 'Config JSON';
  }

  String get endpointSummary {
    switch (protocol) {
      case 'websocket':
        return '${wsHost.isNotEmpty ? wsHost : serverIp}:$wsPort';
      case 'request':
        return '${rtHost.isNotEmpty ? rtHost : serverIp}:$rtPort';
      case 'ssh_ssl':
      case 'ssh_ssl_payload':
        return '$serverIp:$sslPort';
      case 'hysteria':
        return hysteriaServer.isNotEmpty
            ? hysteriaServer
            : '$serverIp:$serverPort';
      case 'udp':
        return udpServer.isNotEmpty ? udpServer : '$serverIp:$serverPort';
      case 'v2ray':
        return _v2rayEndpoint();
      case 'singbox':
        return _singboxEndpoint();
    }
    return '$serverIp:$serverPort';
  }
}

class DeviceRecord {
  final String? id;
  final String deviceId;
  final String nom;
  final String codesId;
  final String? serverId;
  final DateTime? lastSeen;
  final double dataUsedGb;
  final bool bloque;

  /// Date d'expiration de l'appareil (définie dans le panel). null = illimitée.
  final DateTime? expiresAt;

  /// Consommation (Go) par serveur : { "id_serveur": go }.
  final Map<String, double> serverUsage;

  const DeviceRecord({
    this.id,
    required this.deviceId,
    required this.nom,
    required this.codesId,
    this.serverId,
    this.lastSeen,
    required this.dataUsedGb,
    required this.bloque,
    this.expiresAt,
    this.serverUsage = const {},
  });

  bool get isExpired =>
      expiresAt != null && DateTime.now().isAfter(expiresAt!);

  double usedOn(String serverId) => serverUsage[serverId] ?? 0.0;

  static Map<String, double> _parseUsage(dynamic raw) {
    if (raw is String && raw.isNotEmpty) {
      try {
        raw = jsonDecode(raw);
      } catch (_) {
        return {};
      }
    }
    final out = <String, double>{};
    if (raw is Map) {
      raw.forEach((k, v) {
        final d = double.tryParse(v.toString());
        if (d != null) out[k.toString()] = d;
      });
    }
    return out;
  }

  factory DeviceRecord.fromJson(Map<String, dynamic> json) {
    return DeviceRecord(
      id: json['id']?.toString(),
      deviceId: (json['device_id'] ?? '').toString(),
      nom: (json['nom'] ?? 'Appareil Mobile').toString(),
      codesId: (json['code_id'] ?? json['codes_id'] ?? '').toString(),
      serverId: json['server_id']?.toString(),
      lastSeen: json['last_seen'] != null
          ? DateTime.tryParse(json['last_seen'].toString())
          : null,
      dataUsedGb:
          double.tryParse((json['data_used_gb'] ?? '0').toString()) ?? 0.0,
      bloque: json['bloque'] == true,
      expiresAt: json['expires_at'] != null
          ? DateTime.tryParse(json['expires_at'].toString())
          : null,
      serverUsage: _parseUsage(json['server_usage']),
    );
  }

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'device_id': deviceId,
        'nom': nom,
        'code_id': codesId,
        'server_id': serverId,
        'last_seen': lastSeen?.toIso8601String(),
        'data_used_gb': dataUsedGb,
        'bloque': bloque,
        'expires_at': expiresAt?.toIso8601String(),
        'server_usage': serverUsage,
      };

  DeviceRecord copyWith({
    String? serverId,
    DateTime? lastSeen,
    double? dataUsedGb,
    bool? bloque,
    Map<String, double>? serverUsage,
  }) {
    return DeviceRecord(
      id: id,
      deviceId: deviceId,
      nom: nom,
      codesId: codesId,
      serverId: serverId ?? this.serverId,
      lastSeen: lastSeen ?? this.lastSeen,
      dataUsedGb: dataUsedGb ?? this.dataUsedGb,
      bloque: bloque ?? this.bloque,
      expiresAt: expiresAt,
      serverUsage: serverUsage ?? this.serverUsage,
    );
  }
}

class ClientSession {
  final ActivationCode code;
  final DeviceRecord device;
  final List<VpnServer> servers;
  final bool isDemo;

  /// Activé hors ligne avec une clé : le panel doit encore confirmer
  /// (fait automatiquement à la première connexion, à travers le tunnel).
  final bool pendingActivation;

  const ClientSession({
    required this.code,
    required this.device,
    required this.servers,
    this.isDemo = false,
    this.pendingActivation = false,
  });

  ClientSession copyWith({
    ActivationCode? code,
    DeviceRecord? device,
    List<VpnServer>? servers,
  }) {
    return ClientSession(
      code: code ?? this.code,
      device: device ?? this.device,
      servers: servers ?? this.servers,
      isDemo: isDemo,
      pendingActivation: pendingActivation,
    );
  }

  /// Quota, consommation et validité d'un serveur pour cet appareil.
  /// Serveur gratuit offert EN PLUS de l'abonnement (client avec code).
  bool isFreeExtra(String serverId) =>
      !code.isFree && servers.any((s) => s.id == serverId && s.isFreeServer);

  /// Conso gratuite du jour : panel + conso locale pas encore envoyée.
  double get freeExtraUsedGo {
    var local = 0.0;
    for (final s in servers) {
      if (s.isFreeServer) local += device.usedOn(s.id);
    }
    return code.freeUsedMb / 1024 + local;
  }

  ServerQuotaState quotaState(String serverId) {
    final cfg = code.quotaForServer(serverId);
    if (isFreeExtra(serverId)) {
      return ServerQuotaState(
        usedGo: freeExtraUsedGo,
        quotaGo: code.freeDailyMb > 0 ? code.freeDailyMb / 1024 : 0.0001,
        freeResetsAt: code.freeResetsAt,
        isFree: true,
      );
    }
    if (code.isFree) {
      // Forfait gratuit : un seul compteur du jour, partagé par les serveurs gratuits.
      return ServerQuotaState(
        usedGo: device.dataUsedGb,
        quotaGo: code.freeDailyMb > 0 ? code.freeDailyMb / 1024 : (cfg?.quotaGo ?? 0),
        freeResetsAt: code.freeResetsAt,
        isFree: true,
      );
    }
    return ServerQuotaState(
      usedGo: device.usedOn(serverId),
      quotaGo: cfg?.quotaGo ?? 0,
      expiresAt: cfg?.expiresAt,
    );
  }
}

class ServerQuotaState {
  final double usedGo;
  final double quotaGo; // 0 = illimité
  final DateTime? expiresAt;
  final bool isFree;
  final DateTime? freeResetsAt;

  const ServerQuotaState({
    required this.usedGo,
    required this.quotaGo,
    this.expiresAt,
    this.isFree = false,
    this.freeResetsAt,
  });

  bool get unlimited => quotaGo <= 0;
  double get remainingGo =>
      unlimited ? double.infinity : (quotaGo - usedGo).clamp(0, quotaGo).toDouble();
  double get fraction =>
      unlimited ? 0 : (usedGo / quotaGo).clamp(0.0, 1.0).toDouble();
  bool get isExpired =>
      expiresAt != null && DateTime.now().isAfter(expiresAt!);
  bool get isExhausted => !unlimited && usedGo >= quotaGo;
  bool get available => !isExpired && !isExhausted;

  /// Raison du blocage, ou null si le serveur est utilisable.
  String? get blockReason {
    if (isExpired) return 'L\'accès à ce serveur a expiré.';
    if (isExhausted && isFree) return freeExhaustedMessage(quotaGo * 1024, freeResetsAt);
    if (isExhausted) {
      return 'Quota épuisé pour ce serveur (${quotaGo.toStringAsFixed(quotaGo % 1 == 0 ? 0 : 1)} Go).';
    }
    return null;
  }
}

enum VpnTunnelStatus {
  disconnected,
  connecting,
  connected,
  disconnecting,
  killSwitchTriggered,
  error,
}

class VpnLiveStats {
  final int pingMs;
  final double downloadKbps;
  final double uploadKbps;
  final int sessionBytes;
  final Duration duration;

  const VpnLiveStats({
    this.pingMs = 0,
    this.downloadKbps = 0,
    this.uploadKbps = 0,
    this.sessionBytes = 0,
    this.duration = Duration.zero,
  });

  String get formattedDuration {
    final hours = duration.inHours.toString().padLeft(2, '0');
    final minutes = (duration.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }

  static String formatSpeed(double kbps) {
    if (kbps >= 1024) {
      return '${(kbps / 1024).toStringAsFixed(2)} Mo/s';
    }
    return '${kbps.toStringAsFixed(0)} Ko/s';
  }
}

enum SyncStatus {
  ok,
  notFound,
  usedElsewhere,
  blocked,
  disabled,
  expired,
  quota,
  deviceExpired,
  freeOff,
  freeFull,
  trialOver,
  trialFull,
  trialUsed,
  noServer,
  deleted,
  unbound,
  unknown,
}

SyncStatus syncStatusFromString(String raw) {
  switch (raw) {
    case 'ok':
      return SyncStatus.ok;
    case 'not_found':
      return SyncStatus.notFound;
    case 'used_elsewhere':
      return SyncStatus.usedElsewhere;
    case 'blocked':
      return SyncStatus.blocked;
    case 'disabled':
      return SyncStatus.disabled;
    case 'expired':
      return SyncStatus.expired;
    case 'quota':
      return SyncStatus.quota;
    case 'device_expired':
      return SyncStatus.deviceExpired;
    case 'free_off':
      return SyncStatus.freeOff;
    case 'free_full':
      return SyncStatus.freeFull;
    case 'trial_over':
      return SyncStatus.trialOver;
    case 'trial_full':
      return SyncStatus.trialFull;
    case 'trial_used':
      return SyncStatus.trialUsed;
    case 'no_server':
      return SyncStatus.noServer;
    case 'deleted':
      return SyncStatus.deleted;
    case 'unbound':
      return SyncStatus.unbound;
  }
  return SyncStatus.unknown;
}

class SyncResult {
  final SyncStatus status;
  final ClientSession? session;

  const SyncResult(this.status, [this.session]);

  bool get isOk => status == SyncStatus.ok;

  /// L'accès a été retiré : l'appli doit revenir à l'écran d'activation.
  bool get isRevoked =>
      status == SyncStatus.deleted ||
      status == SyncStatus.unbound ||
      status == SyncStatus.freeOff;

  String get message {
    switch (status) {
      case SyncStatus.ok:
        return '';
      case SyncStatus.notFound:
        return 'Code d\'activation introuvable.';
      case SyncStatus.usedElsewhere:
        return 'Ce code est déjà activé sur un autre appareil.';
      case SyncStatus.blocked:
        return 'Appareil bloqué par l\'administrateur.';
      case SyncStatus.disabled:
        return 'Ce code a été désactivé par l\'administrateur.';
      case SyncStatus.expired:
        return 'Votre abonnement est expiré.';
      case SyncStatus.quota:
        final c = session?.code;
        return (c != null && c.isFree)
            ? freeExhaustedMessage(c.freeDailyMb, c.freeResetsAt)
            : 'Quota de données épuisé.';
      case SyncStatus.freeOff:
        return 'Le forfait gratuit est momentanément indisponible. Entrez un code d\'activation.';
      case SyncStatus.freeFull:
        return 'Trop de connexions gratuites aujourd\'hui. Réessayez demain ou prenez un abonnement.';
      case SyncStatus.deviceExpired:
        return 'L\'abonnement de cet appareil a expiré.';
      case SyncStatus.trialOver:
        return 'Votre essai gratuit est terminé. Contactez-nous pour un abonnement KAMER VPN.';
      case SyncStatus.trialFull:
        return 'Toutes les places de ce code test sont prises. Demandez un autre code.';
      case SyncStatus.trialUsed:
        return 'Ce téléphone a déjà profité d\'un essai gratuit. Contactez-nous pour un abonnement.';
      case SyncStatus.noServer:
        return 'Aucun serveur VPN n\'est associé à ce code.';
      case SyncStatus.deleted:
        return 'Ce code ou cet appareil a été supprimé par l\'administrateur.';
      case SyncStatus.unbound:
        return 'Ce code a été réinitialisé ou activé sur un autre appareil.';
      case SyncStatus.unknown:
        return 'Réponse inattendue du serveur.';
    }
  }
}

/// « Vos 150 Mo gratuits du jour sont épuisés. Renouvellement demain à 00:00. »
String freeExhaustedMessage(double dailyMb, DateTime? resetsAt) {
  final mb = dailyMb % 1 == 0 ? dailyMb.toStringAsFixed(0) : dailyMb.toStringAsFixed(1);
  return 'Vos $mb Mo gratuits du jour sont épuisés. ${freeRenewText(resetsAt)}';
}

/// « Renouvellement demain à 00:00. » (heure du téléphone)
String freeRenewText(DateTime? resetsAt) {
  if (resetsAt == null) return 'Renouvellement demain.';
  final r = resetsAt.toLocal();
  final now = DateTime.now();
  final hh = '${r.hour.toString().padLeft(2, '0')}:${r.minute.toString().padLeft(2, '0')}';
  final sameDay = r.year == now.year && r.month == now.month && r.day == now.day;
  final tomorrow = now.add(const Duration(days: 1));
  final isTomorrow = r.year == tomorrow.year && r.month == tomorrow.month && r.day == tomorrow.day;
  if (sameDay) return 'Renouvellement aujourd\'hui à $hh.';
  if (isTomorrow) return 'Renouvellement demain à $hh.';
  return 'Renouvellement le ${r.day.toString().padLeft(2, '0')}/${r.month.toString().padLeft(2, '0')} à $hh.';
}

// ---------------------------------------------------------------------
// Paiement dans l'appli
// ---------------------------------------------------------------------

class PayPlan {
  final int id;
  final String nom;
  final String description;
  final int prix;
  final double? quotaGo; // null = illimité
  final int jours;
  final List<String> servers;

  const PayPlan({
    required this.id,
    required this.nom,
    required this.description,
    required this.prix,
    required this.quotaGo,
    required this.jours,
    required this.servers,
  });

  factory PayPlan.fromJson(Map<String, dynamic> j) => PayPlan(
        id: int.tryParse('${j['id']}') ?? 0,
        nom: (j['nom'] ?? '').toString(),
        description: (j['description'] ?? '').toString(),
        prix: int.tryParse('${j['prix']}') ?? 0,
        quotaGo: j['quota_go'] == null ? null : double.tryParse('${j['quota_go']}'),
        jours: int.tryParse('${j['jours']}') ?? 30,
        servers: (j['servers'] is List) ? (j['servers'] as List).map((e) => e.toString()).toList() : const [],
      );

  String get quotaLabel {
    final q = quotaGo;
    if (q == null || q <= 0) return 'Illimité';
    if (q < 1) return '${(q * 1024).round()} Mo';
    return '${q % 1 == 0 ? q.toStringAsFixed(0) : q.toStringAsFixed(1).replaceAll('.', ',')} Go';
  }

  String get daysLabel => jours == 1 ? '1 jour' : '$jours jours';

  String get priceLabel {
    final s = prix.toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
      b.write(s[i]);
    }
    return '$b F';
  }
}

class PayCatalog {
  final bool enabled;
  final bool om;
  final bool momo;
  final List<PayPlan> plans;

  const PayCatalog({required this.enabled, required this.om, required this.momo, required this.plans});

  factory PayCatalog.fromJson(Map<String, dynamic> j) => PayCatalog(
        enabled: j['enabled'] == true,
        om: j['om'] == true,
        momo: j['momo'] == true,
        plans: (j['plans'] is List)
            ? (j['plans'] as List)
                .whereType<Map>()
                .map((e) => PayPlan.fromJson(Map<String, dynamic>.from(e)))
                .toList()
            : const [],
      );
}

class PayOrder {
  final String ref;
  final int prix;
  final String operator; // om | momo
  final String ussd;
  final int minutes;
  final bool recharge;
  final String planName;
  final int createdAtMs;

  const PayOrder({
    required this.ref,
    required this.prix,
    required this.operator,
    required this.ussd,
    required this.minutes,
    required this.recharge,
    this.planName = '',
    this.createdAtMs = 0,
  });

  factory PayOrder.fromJson(Map<String, dynamic> j) => PayOrder(
        ref: (j['ref'] ?? '').toString(),
        prix: int.tryParse('${j['prix']}') ?? 0,
        operator: (j['operator'] ?? 'om').toString(),
        ussd: (j['ussd'] ?? '').toString(),
        minutes: int.tryParse('${j['minutes']}') ?? 30,
        recharge: j['recharge'] == true,
        planName: (j['plan_name'] ?? '').toString(),
        createdAtMs: int.tryParse('${j['created_at_ms']}') ?? DateTime.now().millisecondsSinceEpoch,
      );

  PayOrder withPlanName(String name) => PayOrder(
        ref: ref, prix: prix, operator: operator, ussd: ussd, minutes: minutes,
        recharge: recharge, planName: name, createdAtMs: createdAtMs,
      );

  Map<String, dynamic> toJson() => {
        'ref': ref,
        'prix': prix,
        'operator': operator,
        'ussd': ussd,
        'minutes': minutes,
        'recharge': recharge,
        'plan_name': planName,
        'created_at_ms': createdAtMs,
      };

  /// Gardée 24 h : si le téléphone marchand était hors ligne, la confirmation peut arriver tard.
  bool get isExpiredLocally =>
      DateTime.now().millisecondsSinceEpoch - createdAtMs > 24 * 60 * 60 * 1000;
}

class PayStatus {
  final String status; // pending | paid | expired | cancelled | unknown
  final bool isNew;
  final String? code;

  const PayStatus({required this.status, required this.isNew, this.code});

  factory PayStatus.fromJson(Map<String, dynamic> j) => PayStatus(
        status: (j['status'] ?? 'unknown').toString(),
        isNew: j['is_new'] == true,
        code: j['code']?.toString(),
      );

  bool get isPaid => status == 'paid';
  bool get isFinal => status != 'pending';
}
