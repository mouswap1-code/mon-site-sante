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

  const ActivationCode({
    required this.id,
    required this.code,
    required this.nom,
    required this.configs,
    required this.actif,
    required this.isUsed,
    this.deviceActivatedId,
    this.expiresAt,
  });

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
      };

  ServerConfigQuota? quotaForServer(String serverId) {
    for (final cfg in configs) {
      if (cfg.serverId == serverId) {
        return cfg;
      }
    }
    return configs.isNotEmpty ? configs.first : null;
  }

  bool get isExpired {
    if (expiresAt == null) return false;
    return DateTime.now().isAfter(expiresAt!);
  }
}

class VpnServer {
  final String id;
  final String nom;
  final String type;
  final Map<String, dynamic> data;

  const VpnServer({
    required this.id,
    required this.nom,
    required this.type,
    required this.data,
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
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'nom': nom,
        'type': type,
        'data': data,
      };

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

  String get serverIp =>
      (data['ServerIP'] ?? data['host'] ?? '0.0.0.0').toString();

  String get serverPort {
    final p = (data['ServerPort'] ?? data['port'] ?? '').toString().trim();
    return p.isEmpty ? '443' : p;
  }

  String get sslPort => (data['SSLPort'] ?? '443').toString();

  String get sni => (data['SNI'] ?? data['sni'] ?? '').toString();

  String get serverUser => (data['ServerUser'] ?? '').toString();

  String get serverPass => (data['ServerPass'] ?? '').toString();

  String get payload => (data['Payload'] ?? '').toString();

  String get slowDns => (data['SlowDns'] ?? '').toString();

  String get v2rayJson => (data['v2rayJson'] ?? '').toString();

  String get wsHost => (data['wsHost'] ?? '').toString();

  String get wsPort {
    final p = (data['wsPort'] ?? '').toString().trim();
    return p.isEmpty ? '80' : p;
  }

  String get wsPath => (data['wsPath'] ?? '/').toString();

  String get endpointSummary {
    final t = type.toUpperCase();
    if (t.contains('WS') || t.contains('WEBSOCKET')) {
      final host = wsHost.isNotEmpty ? wsHost : serverIp;
      return '$host:$wsPort';
    }
    if (t.contains('SSL')) {
      return '$serverIp:$sslPort';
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

  const DeviceRecord({
    this.id,
    required this.deviceId,
    required this.nom,
    required this.codesId,
    this.serverId,
    this.lastSeen,
    required this.dataUsedGb,
    required this.bloque,
  });

  factory DeviceRecord.fromJson(Map<String, dynamic> json) {
    return DeviceRecord(
      id: json['id']?.toString(),
      deviceId: (json['device_id'] ?? '').toString(),
      nom: (json['nom'] ?? 'Appareil Mobile').toString(),
      codesId: (json['codes_id'] ?? '').toString(),
      serverId: json['server_id']?.toString(),
      lastSeen: json['last_seen'] != null
          ? DateTime.tryParse(json['last_seen'].toString())
          : null,
      dataUsedGb:
          double.tryParse((json['data_used_gb'] ?? '0').toString()) ?? 0.0,
      bloque: json['bloque'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'device_id': deviceId,
        'nom': nom,
        'codes_id': codesId,
        'server_id': serverId,
        'last_seen': lastSeen?.toIso8601String(),
        'data_used_gb': dataUsedGb,
        'bloque': bloque,
      };

  DeviceRecord copyWith({
    String? serverId,
    DateTime? lastSeen,
    double? dataUsedGb,
    bool? bloque,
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
    );
  }
}

class ClientSession {
  final ActivationCode code;
  final DeviceRecord device;
  final List<VpnServer> servers;
  final bool isDemo;

  const ClientSession({
    required this.code,
    required this.device,
    required this.servers,
    this.isDemo = false,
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
    );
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
