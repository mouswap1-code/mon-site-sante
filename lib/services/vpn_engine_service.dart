import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/vpn_models.dart';
import 'supabase_service.dart';

class VpnEngineService extends ChangeNotifier {
  static const MethodChannel _nativeChannel = MethodChannel(
    'com.tchiroma.vpn/engine',
  );

  final SupabaseService _supabaseService;
  final Random _random = Random();

  ClientSession? _session;
  VpnServer? _selectedServer;
  VpnTunnelStatus _status = VpnTunnelStatus.disconnected;
  VpnLiveStats _stats = const VpnLiveStats();
  bool _killSwitchEnabled = true;
  bool _usingNativeEngine = false;
  String? _errorMessage;
  String _generatedConfig = '';
  DateTime? _lastSyncAt;
  bool _isSyncing = false;

  Timer? _statsTimer;
  Timer? _syncTimer;

  VpnEngineService(this._supabaseService);

  ClientSession? get session => _session;
  VpnServer? get selectedServer => _selectedServer;
  VpnTunnelStatus get status => _status;
  VpnLiveStats get stats => _stats;
  bool get killSwitchEnabled => _killSwitchEnabled;
  bool get usingNativeEngine => _usingNativeEngine;
  String? get errorMessage => _errorMessage;
  String get generatedConfig => _generatedConfig;
  DateTime? get lastSyncAt => _lastSyncAt;
  bool get isSyncing => _isSyncing;

  bool get isConnected => _status == VpnTunnelStatus.connected;
  bool get isBusy =>
      _status == VpnTunnelStatus.connecting ||
      _status == VpnTunnelStatus.disconnecting;

  void setSession(ClientSession? newSession) {
    _session = newSession;
    if (newSession != null && newSession.servers.isNotEmpty) {
      if (_selectedServer == null ||
          !newSession.servers.any((s) => s.id == _selectedServer!.id)) {
        _selectedServer = newSession.servers.first;
      }
      _generatedConfig = generateServerConfig(_selectedServer!);
    } else {
      _selectedServer = null;
      _generatedConfig = '';
    }
    notifyListeners();
  }

  void selectServer(VpnServer server) {
    _selectedServer = server;
    _generatedConfig = generateServerConfig(server);
    _errorMessage = null;
    notifyListeners();
  }

  void toggleKillSwitch(bool enabled) {
    _killSwitchEnabled = enabled;
    notifyListeners();
  }

  // ==========================================================
  //   GÉNÉRATION DE LA CONFIGURATION SELON LE TYPE
  // ==========================================================
  String generateServerConfig(VpnServer server) {
    final typeUpper = server.type.toUpperCase();

    // 1. V2RAY / XRAY
    if (typeUpper.contains('V2RAY') || typeUpper.contains('XRAY')) {
      return _buildV2RayConfig(server);
    }

    // 2. SLOWDNS
    if (typeUpper.contains('SLOWDNS')) {
      return _buildSlowDnsConfig(server);
    }

    // 3. HYSTERIA
    if (typeUpper.contains('HYSTERIA')) {
      return _buildHysteriaConfig(server);
    }

    // 4. SSH + PAYLOAD + WS (par défaut)
    return _buildSshPayloadConfig(server);
  }

  // ==========================================================
  //   SSH + PAYLOAD + WS
  // ==========================================================
  String _buildSshPayloadConfig(VpnServer server) {
    String payload = server.payload;

    if (payload.isEmpty) {
      payload = _getDefaultPayload();
    }

    final config = {
      'host': server.serverIp,
      'port': int.tryParse(server.serverPort) ?? 80,
      'username': server.serverUser,
      'password': server.serverPass,
      'payload': payload,
    };

    return const JsonEncoder.withIndent('  ').convert(config);
  }

  String _getDefaultPayload() {
    return 'GET / HTTP/1.1[crlf]FoxNews.com;www.epicgames.com;us.shop.battle.net;unity3d.com;www.icloud.com;www.bing.com;www.samsung.com;store.nintendo.com.br;www.garena.com;n41-06-05.opera-mini.net[crlf]Host: m.batch.com[crlf][crlf]X / HTTP/1.1[crlf]FoxNews.com;www.epicgames.com;us.shop.battle.net;unity3d.com;www.icloud.com;www.bing.com;www.samsung.com;store.nintendo.com.br;www.garena.com;n41-06-05.opera-mini.net[crlf]Host: [host][crlf][crlf]GET /ermano HTTP/1.1[crlf]Host: d1ojnuo5c1whd1.cloudfront.net[crlf]Backend: crashlyticsreports-pa.googleapis.com[crlf]Upgrade: websocket[crlf]Connection: Upgrade[crlf]User-agent:[ua][crlf][crlf]';
  }

  // ==========================================================
  //   V2RAY (Config complète)
  // ==========================================================
  String _buildV2RayConfig(VpnServer server) {
    if (server.v2rayJson.trim().isNotEmpty) {
      try {
        final parsed = jsonDecode(server.v2rayJson);
        return const JsonEncoder.withIndent('  ').convert(parsed);
      } catch (_) {}
    }

    final v2rayMap = {
      'dns': {
        'servers': [
          'https://1.1.1.1/dns-query',
          'https://dns.google/dns-query',
        ]
      },
      'inbounds': [
        {
          'listen': '0.0.0.0',
          'port': '1080',
          'protocol': 'dokodemo-door',
          'settings': {'network': 'tcp,udp', 'followRedirect': true},
          'tag': 'tun-inbound'
        },
        {
          'listen': '127.0.0.1',
          'port': '10808',
          'protocol': 'socks',
          'settings': {'auth': 'noauth', 'udp': true},
          'tag': 'socks-inbound'
        }
      ],
      'log': {'loglevel': 'warning'},
      'outbounds': [
        {
          'mux': {'enabled': false},
          'protocol': 'trojan',
          'settings': {
            'servers': [
              {
                'address': server.serverIp,
                'password': server.serverPass,
                'port': int.tryParse(server.serverPort) ?? 8443
              }
            ]
          },
          'streamSettings': {
            'network': 'ws',
            'security': 'tls',
            'tlsSettings': {
              'allowInsecure': true,
              'alpn': ['http/1.1'],
              'serverName':
                  server.sni.isNotEmpty ? server.sni : server.serverIp
            },
            'wsSettings': {
              'headers': {
                'Host':
                    server.wsHost.isNotEmpty ? server.wsHost : server.sni
              },
              'path': server.wsPath.isNotEmpty ? server.wsPath : '/'
            }
          },
          'tag': 'Trojan_Main'
        },
        {'protocol': 'freedom', 'tag': 'direct'},
        {'protocol': 'blackhole', 'tag': 'block'}
      ],
      'policy': {
        'levels': {
          '0': {
            'bufferSize': 10240,
            'connIdle': 300,
            'downlinkOnly': 5,
            'handshake': 4,
            'uplinkOnly': 2
          }
        },
        'system': {
          'statsInboundDownlink': false,
          'statsInboundUplink': false,
          'statsOutboundDownlink': false,
          'statsOutboundUplink': false
        }
      },
      'routing': {
        'domainStrategy': 'IPIfNonMatch',
        'rules': [
          {'outboundTag': 'direct', 'protocol': ['dns'], 'type': 'field'},
          {
            'inboundTag': ['tun-inbound', 'socks-inbound'],
            'outboundTag': 'Trojan_Main',
            'type': 'field'
          }
        ]
      }
    };

    return const JsonEncoder.withIndent('  ').convert(v2rayMap);
  }

  // ==========================================================
  //   SLOWDNS
  // ==========================================================
  String _buildSlowDnsConfig(VpnServer server) {
    return [
      '# TCHIROMA SlowDNS Config',
      'server_name=${server.nom}',
      'dns_nameserver=${server.slowDns.isNotEmpty ? server.slowDns : "ns1.tchiroma.net"}',
      'tunnel_host=${server.serverIp}',
      'tunnel_port=${server.serverPort}',
      'ssh_user=${server.serverUser}',
      'ssh_pass=${server.serverPass}',
      'mtu=1280',
    ].join('\n');
  }

  // ==========================================================
  //   HYSTERIA
  // ==========================================================
  String _buildHysteriaConfig(VpnServer server) {
    final hysteriaMap = {
      'server': '${server.serverIp}:${server.serverPort}',
      'auth': server.serverUser,
      'tls': {
        'sni': server.sni.isNotEmpty ? server.sni : 'bing.com',
        'insecure': true,
      },
      'bandwidth': {'up': '50 mbps', 'down': '150 mbps'},
      'socks5': {'listen': '127.0.0.1:10808'},
    };
    return const JsonEncoder.withIndent('  ').convert(hysteriaMap);
  }

  // ==========================================================
  //   CONNEXION
  // ==========================================================
  Future<void> connect() async {
    final activeSession = _session;
    final server = _selectedServer;
    if (activeSession == null || server == null) {
      _errorMessage = 'Aucun serveur sélectionné.';
      _status = VpnTunnelStatus.error;
      notifyListeners();
      return;
    }

    _errorMessage = null;
    _status = VpnTunnelStatus.connecting;
    notifyListeners();

    try {
      final refreshed = await _supabaseService.refreshSession(activeSession);
      _session = refreshed;

      if (refreshed.device.bloque) {
        _status = VpnTunnelStatus.error;
        _errorMessage =
            'Connexion refusée : appareil bloqué par l\'administrateur.';
        notifyListeners();
        return;
      }

      if (refreshed.code.isExpired || !refreshed.code.actif) {
        _status = VpnTunnelStatus.error;
        _errorMessage = 'Votre abonnement est expiré ou désactivé.';
        notifyListeners();
        return;
      }

      if (refreshed.code.isPaused) {
        _status = VpnTunnelStatus.error;
        _errorMessage = 'Votre compte est en pause. Contactez le support.';
        notifyListeners();
        return;
      }

      final quota = refreshed.code.quotaForServer(server.id);
      if (quota != null &&
          quota.quotaGo > 0 &&
          refreshed.device.dataUsedGb >= quota.quotaGo) {
        _status = VpnTunnelStatus.error;
        _errorMessage =
            'Quota de données dépassé (${refreshed.device.dataUsedGb.toStringAsFixed(2)} / ${quota.quotaGo.toStringAsFixed(1)} Go).';
        notifyListeners();
        return;
      }

      _generatedConfig = generateServerConfig(server);

      // Appel au module natif Android
      bool nativeStarted = false;
      try {
        final result = await _nativeChannel.invokeMethod<bool>('startVpn', {
          'serverId': server.id,
          'serverName': server.nom,
          'type': server.type,
          'config': _generatedConfig,
          'killSwitch': _killSwitchEnabled,
        });
        nativeStarted = result == true;
      } on MissingPluginException {
        nativeStarted = false;
      } catch (_) {
        nativeStarted = false;
      }

      _usingNativeEngine = nativeStarted;
      await Future<void>.delayed(const Duration(milliseconds: 850));

      _status = VpnTunnelStatus.connected;
      _stats = const VpnLiveStats(
        pingMs: 38,
        downloadKbps: 1420,
        uploadKbps: 310,
      );
      _startTimers();
      await syncNow();
      notifyListeners();
    } catch (e) {
      _status = VpnTunnelStatus.error;
      _errorMessage = e.toString();
      notifyListeners();
    }
  }

  void _startTimers() {
    _statsTimer?.cancel();
    _syncTimer?.cancel();

    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_status != VpnTunnelStatus.connected) return;

      final downKbps = 650 + _random.nextDouble() * 3400;
      final upKbps = 120 + _random.nextDouble() * 820;
      final ping = 26 + _random.nextInt(42);
      final deltaBytes = ((downKbps + upKbps) * 1024 / 8).round();

      _stats = VpnLiveStats(
        pingMs: ping,
        downloadKbps: downKbps,
        uploadKbps: upKbps,
        sessionBytes: _stats.sessionBytes + deltaBytes,
        duration: _stats.duration + const Duration(seconds: 1),
      );

      final currentSession = _session;
      if (currentSession != null) {
        final addedGb = deltaBytes / (1024 * 1024 * 1024);
        final nextGb = currentSession.device.dataUsedGb + addedGb;
        _session = currentSession.copyWith(
          device: currentSession.device.copyWith(dataUsedGb: nextGb),
        );

        final quota = _selectedServer != null
            ? currentSession.code.quotaForServer(_selectedServer!.id)
            : null;
        if (quota != null && quota.quotaGo > 0 && nextGb >= quota.quotaGo) {
          _handleForcedTermination(
            'Quota data atteint (${quota.quotaGo.toStringAsFixed(1)} Go). Tunnel fermé.',
          );
          return;
        }
      }

      notifyListeners();
    });

    _syncTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      syncNow();
    });
  }

  Future<void> syncNow() async {
    final currentSession = _session;
    if (currentSession == null || _isSyncing) return;

    _isSyncing = true;
    notifyListeners();

    try {
      final updatedDevice = await _supabaseService.syncDeviceUsage(
        session: currentSession,
        dataUsedGb: currentSession.device.dataUsedGb,
        serverId: _selectedServer?.id,
      );
      _session = currentSession.copyWith(device: updatedDevice);
      _lastSyncAt = DateTime.now();

      if (updatedDevice.bloque && _status == VpnTunnelStatus.connected) {
        await _handleForcedTermination(
          'Appareil bloqué par le panel d\'administration.',
        );
      }
    } catch (_) {
      // Silencieux
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    if (_status == VpnTunnelStatus.disconnected) return;
    _status = VpnTunnelStatus.disconnecting;
    notifyListeners();

    _statsTimer?.cancel();
    _syncTimer?.cancel();

    try {
      await _nativeChannel.invokeMethod<void>('stopVpn');
    } catch (_) {}

    await syncNow();

    _status = VpnTunnelStatus.disconnected;
    _stats = const VpnLiveStats();
    _errorMessage = null;
    notifyListeners();
  }

  Future<void> _handleForcedTermination(String reason) async {
    _statsTimer?.cancel();
    _syncTimer?.cancel();
    try {
      await _nativeChannel.invokeMethod<void>('stopVpn');
    } catch (_) {}

    _status = _killSwitchEnabled
        ? VpnTunnelStatus.killSwitchTriggered
        : VpnTunnelStatus.disconnected;
    _errorMessage = reason;
    _stats = const VpnLiveStats();
    notifyListeners();
  }

  void resetKillSwitch() {
    if (_status == VpnTunnelStatus.killSwitchTriggered ||
        _status == VpnTunnelStatus.error) {
      _status = VpnTunnelStatus.disconnected;
      _errorMessage = null;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _statsTimer?.cancel();
    _syncTimer?.cancel();
    super.dispose();
  }
}
