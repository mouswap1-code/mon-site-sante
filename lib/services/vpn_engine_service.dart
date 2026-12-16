import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/vpn_models.dart';
import 'security_service.dart';
import 'singbox_config.dart';
import 'supabase_service.dart';
import 'trusted_clock.dart';

class VpnEngineService extends ChangeNotifier {
  static const MethodChannel _nativeChannel = MethodChannel(
    'com.tchiroma.vpn/engine',
  );

  final SupabaseService _supabaseService;

  /// Protections anti-triche / anti-extraction (niveau réglé depuis le panel).
  final SecurityService security = SecurityService();

  int _lastTx = 0;
  int _lastRx = 0;
  bool _polling = false;

  ClientSession? _session;
  VpnServer? _selectedServer;
  VpnTunnelStatus _status = VpnTunnelStatus.disconnected;
  VpnLiveStats _stats = const VpnLiveStats();
  bool _killSwitchEnabled = false;
  bool _usingNativeEngine = false;
  String? _errorMessage;
  String _generatedConfig = '';
  DateTime? _lastSyncAt;
  bool _isSyncing = false;

  // Consommation (Go) pas encore envoyée au panel.
  // (par serveur : la conso de chaque serveur est décomptée séparément)
  final Map<String, double> _pendingGb = {};
  String? _activeServerId; // serveur du tunnel en cours
  SyncStatus _syncStatus = SyncStatus.ok;
  String? _accessMessage;
  String? _revokedMessage;
  String? _syncError;
  String? _crashReport;
  bool _crashChecked = false;

  Timer? _statsTimer;
  Timer? _pollTimer;
  Timer? _secTimer; // contrôle de sécurité toutes les 30 s pendant la connexion

  // Coupure du réseau mobile : le moteur se reconnecte tout seul au serveur.
  bool _reconnecting = false;
  bool get isReconnecting => _reconnecting;
  int _idleTicks = 0;
  int _deadTicks = 0;
  final List<int> _autoRetries = []; // reconnexions automatiques récentes (ms)
  bool _userStopped = false;

  // ---- Forfait gratuit : compteur du jour qui ne peut JAMAIS baisser ----
  // (gardé sur le téléphone, indépendant de la session sauvegardée)
  static const String _prefMeter = 'kamer_free_meter';
  String? _meterDay; // heure de renouvellement (UTC) du jour compté
  double _meterMb = 0;
  bool _probeAllowed = false; // heure inconnue : une connexion de vérification est permise
  bool _probing = false; // connexion de vérification en cours
  int? _probeBlockedUntil; // chronomètre Android (ms)

  VpnEngineService(this._supabaseService) {
    // Quand le VPN est actif, les requêtes vers le panel passent par le tunnel.
    _supabaseService.tunnelActive = () => _status == VpnTunnelStatus.connected;
  }

  // ---- Conso pas encore envoyée : ajoutée à l'affichage et gardée sur le téléphone ----
  static const String _prefPending = 'kamer_pending_gb';
  int _ticksSinceSave = 0;

  // Tunnel en cours (démarré par le service VPN, qui survit à la fermeture de l'appli)
  int _tunnelStartedAt = 0;
  static const String _prefCounted = 'kamer_counted_bytes';

  Future<void> _saveCounted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefCounted,
        jsonEncode({'startedAt': _tunnelStartedAt, 'tx': _lastTx, 'rx': _lastRx}),
      );
    } catch (_) {}
  }

  /// À l'ouverture de l'appli : si le VPN tourne encore (appli fermée puis
  /// rouverte), on le retrouve, et on compte la conso faite pendant la fermeture.
  Future<void> _attachToRunningTunnel() async {
    try {
      final m = await _nativeChannel.invokeMapMethod<String, dynamic>('getStats');
      final s = _session;
      if (m == null || s == null || _status == VpnTunnelStatus.connected) return;

      final startedAt = (m['startedAt'] as num?)?.toInt() ?? 0;
      final tx = (m['tx'] as num?)?.toInt() ?? 0;
      final rx = (m['rx'] as num?)?.toInt() ?? 0;
      final sid = m['serverId']?.toString();

      // Octets déjà comptés pour ce tunnel avant la fermeture de l'appli
      var countedTx = 0, countedRx = 0;
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(_prefCounted);
        if (raw != null) {
          final c = jsonDecode(raw) as Map;
          if ((c['startedAt'] as num?)?.toInt() == startedAt) {
            countedTx = (c['tx'] as num?)?.toInt() ?? 0;
            countedRx = (c['rx'] as num?)?.toInt() ?? 0;
          }
        }
      } catch (_) {}

      if (sid != null && startedAt > 0) {
        final missed = ((tx - countedTx).clamp(0, 1 << 50) + (rx - countedRx).clamp(0, 1 << 50)) /
            (1024 * 1024 * 1024);
        if (missed > 0) {
          _pendingGb[sid] = (_pendingGb[sid] ?? 0) + missed;
          final usage = Map<String, double>.from(s.device.serverUsage);
          usage[sid] = (usage[sid] ?? 0) + missed;
          _session = s.copyWith(
            device: s.device.copyWith(dataUsedGb: s.device.dataUsedGb + missed, serverUsage: usage),
          );
          _savePending();
        }
      }
      _tunnelStartedAt = startedAt;
      _lastTx = tx;
      _lastRx = rx;
      _saveCounted();

      if (m['phase'] == 'running') {
        if (sid != null) {
          for (final x in _session!.servers) {
            if (x.id == sid) _selectedServer = x;
          }
        }
        _activeServerId = sid ?? _selectedServer?.id;
        _usingNativeEngine = true;
        _status = VpnTunnelStatus.connected;
        _startTimers();
      }
      notifyListeners();
    } catch (_) {}
  }

  ClientSession _withPending(ClientSession s) {
    final pending = Map<String, double>.from(_pendingGb)..removeWhere((_, v) => v <= 0);
    if (pending.isEmpty) return s;
    final usage = Map<String, double>.from(s.device.serverUsage);
    var total = s.device.dataUsedGb;
    pending.forEach((k, v) {
      usage[k] = (usage[k] ?? 0) + v;
      total += v;
    });
    return s.copyWith(device: s.device.copyWith(dataUsedGb: total, serverUsage: usage));
  }

  /// À appeler au démarrage : horloge fiable + compteur gratuit du jour.
  Future<void> loadFreeMeter() async {
    await TrustedClock.instance.init();
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefMeter);
      if (raw != null) {
        final m = jsonDecode(raw) as Map;
        _meterDay = m['day'] as String?;
        _meterMb = double.tryParse('${m['mb']}') ?? 0;
      }
    } catch (_) {}
  }

  Future<void> _saveMeter() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefMeter, jsonEncode({'day': _meterDay, 'mb': _meterMb}));
    } catch (_) {}
  }

  bool _hasFree(ClientSession s) => s.code.isFree || s.servers.any((x) => x.isFreeServer);
  bool _isFreeSid(ClientSession s, String sid) => s.code.isFree || s.isFreeExtra(sid);
  double _freeUsedMb(ClientSession s) =>
      s.code.isFree ? s.device.dataUsedGb * 1024 : s.freeExtraUsedGo * 1024;

  ClientSession _withFreeUsed(ClientSession s, DateTime at, double usedMb) {
    if (s.code.isFree) {
      return s.copyWith(
        code: s.code.withFreeResetsAt(at),
        device: s.device.copyWith(dataUsedGb: usedMb / 1024),
      );
    }
    // conso gratuite locale pas encore envoyée (comptée sur les serveurs « free-… »)
    final localMb = (s.freeExtraUsedGo - s.code.freeUsedMb / 1024) * 1024;
    final base = usedMb - localMb;
    return s.copyWith(code: s.code.withFreeResetsAt(at, usedMb: base < 0 ? 0 : base));
  }

  /// Le compteur gratuit du jour ne redescend jamais : fermer/rouvrir l'appli,
  /// réactiver le gratuit ou recharger une vieille session ne le remet pas à 0.
  /// Seul un vrai nouveau jour (heure fiable ou panel) le remet à zéro.
  ClientSession _applyMeter(ClientSession s) {
    final at = s.code.freeResetsAt;
    if (!_hasFree(s) || at == null) return s;
    final day = at.toUtc().toIso8601String();
    final used = _freeUsedMb(s);
    if (_meterDay != day) {
      final meterAt = _meterDay == null ? null : DateTime.tryParse(_meterDay!);
      if (meterAt != null && meterAt.isAfter(at)) {
        // session plus ancienne que le compteur : on garde le jour du compteur
        return _withFreeUsed(s, meterAt, _meterMb);
      }
      _meterDay = day;
      _meterMb = used;
      _saveMeter();
      return s;
    }
    if (used >= _meterMb) {
      if (used > _meterMb + 0.01) {
        _meterMb = used;
        _saveMeter();
      }
      return s;
    }
    return _withFreeUsed(s, at, _meterMb);
  }

  /// Limite du tunnel en cours mise à jour avec le chiffre confirmé par le panel.
  Future<void> _pushRemaining(ServerQuotaState q) async {
    if (!q.isFree) return;
    try {
      await _nativeChannel.invokeMethod<bool>('setRemaining', {
        'remaining': (q.remainingGo * 1024 * 1024 * 1024).round(),
      });
    } catch (_) {}
  }

  Future<void> _savePending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final codeId = _session?.code.id;
      if (codeId == null || _pendingGb.isEmpty) {
        await prefs.remove(_prefPending);
      } else {
        await prefs.setString(_prefPending, jsonEncode({'code': codeId, 'pending': _pendingGb}));
      }
    } catch (_) {}
  }

  Future<void> _loadPending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefPending);
      final s = _session;
      if (raw == null || s == null) return;
      final m = jsonDecode(raw) as Map;
      if (m['code']?.toString() != s.code.id.toString()) return;
      (m['pending'] as Map).forEach((k, v) {
        final d = double.tryParse(v.toString()) ?? 0;
        if (d > 0) _pendingGb[k.toString()] = (_pendingGb[k.toString()] ?? 0) + d;
      });
      _session = _applyMeter(_withPending(s));
      notifyListeners();
    } catch (_) {}
  }

  ClientSession? get session => _session;
  VpnServer? get selectedServer => _selectedServer;
  VpnTunnelStatus get status => _status;
  VpnLiveStats get stats => _stats;
  bool get killSwitchEnabled => _killSwitchEnabled;
  bool get usingNativeEngine => _usingNativeEngine;
  String? get errorMessage => _errorMessage ?? _crashReport;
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
    // Nouveau code : la conso en attente de l'ancien code ne doit pas lui être comptée.
    final firstLoad = _session == null && newSession != null;
    if (newSession == null || (_session != null && _session!.code.id != newSession.code.id)) {
      _pendingGb.clear();
      _activeServerId = null;
      _savePending();
    }
    _session = newSession == null ? null : _applyMeter(newSession);
    if (firstLoad) _loadPending();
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
      _pendingGb.clear();
    } else {
      _pollTimer ??= Timer.periodic(const Duration(seconds: 45), (_) {
        syncNow();
      });
      if (!_crashChecked) {
        _crashChecked = true;
        _checkLastCrash();
        Future<void>.delayed(const Duration(milliseconds: 400), _attachToRunningTunnel);
      }
    }
    notifyListeners();
  }

  /// Affiche la cause du dernier arrêt anormal de l'application (s'il y en a eu).
  Future<void> _checkLastCrash() async {
    try {
      final r = await _nativeChannel.invokeMethod<String>('lastCrash');
      if (r != null && r.trim().isNotEmpty) {
        final t = r.length > 1500 ? r.substring(0, 1500) : r;
        _crashReport = 'Rapport du dernier arrêt (envoyez une capture) :\n$t';
        notifyListeners();
      }
    } catch (_) {}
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
      case 'singbox':
        try {
          return const JsonEncoder.withIndent('  ').convert(SingBoxConfig.outboundFor(server));
        } catch (e) {
          return '# sing-box : $e';
        }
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
  Future<bool> _refreshAccess({double delta = 0, String? serverId}) async {
    final s = _session;
    if (s == null) return false;
    if (s.pendingActivation) return _confirmOfflineActivation(s);

    final result = await _supabaseService.syncSession(
      s,
      deltaGb: delta,
      serverId: serverId ?? _activeServerId ?? _selectedServer?.id,
    );
    if (_session == null) return false; // déconnecté pendant l'attente

    _lastSyncAt = DateTime.now();
    await _applySync(result);
    return result.isOk;
  }

  /// Code activé hors ligne : on l'enregistre maintenant auprès du panel
  /// (liaison à cet appareil). Erreur réseau = on réessaiera plus tard.
  Future<bool> _confirmOfflineActivation(ClientSession s) async {
    try {
      final fresh = await _supabaseService.activateCode(s.code.code);
      if (_session == null) return false;
      _lastSyncAt = DateTime.now();
      _syncStatus = SyncStatus.ok;
      _accessMessage = null;
      final previousId = _selectedServer?.id;
      _session = _withPending(fresh);
      if (fresh.servers.isNotEmpty) {
        _selectedServer = fresh.servers.firstWhere(
          (x) => x.id == previousId,
          orElse: () => fresh.servers.first,
        );
        _generatedConfig = generateServerConfig(_selectedServer!);
      }
      notifyListeners();
      return true;
    } on SupabaseException catch (e) {
      if (e.message.startsWith('Impossible de joindre')) rethrow; // hors ligne
      // Refus du panel (code déjà utilisé, supprimé, bloqué...) : accès retiré.
      await _revoke(e.message);
      return false;
    }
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
      _session = _applyMeter(_withPending(fresh));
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

    // Serveur GRATUIT en cours : le panel a le dernier mot sur les Mo du jour.
    final act = _activeServerId;
    if (_status == VpnTunnelStatus.connected && act != null && _session != null &&
        _isFreeSid(_session!, act) && result.status != SyncStatus.blocked) {
      final q = _session!.quotaState(act);
      if (!q.available) {
        if (_probing) _probeBlockedUntil = (TrustedClock.instance.elapsedNow ?? 0) + 10 * 60 * 1000;
        _probing = false;
        await _handleForcedTermination(_quotaCutMessage(q));
        return;
      }
      _probing = false;
      unawaited(_pushRemaining(q));
    }

    if (result.isOk) {
      _accessMessage = null;
      final active = _activeServerId;
      if (_status == VpnTunnelStatus.connected && active != null && _session != null) {
        final q = _session!.quotaState(active);
        if (!q.available) {
          await _handleForcedTermination(
            _quotaCutMessage(q),
          );
          return;
        }
      }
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
      final active = _activeServerId;
      final onFree = active != null && (_session?.isFreeExtra(active) ?? false);
      if (_status == VpnTunnelStatus.connected) {
        if (onFree && result.status != SyncStatus.blocked) {
          // Abonnement expiré/épuisé mais connecté au serveur gratuit : on continue
          // tant qu'il reste des Mo gratuits aujourd'hui.
          final q = _session!.quotaState(active);
          if (!q.available) {
            await _handleForcedTermination(_quotaCutMessage(q));
            return;
          }
        } else {
          await _handleForcedTermination(result.message);
          return;
        }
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
    _pendingGb.clear();
    _revokedMessage = message;
    notifyListeners();
  }

  /// Message quand le quota coupe le tunnel.
  String _quotaCutMessage(ServerQuotaState q) => q.isFree
      ? (q.blockReason ?? 'Forfait gratuit du jour épuisé.')
      : '${q.blockReason} Tunnel fermé. Choisissez un autre serveur.';

  /// Forfait gratuit : au renouvellement, le compteur du jour repart à zéro.
  /// L'heure utilisée est l'heure FIABLE (serveur + chronomètre Android), pas
  /// l'heure du téléphone : changer la date dans les réglages ne sert à rien.
  bool _rollFreeDay() {
    final s = _session;
    if (s == null || !_hasFree(s)) return false;
    final at = s.code.freeResetsAt;
    if (at == null) return false;
    final now = TrustedClock.instance.now();
    if (now == null) {
      // Heure inconnue (téléphone redémarré) : on ne remet rien à zéro ici,
      // mais une connexion de vérification est permise ; le panel tranchera.
      _probeAllowed = DateTime.now().isAfter(at);
      return false;
    }
    _probeAllowed = false;
    if (now.isBefore(at)) return false;
    var next = at;
    while (!now.isBefore(next)) {
      next = next.add(const Duration(days: 1));
    }
    _meterDay = next.toUtc().toIso8601String();
    _meterMb = 0;
    _saveMeter();
    if (s.code.isFree) {
      _pendingGb.clear(); // la conso d'hier ne compte pas pour aujourd'hui
      _session = s.copyWith(
        code: s.code.withFreeResetsAt(next),
        device: s.device.copyWith(dataUsedGb: 0, serverUsage: const {}),
      );
    } else {
      final usage = Map<String, double>.from(s.device.serverUsage);
      for (final x in s.servers) {
        if (s.isFreeExtra(x.id)) {
          usage.remove(x.id);
          _pendingGb.remove(x.id);
        }
      }
      _session = s.copyWith(
        code: s.code.withFreeResetsAt(next, usedMb: 0),
        device: s.device.copyWith(serverUsage: usage),
      );
    }
    if (_syncStatus == SyncStatus.quota) {
      _syncStatus = SyncStatus.ok;
      _accessMessage = null;
    }
    _savePending();
    _supabaseService.saveSession(_session!);
    return true;
  }

  Future<void> syncNow() async {
    if (_session == null || _isSyncing) return;
    _rollFreeDay();

    _isSyncing = true;
    _syncError = null;
    notifyListeners();

    try {
      // Activation hors ligne à confirmer d'abord (sinon la conso ne peut pas être envoyée).
      if (_session?.pendingActivation == true) {
        await _refreshAccess();
        if (_session == null || _session!.pendingActivation) return;
      }
      final pending = Map<String, double>.from(_pendingGb)
        ..removeWhere((_, v) => v <= 0);
      if (pending.isEmpty) {
        await _refreshAccess();
      } else {
        // Une synchro par serveur consommé : chaque quota reçoit sa propre conso.
        for (final e in pending.entries) {
          final left = (_pendingGb[e.key] ?? 0) - e.value;
          if (left <= 1e-9) {
            _pendingGb.remove(e.key);
          } else {
            _pendingGb[e.key] = left;
          }
          try {
            await _refreshAccess(delta: e.value, serverId: e.key);
          } catch (_) {
            _pendingGb[e.key] = (_pendingGb[e.key] ?? 0) + e.value; // pas envoyé : on le garde
            rethrow;
          }
          if (_session == null) break;
        }
      }
    } on SupabaseException catch (e) {
      _syncError = e.message; // hors ligne : on réessaiera à la prochaine synchro
    } catch (e) {
      _syncError = e.toString();
    } finally {
      _isSyncing = false;
      _savePending();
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
    _crashReport = null;
    _userStopped = false;
    _rollFreeDay();
    _status = VpnTunnelStatus.connecting;
    notifyListeners();

    // Sécurité : on refuse de monter le tunnel (donc d'exposer la config des
    // serveurs) si un outil d'attaque est détecté.
    final verdict = await security.check();
    if (!verdict.safe) {
      _status = VpnTunnelStatus.error;
      _errorMessage = '${verdict.block} Fermez cet outil puis réessayez.';
      notifyListeners();
      return;
    }

    try {
      // Connexion immédiate avec la dernière situation connue du panel.
      // La vérification Supabase se fait juste après, en arrière-plan :
      // si le panel a bloqué l'accès, le tunnel est coupé aussitôt.
      final cur = _session;
      if (cur == null) return;
      // Serveur gratuit offert en plus : utilisable même si l'abonnement est expiré.
      // (forfait gratuit seul : pas d'abonnement à vérifier non plus ; ses Mo sont contrôlés plus bas)
      final freeExtra = _selectedServer != null && _isFreeSid(cur, _selectedServer!.id);
      if (!freeExtra && cur.code.isExpired) {
        _status = VpnTunnelStatus.error;
        _errorMessage = 'Votre code a expiré.';
        notifyListeners();
        return;
      }
      if (!freeExtra && cur.device.isExpired) {
        _status = VpnTunnelStatus.error;
        _errorMessage = 'L\'abonnement de cet appareil a expiré.';
        notifyListeners();
        return;
      }
      if (!freeExtra && _syncStatus != SyncStatus.ok && _accessMessage != null) {
        // Accès suspendu lors de la dernière synchro : on revérifie d'abord.
        bool ok = false;
        try {
          ok = await _refreshAccess();
        } on SupabaseException catch (_) {
          ok = false;
        }
        if (_session == null) return;
        if (!ok) {
          _status = VpnTunnelStatus.error;
          _errorMessage = _accessMessage ?? 'Accès refusé.';
          notifyListeners();
          return;
        }
      }

      final server = _selectedServer;
      if (server == null) {
        _status = VpnTunnelStatus.error;
        _errorMessage = 'Ce serveur n\'est plus disponible pour votre compte.';
        notifyListeners();
        return;
      }

      final qs = _session!.quotaState(server.id);
      // Gratuit épuisé mais heure inconnue (téléphone redémarré) : connexion de
      // vérification limitée à 3 Mo ; le panel confirme aussitôt s'il y a un nouveau jour.
      final elapsed = TrustedClock.instance.elapsedNow ?? 0;
      final probe = !qs.available && qs.isFree && _probeAllowed &&
          (_probeBlockedUntil == null || elapsed >= _probeBlockedUntil!);
      if (!qs.available && !probe) {
        _status = VpnTunnelStatus.error;
        _errorMessage = qs.blockReason;
        notifyListeners();
        return;
      }

      _generatedConfig = generateServerConfig(server);

      final Map<String, dynamic>? native;
      try {
        native = _nativeConfig(server);
      } on PlatformException catch (e) {
        _status = VpnTunnelStatus.error;
        _errorMessage = 'Configuration du serveur refusée : ${e.message}';
        notifyListeners();
        return;
      }
      if (native == null) {
        _status = VpnTunnelStatus.error;
        _errorMessage =
            'Le protocole ${server.typeLabel} n\'est pas encore disponible dans cette version.';
        notifyListeners();
        return;
      }

      try {
        await _nativeChannel.invokeMethod<bool>('startVpn', {
          'serverName': server.nom,
          'cfg': jsonEncode({
            ...native,
            'serverId': server.id,
            // Garde-fous appliqués par le service même si l'appli est fermée
            'bytesLimit': probe
                ? 3 * 1024 * 1024
                : (qs.unlimited ? 0 : (qs.remainingGo * 1024 * 1024 * 1024).round()),
            'expiresAtMs': freeExtra ? 0 : (_limitDate(_session!, qs)?.millisecondsSinceEpoch ?? 0),
          }),
        });
      } on PlatformException catch (e) {
        _status = VpnTunnelStatus.error;
        _errorMessage = e.message ?? 'Connexion impossible.';
        notifyListeners();
        return;
      } on MissingPluginException {
        _status = VpnTunnelStatus.error;
        _errorMessage =
            'Moteur VPN natif absent : installez l\'APK construit par GitHub Actions.';
        notifyListeners();
        return;
      }

      _usingNativeEngine = true;
      _activeServerId = server.id;
      _tunnelStartedAt = 0;
      _lastTx = 0;
      _lastRx = 0;
      _status = VpnTunnelStatus.connected;
      _stats = const VpnLiveStats();
      _startTimers();
      notifyListeners();
      _probing = probe;
      unawaited(syncNow()); // vérification du panel sans bloquer l'affichage
      if (probe) {
        // Pas de réponse du panel en 60 s : on coupe la connexion de vérification.
        Future<void>.delayed(const Duration(seconds: 60), () async {
          if (_probing && _status == VpnTunnelStatus.connected) {
            _probing = false;
            _probeBlockedUntil = (TrustedClock.instance.elapsedNow ?? 0) + 10 * 60 * 1000;
            await _handleForcedTermination('Vérification du forfait gratuit impossible. Réessayez plus tard.');
          }
        });
      } else if (_session != null && _isFreeSid(_session!, server.id)) {
        // Gratuit : seconde vérification rapide par le panel.
        Future<void>.delayed(const Duration(seconds: 8), () {
          if (_status == VpnTunnelStatus.connected) syncNow();
        });
      }
    } catch (e) {
      _status = VpnTunnelStatus.error;
      _errorMessage = e.toString();
      notifyListeners();
    }
  }

  void _startTimers() {
    _statsTimer?.cancel();

    // Sécurité : on revérifie toutes les 30 secondes. Si GameGuardian, Frida
    // ou un outil de capture apparaît pendant la connexion, le VPN s'arrête.
    _secTimer?.cancel();
    _secTimer = Timer.periodic(const Duration(seconds: 30), (_) async {
      if (_status != VpnTunnelStatus.connected) return;
      final v = await security.check();
      if (!v.safe && _status == VpnTunnelStatus.connected) {
        _userStopped = true; // pas de reconnexion automatique
        _secTimer?.cancel();
        await _handleForcedTermination('Sécurité : ${v.block} Le VPN a été arrêté.');
      }
    });

    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (_status != VpnTunnelStatus.connected || _polling) return;
      _polling = true;
      try {
        final m = await _nativeChannel
            .invokeMapMethod<String, dynamic>('getStats');
        if (m == null || _status != VpnTunnelStatus.connected) return;

        final rec = m['reconnecting'] == true;
        if (rec != _reconnecting) {
          _reconnecting = rec;
          notifyListeners();
        }
        final phase = m['phase'];
        if (phase == 'running') {
          _idleTicks = 0;
          if (m['stale'] == true) {
            // Téléphone en veille : le service VPN n'a pas encore redonné signe de vie.
            // On NE coupe PAS. Seulement si Android confirme qu'aucun VPN n'est actif
            // pendant 1 minute, on considère que le téléphone l'a arrêté.
            if (m['vpnUp'] == false) {
              if (++_deadTicks >= 60) {
                _deadTicks = 0;
                _markStopped('Le VPN a été arrêté par le téléphone (économie de batterie).');
                _maybeAutoReconnect('s\'est arrêté');
              }
            } else {
              _deadTicks = 0;
            }
            return;
          }
          _deadTicks = 0;
        } else if (phase == 'error') {
          final reason = (m['error'] as String?) ?? 'Le VPN s\'est arrêté.';
          await _handleForcedTermination(reason);
          _maybeAutoReconnect(reason);
          return;
        } else {
          // « starting » : Android relance le service, on attend.
          if (phase == 'starting') return;
          // « idle » écrit par le service lui-même : arrêt réel (confirmé sur 3 s).
          if (++_idleTicks < 3) return;
          _idleTicks = 0;
          _markStopped('Le VPN s\'est arrêté.');
          _maybeAutoReconnect('s\'est arrêté');
          return;
        }

        final tx = (m['tx'] as num?)?.toInt() ?? 0;
        final rx = (m['rx'] as num?)?.toInt() ?? 0;
        final startedAt = (m['startedAt'] as num?)?.toInt() ?? 0;
        if (startedAt > 0 && startedAt != _tunnelStartedAt) _tunnelStartedAt = startedAt;
        final dTx = tx >= _lastTx ? tx - _lastTx : 0;
        final dRx = rx >= _lastRx ? rx - _lastRx : 0;
        _lastTx = tx;
        _lastRx = rx;

        _stats = VpnLiveStats(
          pingMs: (m['pingMs'] as num?)?.toInt() ?? 0,
          downloadKbps: dRx * 8 / 1000,
          uploadKbps: dTx * 8 / 1000,
          sessionBytes: tx + rx,
          duration: _tunnelStartedAt > 0
              ? DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(_tunnelStartedAt))
              : _stats.duration + const Duration(seconds: 1),
        );

        _rollFreeDay();
        final currentSession = _session;
        final sid = _activeServerId;
        if (currentSession != null && sid != null) {
          final addedGb = (dTx + dRx) / (1024 * 1024 * 1024);
          if (addedGb > 0) {
            _pendingGb[sid] = (_pendingGb[sid] ?? 0) + addedGb;
            if (++_ticksSinceSave >= 10) {
              _ticksSinceSave = 0;
              _saveCounted();
              _savePending();
            }
            final usage = Map<String, double>.from(currentSession.device.serverUsage);
            usage[sid] = (usage[sid] ?? 0) + addedGb;
            _session = _applyMeter(currentSession.copyWith(
              device: currentSession.device.copyWith(
                dataUsedGb: currentSession.device.dataUsedGb + addedGb,
                serverUsage: usage,
              ),
            ));
          }

          // Quota de CE serveur uniquement.
          final q = _session!.quotaState(sid);
          // (connexion de vérification : c'est la réponse du panel qui décide)
          if (q.isExhausted && !_probing) {
            await _handleForcedTermination(
              _quotaCutMessage(q),
            );
            return;
          }
        }
        notifyListeners();
      } catch (_) {
        // appel natif indisponible : on réessaie au prochain tick
      } finally {
        _polling = false;
      }
    });
  }

  int _port(String v, int def) => int.tryParse(v.trim()) ?? def;

  /// Première date qui coupe l'accès : serveur, appareil ou code.
  DateTime? _limitDate(ClientSession s, ServerQuotaState q) {
    final dates = <DateTime>[
      if (q.expiresAt != null) q.expiresAt!,
      if (s.device.expiresAt != null) s.device.expiresAt!,
      if (s.code.effectiveExpiry != null) s.code.effectiveExpiry!,
    ];
    if (dates.isEmpty) return null;
    dates.sort();
    return dates.first;
  }

  /// Configuration envoyée au moteur natif, ou null si le protocole
  /// n'est pas encore pris en charge.
  Map<String, dynamic>? _nativeConfig(VpnServer s) {
    final p = s.protocol;

    // ---- Moteur sing-box : V2Ray (VLESS/VMess/Trojan/SS), Hysteria, UDP, sing-box ----
    if (p == 'v2ray' || p == 'hysteria' || p == 'udp' || p == 'singbox') {
      final xray = p == 'v2ray' ? _v2rayConfig(s) : '';
      // V2Ray : Xray en premier (il lit toutes les configs : TCP + en-tête HTTP,
      // chaînage dialerProxy, XHTTP, mKCP...). sing-box ne sert que de secours.
      // (un lien vless:// / vmess:// collé tel quel est lu par sing-box)
      final raw = s.v2rayJson.trim();
      final isXrayJson = raw.isEmpty || raw.startsWith('{');
      if (p == 'v2ray' && xray.isNotEmpty && isXrayJson) {
        String? sb;
        try {
          sb = jsonEncode(SingBoxConfig.outboundFor(s, xrayFallbackJson: xray));
        } catch (_) {
          sb = null; // option que sing-box ne connaît pas : Xray seul
        }
        return {'engine': 'xray', 'xray': xray, if (sb != null) 'singbox': sb};
      }
      try {
        final ob = SingBoxConfig.outboundFor(s, xrayFallbackJson: xray);
        return {'engine': 'singbox', 'singbox': jsonEncode(ob)};
      } catch (e) {
        final m = e is SingBoxConfigError ? e.message : e.toString();
        throw PlatformException(code: 'CONFIG', message: 'Config du serveur non prise en charge : $m');
      }
    }

    String connectHost = s.serverIp;
    int connectPort = _port(s.serverPort, 22);
    bool tls = false;
    String sni = s.sni;
    String payload = '';
    String payloadHost = s.serverIp;

    switch (p) {
      case 'ssh':
        break;
      case 'ssh_ssl':
        connectPort = _port(s.sslPort, 443);
        tls = true;
        break;
      case 'ssh_ssl_payload':
        connectPort = _port(s.sslPort, 443);
        tls = true;
        payload = s.payload;
        break;
      case 'websocket':
        connectHost = s.wsHost.isNotEmpty ? s.wsHost : s.serverIp;
        connectPort = _port(s.wsPort, 80);
        tls = connectPort == 443;
        payloadHost = connectHost;
        payload = s.wsPayload.isNotEmpty ? s.wsPayload : s.payload;
        if (payload.isEmpty) {
          final path = s.wsPath.isNotEmpty ? s.wsPath : '/';
          payload = 'GET $path HTTP/1.1[crlf]Host: [host][crlf]'
              'Upgrade: websocket[crlf]Connection: Upgrade[crlf]'
              '${s.wsExtraHeaders.isNotEmpty ? '${s.wsExtraHeaders}[crlf]' : ''}'
              '[crlf]';
        }
        break;
      case 'request':
        connectHost = s.rtHost.isNotEmpty ? s.rtHost : s.serverIp;
        connectPort = _port(s.rtPort, 80);
        tls = connectPort == 443;
        payloadHost = connectHost;
        payload = s.rtPayload.isNotEmpty ? s.rtPayload : s.payload;
        break;
      default:
        return null; // ssh_proxy, slowdns, udp, hysteria : à venir
    }

    if (tls && sni.isEmpty) sni = connectHost;

    return {
      'engine': 'ssh',
      'ssh': {
        'connectHost': connectHost,
        'connectPort': connectPort,
        'tls': tls,
        'sni': tls ? sni : '',
        'payload': payload,
        'host': payloadHost,
        'port': _port(s.serverPort, 22),
        'user': s.serverUser.trim(),
        'pass': s.serverPass.trim(),
      },
    };
  }

  /// Relance le tunnel sur le même serveur (ex. après un code USSD Orange Money :
  /// pendant l'appel, le réseau mobile coupe les données et le tunnel meurt).
  Future<void> restartTunnel() async {
    if (_status != VpnTunnelStatus.connected || _selectedServer == null) return;
    _reconnecting = true;
    notifyListeners();
    _statsTimer?.cancel();
    _secTimer?.cancel();
    try {
      await _nativeChannel.invokeMethod<void>('stopVpn');
    } catch (_) {}
    _status = VpnTunnelStatus.disconnected;
    // Laisse le service s'arrêter proprement avant de relancer
    await Future<void>.delayed(const Duration(seconds: 3));
    _reconnecting = false;
    await connect();
  }

  Future<void> disconnect() async {
    _userStopped = true; // pas de reconnexion automatique après un arrêt voulu
    if (_status == VpnTunnelStatus.disconnected) return;
    _status = VpnTunnelStatus.disconnecting;
    notifyListeners();

    _statsTimer?.cancel();
    _secTimer?.cancel();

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

  /// Coupure due au réseau (pas au quota ni à l'expiration) : on relance la
  /// connexion automatiquement, au plus 3 fois en 10 minutes.
  void _maybeAutoReconnect(String reason) {
    final r = reason.toLowerCase();
    final network = r.contains('ssh perdue') || r.contains('délai') || r.contains('coupée') ||
        r.contains('s\'est arrêté') || r.contains('xray') || r.contains('sing-box') ||
        r.contains('reset') || r.contains('timeout');
    if (!network || _userStopped || _session == null || _selectedServer == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    _autoRetries.removeWhere((t) => now - t > 10 * 60 * 1000);
    if (_autoRetries.length >= 3) return;
    _autoRetries.add(now);
    Future<void>.delayed(const Duration(seconds: 4), () {
      if (_userStopped || _status == VpnTunnelStatus.connected || _status == VpnTunnelStatus.connecting) return;
      _errorMessage = null;
      connect();
    });
  }

  /// Le VPN est déjà arrêté (par le téléphone ou le service) : on met juste
  /// l'écran à jour, sans rien envoyer au service.
  void _markStopped(String reason) {
    _statsTimer?.cancel();
    _secTimer?.cancel();
    _reconnecting = false;
    _status = VpnTunnelStatus.disconnected;
    _errorMessage = reason;
    _stats = const VpnLiveStats();
    notifyListeners();
  }

  Future<void> _handleForcedTermination(String reason) async {
    _reconnecting = false;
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
    _secTimer?.cancel();
    _pollTimer?.cancel();
    super.dispose();
  }
}
