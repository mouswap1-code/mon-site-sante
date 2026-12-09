class ServerConfigQuota {
  final String serverId;
  final int jours;
  final double quotaGo;
  final DateTime? expiresAt;

  ServerConfigQuota({
    required this.serverId,
    required this.jours,
    required this.quotaGo,
    this.expiresAt,
  });

  factory ServerConfigQuota.fromJson(Map<String, dynamic> json) {
    return ServerConfigQuota(
      serverId: (json['server_id'] ?? '').toString(),
      jours: json['jours'] ?? 30,
      quotaGo: (json['quota_go'] ?? 0).toDouble(),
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
  final bool isPaused;
  final String? deviceActivatedId;
  final DateTime? expiresAt;

  ActivationCode({
    required this.id,
    required this.code,
    required this.nom,
    required this.configs,
    required this.actif,
    required this.isUsed,
    this.isPaused = false,
    this.deviceActivatedId,
    this.expiresAt,
  });

  bool get isExpired =>
      expiresAt != null && expiresAt!.isBefore(DateTime.now());

  ServerConfigQuota? quotaForServer(String serverId) {
    try {
      return configs.firstWhere((c) => c.serverId == serverId);
    } catch (_) {
      return null;
    }
  }

  factory ActivationCode.fromJson(Map<String, dynamic> json) {
    final rawConfigs = json['configs'];
    List<ServerConfigQuota> parsedConfigs = [];

    if (rawConfigs is List) {
      parsedConfigs = rawConfigs
          .map((e) =>
              ServerConfigQuota.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }

    return ActivationCode(
      id: (json['id'] ?? '').toString(),
      code: json['code'] ?? '',
      nom: json['nom'] ?? 'Anonyme',
      configs: parsedConfigs,
      actif: json['actif'] ?? true,
      isUsed: json['is_used'] ?? false,
      isPaused: json['is_paused'] ?? false,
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
        'is_paused': isPaused,
        'device_activated_id': deviceActivatedId,
        'expires_at': expiresAt?.toIso8601String(),
      };
}

class DeviceRecord {
  final String? id;
  final String deviceId;
  final String nom;
  final String codeId;
  final DateTime? lastSeen;
  final double dataUsedGb;
  final bool bloque;
  final String? serverId;

  DeviceRecord({
    this.id,
    required this.deviceId,
    required this.nom,
    required this.codeId,
    this.lastSeen,
    required this.dataUsedGb,
    required this.bloque,
    this.serverId,
  });

  factory DeviceRecord.fromJson(Map<String, dynamic> json) {
    return DeviceRecord(
      id: json['id']?.toString(),
      deviceId: json['device_id'] ?? '',
      nom: json['nom'] ?? 'Appareil',
      codeId: (json['code_id'] ?? json['codes_id'] ?? '').toString(),
      lastSeen: json['last_seen'] != null
          ? DateTime.tryParse(json['last_seen'].toString())
          : null,
      dataUsedGb: (json['data_used_gb'] ?? 0).toDouble(),
      bloque: json['bloque'] ?? false,
      serverId: json['server_id']?.toString(),
    );
  }

  DeviceRecord copyWith({
    String? id,
    String? deviceId,
    String? nom,
    String? codeId,
    DateTime? lastSeen,
    double? dataUsedGb,
    bool? bloque,
    String? serverId,
  }) {
    return DeviceRecord(
      id: id ?? this.id,
      deviceId: deviceId ?? this.deviceId,
      nom: nom ?? this.nom,
      codeId: codeId ?? this.codeId,
      lastSeen: lastSeen ?? this.lastSeen,
      dataUsedGb: dataUsedGb ?? this.dataUsedGb,
      bloque: bloque ?? this.bloque,
      serverId: serverId ?? this.serverId,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'device_id': deviceId,
        'nom': nom,
        'code_id': codeId,
        'last_seen': lastSeen?.toIso8601String(),
        'data_used_gb': dataUsedGb,
        'bloque': bloque,
        'server_id': serverId,
      };
}

class VpnServer {
  final String id;
  final String nom;
  final String type;
  final Map<String, dynamic> data;

  VpnServer({
    required this.id,
    required this.nom,
    required this.type,
    required this.data,
  });

  String get flag => (data['Flag'] ?? '').toString();
  String get serverIp => (data['ServerIP'] ?? '').toString();
  String get serverPort => (data['ServerPort'] ?? '').toString();
  String get sslPort => (data['SSLPort'] ?? '').toString();
  String get sni => (data['SNI'] ?? '').toString();
  String get serverUser => (data['ServerUser'] ?? '').toString();
  String get serverPass => (data['ServerPass'] ?? '').toString();
  String get payload => (data['Payload'] ?? '').toString();
  String get wsHost => (data['wsHost'] ?? '').toString();
  String get wsPath => (data['wsPath'] ?? '').toString();
  String get slowDns => (data['SlowDns'] ?? '').toString();
  String get v2rayJson => (data['v2rayJson'] ?? '').toString();
  String get proxyIp => (data['ProxyIP'] ?? '').toString();
  String get proxyPort => (data['ProxyPort'] ?? '').toString();

  String get endpointSummary {
    if (serverIp.isEmpty) return type.toUpperCase();
    return '$serverIp:$serverPort';
  }

  factory VpnServer.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    Map<String, dynamic> parsedData = {};
    if (rawData is Map) {
      parsedData = Map<String, dynamic>.from(rawData);
    }

    return VpnServer(
      id: (json['id'] ?? '').toString(),
      nom: json['nom'] ?? 'Serveur',
      type: json['type'] ?? 'SSH',
      data: parsedData,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'nom': nom,
        'type': type,
        'data': data,
      };
}

class ClientSession {
  final ActivationCode code;
  final DeviceRecord device;
  final List<VpnServer> servers;
  final bool isDemo;

  ClientSession({
    required this.code,
    required this.device,
    required this.servers,
    required this.isDemo,
  });

  ClientSession copyWith({
    ActivationCode? code,
    DeviceRecord? device,
    List<VpnServer>? servers,
    bool? isDemo,
  }) {
    return ClientSession(
      code: code ?? this.code,
      device: device ?? this.device,
      servers: servers ?? this.servers,
      isDemo: isDemo ?? this.isDemo,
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
    final h = duration.inHours.toString().padLeft(2, '0');
    final m = (duration.inMinutes % 60).toString().padLeft(2, '0');
    final s = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  static String formatSpeed(double kbps) {
    if (kbps >= 1024) return '${(kbps / 1024).toStringAsFixed(1)} Mo/s';
    return '${kbps.toStringAsFixed(0)} Ko/s';
  }
}
