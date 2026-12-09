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
