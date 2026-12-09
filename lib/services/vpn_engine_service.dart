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

  // Consommation (Go) pas encore envoyée au panel.
  double _pendingGb = 0;
  SyncStatus _syncStatus = SyncStatus.ok;
  String? _accessMessage;
  String? _revokedMessage;
  String? _syncError;

  Timer? _statsTimer;
  Timer? _pollTimer;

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
  SyncStatus get syncStatus => _syncStatus;

  /// Message affiché quand le panel a suspendu l'accès (bloqué, expiré...).
  String? get accessMessage => _accessMessage;

  /// Dernière erreur réseau de synchronisation (null si tout va bien).
  String? get syncError => _syncError;

  bool get isConnected => _status == VpnTunnelStatus.connected;
  bool get isBusy =>
      _status == VpnTunnelStatus.connecting ||
      _status == VpnTunnelStatus.disconnecting;

  /// Retourne (une seule fois) le message d'un accès retiré par le panel.
  String? takeRevokedMessage() {
    final m = _revokedMessage;
    _revokedMessage = null;
    return m;
  }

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

    if (newSession == null) {
      _pollTimer?.cancel();
      _pollTimer = null;
      _accessMessage = null;
      _syncStatus = SyncStatus.ok;
      _pendingGb = 0;
    } else {
      _pollTimer ??= Timer.periodic(const Duration(seconds: 45), (_) {
        syncNow();
      });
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

  // ---------------------------------------------------------------------
  // Génération des configurations (selon les types du panel)
  // ---------------------------------------------------------------------

  String generateServerConfig(VpnServer server) {
    switch (server.protocol) {
      case 'v2ray':
        return _v2rayConfig(server);
      case 'slowdns':
        return _slowDnsConfig(server);
      case 'hysteria':
        return _hysteriaConfig(server);
      case 'udp':
        return _udpConfig(server);
    }
    return _sshProfile(server);
  }

  String _v2rayConfig(VpnServer server) {
    if (server.v2rayJson.trim().isNotEmpty) {
      try {
        final parsed = jsonDecode(server.v2rayJson);
        return const JsonEncoder.withIndent('  ').convert(parsed);
      } catch (_) {
        return server.v2rayJson;
      }
    }
    final v2rayMap = {
      'inbounds': [
        {
          'port': 10808,
          'protocol': 'socks',
          'settings': {'auth': 'noauth', 'udp': true},
        },
      ],
      'outbounds': [
        {
          'protocol': 'vless',
          'settings': {
            'vnext': [
              {
                'address': server.serverIp,
                'port': int.tryParse(server.serverPort) ?? 443,
                'users': [
                  {
                    'id': server.serverUser.isNotEmpty
                        ? server.serverUser
                        : 'tchiroma-uuid',
                    'encryption': 'none',
                  },
                ],
              },
            ],
          },
          'streamSettings': {
            'network': 'ws',
            'security': 'tls',
            'tlsSettings': {
              'serverName': server.sni.isNotEmpty ? server.sni : server.wsHost,
            },
            'wsSettings': {
              'path': server.wsPath,
              'headers': {
                'Host':
                    server.wsHost.isNotEmpty ? server.wsHost : server.serverIp,
              },
            },
          },
        },
      ],
    };
    return const JsonEncoder.withIndent('  ').convert(v2rayMap);
  }

  String _slowDnsConfig(VpnServer server) {
    final ns = server.nameServer.isNotEmpty
        ? server.nameServer
        : 'ns1.tchiroma.net';
    return [
      '# TCHIROMA SlowDNS Config',
      'server_name=${server.nom}',
      'dns_nameserver=$ns',
      if (server.slowChave.isNotEmpty) 'public_key=${server.slowChave}',
      'tunnel_host=${server.serverIp}',
      'tunnel_port=${server.serverPort}',
      'ssh_user=${server.serverUser}',
      'ssh_pass=${server.serverPass}',
      'mtu=1280',
    ].join('\n');
  }

  String _hysteriaConfig(VpnServer server) {
    final Map<String, dynamic> hysteriaMap = {
      'server': server.hysteriaServer.isNotEmpty
          ? server.hysteriaServer
          : '${server.serverIp}:${server.serverPort}',
      'auth':
          server.hysteriaAuth.isNotEmpty ? server.hysteriaAuth : server.serverUser,
      'tls': {
        'sni': server.hysteriaSni.isNotEmpty ? server.hysteriaSni : 'bing.com',
        'insecure': true,
      },
      'bandwidth': {'up': '50 mbps', 'down': '150 mbps'},
      'socks5': {'listen': '127.0.0.1:10808'},
      if (server.hysteriaReceiveWindow.isNotEmpty)
        'receiveWindow': server.hysteriaReceiveWindow,
    };
    return const JsonEncoder.withIndent('  ').convert(hysteriaMap);
  }

  String _udpConfig(VpnServer server) {
    return [
      '# TCHIROMA UDP Profile',
      'profile_name=${server.nom}',
      'server=${server.udpServer.isNotEmpty ? server.udpServer : '${server.serverIp}:${server.serverPort}'}',
      if (server.udpAuth.isNotEmpty) 'auth=${server.udpAuth}',
      if (server.udpObfs.isNotEmpty) 'obfs=${server.udpObfs}',
      if (server.udpBuffer.isNotEmpty) 'buffer=${server.udpBuffer}',
      if (server.udpDown.isNotEmpty) 'down=${server.udpDown}',
      if (server.udpUp.isNotEmpty) 'up=${server.udpUp}',
    ].join('\n');
  }

  String _sshProfile(VpnServer server) {
    final p = server.protocol;
    final isWs = p == 'websocket';
    final isRt = p == 'request';

    final host = isWs
        ? (server.wsHost.isNotEmpty ? server.wsHost : server.serverIp)
        : isRt
            ? (server.rtHost.isNotEmpty ? server.rtHost : server.serverIp)
            : server.serverIp;

    String rawPayload;
    if (isWs) {
      rawPayload =
          server.wsPayload.isNotEmpty ? server.wsPayload : server.payload;
      if (rawPayload.isEmpty) {
        rawPayload =
            'GET / HTTP/1.1[crlf]Host: [host][crlf]Upgrade: websocket[crlf][crlf]';
      }
    } else if (isRt) {
      rawPayload =
          server.rtPayload.isNotEmpty ? server.rtPayload : server.payload;
    } else {
      rawPayload = server.payload;
    }

    final resolvedPayload = rawPayload
        .replaceAll('[host]', host)
        .replaceAll('[sni]', server.sni)
        .replaceAll('[crlf]', r'\r\n');

    return [
      '# TCHIROMA ${server.typeLabel} Profile',
      'profile_name=${server.nom}',
      'server_ip=${server.serverIp}',
      'ssh_port=${server.serverPort}',
      if (p == 'ssh_ssl' || p == 'ssh_ssl_payload')
        'ssl_port=${server.sslPort}',
      if (server.sni.isNotEmpty) 'sni=${server.sni}',
      if (p == 'ssh_proxy' && server.proxyIp.isNotEmpty)
        'proxy=${server.proxyIp}:${server.proxyPort}',
      if (isWs) 'ws_host=$host',
      if (isWs) 'ws_port=${server.wsPort}',
      if (isWs) 'ws_path=${server.wsPath}',
      if (isWs && server.wsBackend.isNotEmpty)
        'ws_backend=${server.wsBackend}',
      if (isWs && server.wsExtraHeaders.isNotEmpty)
        'ws_headers=${server.wsExtraHeaders}',
      if (isRt) 'request_host=$host:${server.rtPort}',
      'username=${server.serverUser}',
      if (resolvedPayload.isNotEmpty) 'payload=$resolvedPayload',
    ].join('\n');
  }

  // ---------------------------------------------------------------------
  // Synchronisation avec le panel
  // ---------------------------------------------------------------------

  /// Interroge Supabase et applique la réponse. Retourne true si l'accès
  /// est valide. Lève une exception en cas d'erreur réseau.
  Future<bool> _refreshAccess({double delta = 0}) async {
    final s = _session;
    if (s == null) return false;

    final result = await _supabaseService.syncSession(
      s,
      deltaGb: delta,
      serverId: _selectedServer?.id,
    );
    if (_session == null) return false; // déconnecté pendant l'attente

    _lastSyncAt = DateTime.now();
    await _applySync(result);
    return result.isOk;
  }

  Future<void> _applySync(SyncResult result) async {
    _syncStatus = result.status;

    if (result.isRevoked) {
      await _revoke(result.message);
      return;
    }

    final previousId = _selectedServer?.id;
    final fresh = result.session;
    if (fresh != null) {
      _session = fresh;
      if (fresh.servers.isNotEmpty) {
        _selectedServer = fresh.servers.firstWhere(
          (s) => s.id == previousId,
          orElse: () => fresh.servers.first,
        );
        _generatedConfig = generateServerConfig(_selectedServer!);
      } else {
        _selectedServer = null;
        _generatedConfig = '';
      }
    }

    if (result.isOk) {
      _accessMessage = null;
      if (_status == VpnTunnelStatus.connected &&
          previousId != null &&
          _selectedServer?.id != previousId) {
        await _handleForcedTermination(
          'Ce serveur n\'est plus disponible pour votre compte.',
        );
        return;
      }
    } else {
      _accessMessage = result.message;
      if (_status == VpnTunnelStatus.connected) {
        await _handleForcedTermination(result.message);
        return;
      }
    }
    notifyListeners();
  }

  /// Accès retiré (code supprimé, réinitialisé, appareil supprimé) :
  /// on coupe tout et on retourne à l'écran d'activation.
  Future<void> _revoke(String message) async {
    _statsTimer?.cancel();
    _pollTimer?.cancel();
    _pollTimer = null;
    try {
      await _nativeChannel.invokeMethod<void>('stopVpn');
    } catch (_) {}
    await _supabaseService.clearSession();

    _session = null;
    _selectedServer = null;
    _generatedConfig = '';
    _status = VpnTunnelStatus.disconnected;
    _stats = const VpnLiveStats();
    _errorMessage = null;
    _accessMessage = null;
    _pendingGb = 0;
    _revokedMessage = message;
    notifyListeners();
  }

  Future<void> syncNow() async {
    if (_session == null || _isSyncing) return;

    _isSyncing = true;
    _syncError = null;
    notifyListeners();

    final delta = _pendingGb;
    try {
      await _refreshAccess(delta: delta);
      final left = _pendingGb - delta;
      _pendingGb = left < 0 ? 0.0 : left;
    } on SupabaseException catch (e) {
      _syncError = e.message; // hors ligne : on réessaiera à la prochaine synchro
    } catch (e) {
      _syncError = e.toString();
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------
  // Connexion
  // ---------------------------------------------------------------------

  Future<void> connect() async {
    if (_session == null || _selectedServer == null) {
      _errorMessage = 'Aucun serveur sélectionné.';
      _status = VpnTunnelStatus.error;
      notifyListeners();
      return;
    }

    _errorMessage = null;
    _status = VpnTunnelStatus.connecting;
    notifyListeners();

    try {
      // Vérification fraîche auprès du panel avant d'ouvrir le tunnel
      final ok = await _refreshAccess();
      if (_session == null) return; // accès retiré : retour à l'activation

      if (!ok) {
        _status = VpnTunnelStatus.error;
        _errorMessage = _accessMessage ?? 'Accès refusé.';
        notifyListeners();
        return;
      }

      final server = _selectedServer;
      if (server == null) {
        _status = VpnTunnelStatus.error;
        _errorMessage = 'Ce serveur n\'est plus disponible pour votre compte.';
        notifyListeners();
        return;
      }

      _generatedConfig = generateServerConfig(server);

      // Tentative d'appel au module VPN natif (Android VpnService)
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
        _pendingGb += addedGb;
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
  }

  Future<void> disconnect() async {
    if (_status == VpnTunnelStatus.disconnected) return;
    _status = VpnTunnelStatus.disconnecting;
    notifyListeners();

    _statsTimer?.cancel();

    try {
      await _nativeChannel.invokeMethod<void>('stopVpn');
    } catch (_) {}

    await syncNow();

    if (_session != null) {
      _status = VpnTunnelStatus.disconnected;
      _stats = const VpnLiveStats();
      _errorMessage = null;
      notifyListeners();
    }
  }

  Future<void> simulateTunnelDrop() async {
    _statsTimer?.cancel();

    try {
      await _nativeChannel.invokeMethod<void>('stopVpn');
    } catch (_) {}

    if (_killSwitchEnabled) {
      _status = VpnTunnelStatus.killSwitchTriggered;
      _errorMessage =
          'Coupure détectée : Kill Switch activé, trafic bloqué pour éviter toute fuite IP.';
    } else {
      _status = VpnTunnelStatus.error;
      _errorMessage = 'Tunnel VPN interrompu de manière inattendue.';
    }
    _stats = const VpnLiveStats();
    notifyListeners();
  }

  Future<void> _handleForcedTermination(String reason) async {
    _statsTimer?.cancel();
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
    _pollTimer?.cancel();
    super.dispose();
  }
}
