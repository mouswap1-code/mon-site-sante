import 'dart:convert';

import '../models/vpn_models.dart';

/// Erreur de conversion vers sing-box (protocole ou option non géré).
class SingBoxConfigError implements Exception {
  final String message;
  const SingBoxConfigError(this.message);
  @override
  String toString() => message;
}

/// Construit la « sortie » (outbound) sing-box d'un serveur du panel.
///
/// Le service Android ajoute lui-même l'entrée SOCKS locale, le routage et
/// la sortie directe : ici on ne fabrique QUE le serveur distant.
///
/// Sources acceptées :
///  * type SB (sing-box) : lien vless:// vmess:// trojan:// ss:// hysteria2:// hy2://
///    hysteria:// tuic:// anytls://, ou JSON sing-box (config complète ou outbound seul)
///  * type V (V2Ray / Xray) : JSON Xray converti, ou un lien de partage
///  * type Y (Hysteria) : Hysteria 2 (ou 1 si hysteriaVersion = 1)
///  * type U (UDP) : Hysteria 1 (« UDP Custom »)
class SingBoxConfig {
  SingBoxConfig._();

  static const Set<String> supportedTypes = {
    'vless', 'vmess', 'trojan', 'shadowsocks', 'hysteria', 'hysteria2',
    'tuic', 'anytls', 'socks', 'http', 'ssh', 'shadowtls', 'naive',
  };

  /// Outbound sing-box du serveur. [xrayFallbackJson] : JSON Xray généré par
  /// l'appli quand le champ v2rayJson du panel est vide.
  static Map<String, dynamic> outboundFor(VpnServer s, {String xrayFallbackJson = ''}) {
    switch (s.protocol) {
      case 'singbox':
        return fromText(s.singboxConfig);
      case 'v2ray':
        final t = s.v2rayJson.trim().isNotEmpty ? s.v2rayJson.trim() : xrayFallbackJson;
        return fromText(t);
      case 'hysteria':
        return s.hysteriaVersion == '1' ? _hysteria1FromPanel(s) : _hysteria2FromPanel(s);
      case 'udp':
        return _udpCustomFromPanel(s);
    }
    throw SingBoxConfigError('Le protocole ${s.typeLabel} ne passe pas par sing-box.');
  }

  /// Lien de partage, JSON sing-box ou JSON Xray.
  static Map<String, dynamic> fromText(String raw) {
    final t = raw.trim();
    if (t.isEmpty) throw const SingBoxConfigError('Configuration du serveur vide.');
    if (t.startsWith('{')) {
      final dynamic j;
      try {
        j = jsonDecode(t);
      } catch (_) {
        throw const SingBoxConfigError('Configuration JSON invalide.');
      }
      if (j is! Map) throw const SingBoxConfigError('Configuration JSON invalide.');
      return _fromJson(Map<String, dynamic>.from(j));
    }
    return fromLink(t);
  }

  static Map<String, dynamic> _fromJson(Map<String, dynamic> j) {
    // Outbound sing-box seul
    if (j['type'] is String) return _checked(j);
    final outs = j['outbounds'];
    if (outs is List) {
      // Config sing-box complète : premier outbound qui est un vrai serveur
      for (final o in outs) {
        if (o is Map && o['type'] is String && supportedTypes.contains(o['type'])) {
          return _checked(Map<String, dynamic>.from(o));
        }
      }
      // Config Xray / V2Ray
      if (outs.any((o) => o is Map && o['protocol'] is String)) return fromXray(j);
    }
    if (j['protocol'] is String) return fromXray({'outbounds': [j]});
    throw const SingBoxConfigError('Aucun serveur trouvé dans la configuration.');
  }

  static Map<String, dynamic> _checked(Map<String, dynamic> o) {
    final type = o['type']?.toString() ?? '';
    if (!supportedTypes.contains(type)) {
      throw SingBoxConfigError('Type sing-box non géré : $type');
    }
    final out = Map<String, dynamic>.from(o)
      ..remove('detour')
      ..['tag'] = 'proxy';
    if ((out['server'] ?? '').toString().isEmpty) {
      throw const SingBoxConfigError('Adresse du serveur manquante.');
    }
    return out;
  }

  // ---------------------------------------------------------------------
  // Liens de partage
  // ---------------------------------------------------------------------

  static Map<String, dynamic> fromLink(String raw) {
    final link = raw.trim().split(RegExp(r'\s+')).first;
    final i = link.indexOf('://');
    if (i <= 0) throw const SingBoxConfigError('Lien de serveur non reconnu.');
    final scheme = link.substring(0, i).toLowerCase();
    if (scheme == 'vmess') return _vmessLink(link.substring(i + 3));
    final l = _Link.parse(link);
    switch (scheme) {
      case 'vless':
        return _vlessLink(l);
      case 'trojan':
        return _trojanLink(l);
      case 'ss':
        return _ssLink(link);
      case 'hysteria2':
      case 'hy2':
        return _hy2Link(l);
      case 'hysteria':
        return _hy1Link(l);
      case 'tuic':
        return _tuicLink(l);
      case 'anytls':
        return _anytlsLink(l);
    }
    throw SingBoxConfigError('Lien « $scheme:// » non pris en charge.');
  }

  static Map<String, dynamic> _vlessLink(_Link l) {
    final q = l.q;
    final o = <String, dynamic>{
      'type': 'vless',
      'tag': 'proxy',
      'server': l.host,
      'server_port': l.port(443),
      'uuid': l.user,
      if (_s(q['flow']).isNotEmpty) 'flow': q['flow'],
      'packet_encoding': 'xudp',
    };
    _addTlsAndTransport(o, q, l.host);
    return o;
  }

  static Map<String, dynamic> _trojanLink(_Link l) {
    final q = l.q;
    final o = <String, dynamic>{
      'type': 'trojan',
      'tag': 'proxy',
      'server': l.host,
      'server_port': l.port(443),
      'password': l.user,
    };
    // Trojan : TLS par défaut
    _addTlsAndTransport(o, {'security': 'tls', ...q}, l.host);
    return o;
  }

  static void _addTlsAndTransport(Map<String, dynamic> o, Map<String, String> q, String host) {
    final tls = _tls(
      security: _s(q['security']),
      sni: _s(q['sni']).isNotEmpty ? _s(q['sni']) : _s(q['peer']),
      fingerprint: _s(q['fp']),
      alpn: _s(q['alpn']),
      insecure: _truthy(q['allowInsecure']) || _truthy(q['insecure']),
      publicKey: _s(q['pbk']),
      shortId: _s(q['sid']),
    );
    if (tls != null) o['tls'] = tls;
    final tr = _transport(
      network: _s(q['type']),
      path: _s(q['path']),
      host: _s(q['host']),
      serviceName: _s(q['serviceName']).isNotEmpty ? _s(q['serviceName']) : _s(q['path']),
      headerType: _s(q['headerType']),
    );
    if (tr != null) o['transport'] = tr;
  }

  static Map<String, dynamic> _vmessLink(String body) {
    final Map j;
    try {
      j = jsonDecode(_b64(body.split('#').first)) as Map;
    } catch (_) {
      throw const SingBoxConfigError('Lien vmess:// illisible.');
    }
    final host = _s(j['add']);
    final net = _s(j['net']);
    final o = <String, dynamic>{
      'type': 'vmess',
      'tag': 'proxy',
      'server': host,
      'server_port': int.tryParse(_s(j['port'])) ?? 443,
      'uuid': _s(j['id']),
      'security': _s(j['scy']).isNotEmpty ? _s(j['scy']) : 'auto',
      'alter_id': int.tryParse(_s(j['aid'])) ?? 0,
      'packet_encoding': 'xudp',
    };
    final tls = _tls(
      security: _s(j['tls']),
      sni: _s(j['sni']).isNotEmpty ? _s(j['sni']) : _s(j['host']),
      fingerprint: _s(j['fp']),
      alpn: _s(j['alpn']),
      insecure: _truthy(j['allowInsecure']?.toString()),
      publicKey: _s(j['pbk']),
      shortId: _s(j['sid']),
    );
    if (tls != null) o['tls'] = tls;
    final tr = _transport(
      network: net,
      path: _s(j['path']),
      host: _s(j['host']),
      serviceName: _s(j['path']),
      headerType: _s(j['type']),
    );
    if (tr != null) o['transport'] = tr;
    return o;
  }

  static Map<String, dynamic> _ssLink(String link) {
    // ss://BASE64(method:pass)@host:port?plugin=...#nom  (SIP002)
    // ss://method:pass@host:port#nom                      (2022, en clair)
    // ss://BASE64(method:pass@host:port)#nom              (ancien format)
    var body = link.substring(5).split('#').first;
    var query = '';
    final qi = body.indexOf('?');
    if (qi >= 0) {
      query = body.substring(qi + 1);
      body = body.substring(0, qi);
    }
    if (body.endsWith('/')) body = body.substring(0, body.length - 1);
    if (!body.contains('@')) {
      try {
        body = _b64(body);
      } catch (_) {
        throw const SingBoxConfigError('Lien ss:// illisible.');
      }
    }
    final at = body.lastIndexOf('@');
    if (at < 0) throw const SingBoxConfigError('Lien ss:// illisible.');
    var cred = Uri.decodeComponent(body.substring(0, at));
    if (!cred.contains(':')) {
      try {
        cred = _b64(cred);
      } catch (_) {}
    }
    final c = cred.indexOf(':');
    if (c < 0) throw const SingBoxConfigError('Lien ss:// : méthode ou mot de passe manquant.');
    final hp = _HostPort.parse(body.substring(at + 1));
    final o = <String, dynamic>{
      'type': 'shadowsocks',
      'tag': 'proxy',
      'server': hp.host,
      'server_port': hp.singlePort ?? 8388,
      'method': cred.substring(0, c),
      'password': cred.substring(c + 1),
    };
    final q = query.isEmpty ? <String, String>{} : Uri.splitQueryString(query);
    final plugin = _s(q['plugin']);
    if (plugin.isNotEmpty) {
      final p = plugin.indexOf(';');
      var name = p < 0 ? plugin : plugin.substring(0, p);
      if (name == 'simple-obfs') name = 'obfs-local';
      o['plugin'] = name;
      if (p >= 0) o['plugin_opts'] = plugin.substring(p + 1);
    }
    return o;
  }

  static Map<String, dynamic> _hy2Link(_Link l) {
    final q = l.q;
    final o = <String, dynamic>{
      'type': 'hysteria2',
      'tag': 'proxy',
      'server': l.host,
      'password': l.user,
      'tls': _quicTls(
        sni: _s(q['sni']).isNotEmpty ? _s(q['sni']) : l.host,
        insecure: _truthy(q['insecure']) || _truthy(q['allowInsecure']),
        alpn: _s(q['alpn']),
      ),
    };
    _putPorts(o, l.portSpec.isNotEmpty ? l.portSpec : _s(q['mport']), 443);
    if (_s(q['obfs']) == 'salamander') {
      o['obfs'] = {'type': 'salamander', 'password': _s(q['obfs-password'])};
    }
    return o;
  }

  static Map<String, dynamic> _hy1Link(_Link l) {
    final q = l.q;
    final o = <String, dynamic>{
      'type': 'hysteria',
      'tag': 'proxy',
      'server': l.host,
      'up_mbps': _int(q['upmbps'], 50),
      'down_mbps': _int(q['downmbps'], 100),
      if (_s(q['auth']).isNotEmpty) 'auth_str': q['auth'],
      if (_s(q['obfsParam']).isNotEmpty) 'obfs': q['obfsParam'],
      'tls': _quicTls(
        sni: _s(q['peer']).isNotEmpty ? _s(q['peer']) : l.host,
        insecure: _truthy(q['insecure']),
        alpn: _s(q['alpn']).isNotEmpty ? _s(q['alpn']) : 'hysteria',
      ),
    };
    _putPorts(o, l.portSpec.isNotEmpty ? l.portSpec : _s(q['mport']), 443);
    return o;
  }

  static Map<String, dynamic> _tuicLink(_Link l) {
    final q = l.q;
    final u = l.user;
    final c = u.indexOf(':');
    return {
      'type': 'tuic',
      'tag': 'proxy',
      'server': l.host,
      'server_port': l.port(443),
      'uuid': c < 0 ? u : u.substring(0, c),
      'password': c < 0 ? _s(q['password']) : u.substring(c + 1),
      if (_s(q['congestion_control']).isNotEmpty) 'congestion_control': q['congestion_control'],
      if (_s(q['udp_relay_mode']).isNotEmpty) 'udp_relay_mode': q['udp_relay_mode'],
      'tls': _quicTls(
        sni: _s(q['sni']).isNotEmpty ? _s(q['sni']) : l.host,
        insecure: _truthy(q['allow_insecure']) || _truthy(q['insecure']),
        alpn: _s(q['alpn']).isNotEmpty ? _s(q['alpn']) : 'h3',
      ),
    };
  }

  static Map<String, dynamic> _anytlsLink(_Link l) {
    final q = l.q;
    return {
      'type': 'anytls',
      'tag': 'proxy',
      'server': l.host,
      'server_port': l.port(443),
      'password': l.user,
      'tls': _tls(
        security: 'tls',
        sni: _s(q['sni']).isNotEmpty ? _s(q['sni']) : l.host,
        fingerprint: _s(q['fp']),
        alpn: _s(q['alpn']),
        insecure: _truthy(q['insecure']) || _truthy(q['allowInsecure']),
      ),
    };
  }

  // ---------------------------------------------------------------------
  // Champs du panel (Hysteria / UDP)
  // ---------------------------------------------------------------------

  static Map<String, dynamic> _hysteria2FromPanel(VpnServer s) {
    final hp = _HostPort.parse(
      s.hysteriaServer.isNotEmpty ? s.hysteriaServer : '${s.serverIp}:${s.serverPort}',
    );
    final o = <String, dynamic>{
      'type': 'hysteria2',
      'tag': 'proxy',
      'server': hp.host,
      'password': s.hysteriaAuth.isNotEmpty ? s.hysteriaAuth : s.serverUser,
      // Même comportement qu'avant : certificat non vérifié (serveurs auto-signés)
      'tls': _quicTls(sni: s.hysteriaSni.isNotEmpty ? s.hysteriaSni : hp.host, insecure: true),
    };
    _putPorts(o, hp.portSpec, 443);
    if (s.hysteriaObfs.isNotEmpty) {
      o['obfs'] = {'type': 'salamander', 'password': s.hysteriaObfs};
    }
    // Pas de débit imposé : sing-box utilise alors BBR (le plus fiable en 3G/4G).
    return o;
  }

  static Map<String, dynamic> _hysteria1FromPanel(VpnServer s) {
    final hp = _HostPort.parse(
      s.hysteriaServer.isNotEmpty ? s.hysteriaServer : '${s.serverIp}:${s.serverPort}',
    );
    final o = <String, dynamic>{
      'type': 'hysteria',
      'tag': 'proxy',
      'server': hp.host,
      'up_mbps': 50,
      'down_mbps': 150,
      if (s.hysteriaAuth.isNotEmpty) 'auth_str': s.hysteriaAuth,
      if (s.hysteriaObfs.isNotEmpty) 'obfs': s.hysteriaObfs,
      'tls': _quicTls(
        sni: s.hysteriaSni.isNotEmpty ? s.hysteriaSni : hp.host,
        insecure: true,
        alpn: 'hysteria',
      ),
    };
    final rw = _int(s.hysteriaReceiveWindow, 0);
    if (rw > 0) o['recv_window_conn'] = rw;
    _putPorts(o, hp.portSpec, 443);
    return o;
  }

  /// « UDP Custom » (HTTP Custom, etc.) = Hysteria 1 avec obfs et auth.
  static Map<String, dynamic> _udpCustomFromPanel(VpnServer s) {
    final hp = _HostPort.parse(
      s.udpServer.isNotEmpty ? s.udpServer : '${s.serverIp}:${s.serverPort}',
    );
    final o = <String, dynamic>{
      'type': 'hysteria',
      'tag': 'proxy',
      'server': hp.host,
      'up_mbps': _int(s.udpUp, 50),
      'down_mbps': _int(s.udpDown, 100),
      if (s.udpAuth.isNotEmpty) 'auth_str': s.udpAuth,
      if (s.udpObfs.isNotEmpty) 'obfs': s.udpObfs,
      'tls': _quicTls(sni: hp.host, insecure: true, alpn: 'hysteria'),
    };
    // udpbuffer : en Ko s'il est petit (ex. 3072), sinon en octets.
    final buf = _int(s.udpBuffer, 0);
    if (buf > 0) o['recv_window_conn'] = buf < 65536 ? buf * 1024 : buf;
    _putPorts(o, hp.portSpec, 36712);
    return o;
  }

  // ---------------------------------------------------------------------
  // Conversion JSON Xray / V2Ray -> sing-box
  // ---------------------------------------------------------------------

  /// Tag du proxy par lequel passe un outbound Xray (dialerProxy / proxySettings).
  static String _chainTag(Map o) {
    final ssx = o['streamSettings'];
    final sock = ssx is Map ? ssx['sockopt'] : null;
    if (sock is Map && _s(sock['dialerProxy']).isNotEmpty) return _s(sock['dialerProxy']);
    final ps = o['proxySettings'];
    if (ps is Map && _s(ps['tag']).isNotEmpty) return _s(ps['tag']);
    return '';
  }

  static Map<String, dynamic> fromXray(Map<String, dynamic> root, {Map? only, int depth = 0}) {
    final outs = root['outbounds'];
    if (outs is! List) throw const SingBoxConfigError('Configuration V2Ray sans serveur.');
    const known = {'vless', 'vmess', 'trojan', 'shadowsocks', 'socks', 'http'};
    // Serveur principal : le premier serveur connu qui n'est pas lui-même
    // le proxy intermédiaire d'un autre (chaînage).
    final used = {for (final o in outs) if (o is Map) _chainTag(o)}..remove('');
    Map? ob = only;
    if (ob == null) {
      for (final o in outs) {
        if (o is Map && known.contains(o['protocol']) && !used.contains(_s(o['tag']))) {
          ob = o;
          break;
        }
      }
    }
    if (ob == null) {
      for (final o in outs) {
        if (o is Map && known.contains(o['protocol'])) {
          ob = o;
          break;
        }
      }
    }
    if (ob == null) throw const SingBoxConfigError('Aucun serveur V2Ray compatible dans la configuration.');

    // Chaînage (dialerProxy / proxySettings) : le serveur passe par un autre
    // proxy (ex. VLESS via un proxy HTTP opérateur). sing-box le fait avec
    // « detour » : le proxy intermédiaire est joint dans « _chain ».
    Map<String, dynamic>? chain;
    final ct = _chainTag(ob);
    if (ct.isNotEmpty) {
      if (depth > 0) throw const SingBoxConfigError('Chaînage sur plusieurs niveaux non pris en charge.');
      Map? hop;
      for (final o in outs) {
        if (o is Map && _s(o['tag']) == ct) {
          hop = o;
          break;
        }
      }
      if (hop == null || !known.contains(hop['protocol'])) {
        throw SingBoxConfigError('Proxy intermédiaire « $ct » introuvable ou non pris en charge.');
      }
      chain = fromXray(root, only: hop, depth: depth + 1);
    }
    // Mux Xray : ignoré (le serveur accepte aussi les connexions sans mux).
    // Fragment Xray : remplacé par le découpage TLS de sing-box.
    final ssx = ob['streamSettings'];
    final sock = ssx is Map ? ssx['sockopt'] : null;
    var fragment = sock is Map && sock['fragment'] != null;
    for (final o in outs) {
      if (o is Map && o['settings'] is Map && (o['settings'] as Map)['fragment'] != null) fragment = true;
    }

    final proto = ob['protocol'] as String;
    final st = (ob['settings'] is Map) ? ob['settings'] as Map : const {};
    Map srv = st;
    Map user = st;
    final vnext = st['vnext'];
    final servers = st['servers'];
    if (vnext is List && vnext.isNotEmpty && vnext.first is Map) {
      srv = vnext.first as Map;
      final users = srv['users'];
      if (users is List && users.isNotEmpty && users.first is Map) user = users.first as Map;
    } else if (servers is List && servers.isNotEmpty && servers.first is Map) {
      srv = servers.first as Map;
      final users = srv['users'];
      user = (users is List && users.isNotEmpty && users.first is Map) ? users.first as Map : srv;
    }

    final host = _s(srv['address']);
    final port = int.tryParse(_s(srv['port'])) ?? 443;
    final o = <String, dynamic>{'tag': 'proxy', 'server': host, 'server_port': port};
    switch (proto) {
      case 'vless':
        o['type'] = 'vless';
        o['uuid'] = _s(user['id']);
        if (_s(user['flow']).isNotEmpty) o['flow'] = _s(user['flow']);
        o['packet_encoding'] = 'xudp';
        break;
      case 'vmess':
        o['type'] = 'vmess';
        o['uuid'] = _s(user['id']);
        o['security'] = _s(user['security']).isNotEmpty ? _s(user['security']) : 'auto';
        o['alter_id'] = int.tryParse(_s(user['alterId'])) ?? 0;
        o['packet_encoding'] = 'xudp';
        break;
      case 'trojan':
        o['type'] = 'trojan';
        o['password'] = _s(srv['password']);
        break;
      case 'shadowsocks':
        o['type'] = 'shadowsocks';
        o['method'] = _s(srv['method']);
        o['password'] = _s(srv['password']);
        break;
      case 'socks':
      case 'http':
        o['type'] = proto;
        if (_s(user['user']).isNotEmpty) o['username'] = _s(user['user']);
        if (_s(user['pass']).isNotEmpty) o['password'] = _s(user['pass']);
        // En-têtes du proxy HTTP (Host, X-Online-Host...)
        final hh = st['headers'];
        if (proto == 'http' && hh is Map && hh.isNotEmpty) {
          o['headers'] = {for (final e in hh.entries) e.key.toString(): _s(e.value)};
        }
        break;
    }

    final ss = (ob['streamSettings'] is Map) ? ob['streamSettings'] as Map : const {};
    final security = _s(ss['security']);
    final tlsS = (ss['tlsSettings'] is Map) ? ss['tlsSettings'] as Map : const {};
    final rS = (ss['realitySettings'] is Map) ? ss['realitySettings'] as Map : const {};
    final ts = security == 'reality' ? rS : tlsS;
    final alpn = ts['alpn'];
    final tls = _tls(
      security: security,
      sni: _s(ts['serverName']),
      fingerprint: _s(ts['fingerprint']),
      alpn: alpn is List ? alpn.join(',') : _s(alpn),
      insecure: ts['allowInsecure'] == true,
      publicKey: _s(rS['publicKey']),
      shortId: _s(rS['shortId']),
    );
    if (tls != null) {
      if (fragment && security != 'reality') tls['fragment'] = true;
      o['tls'] = tls;
    }

    final network = _s(ss['network']);
    String path = '', h = '', service = '', headerType = '';
    switch (network) {
      case 'ws':
        final w = (ss['wsSettings'] is Map) ? ss['wsSettings'] as Map : const {};
        path = _s(w['path']);
        final hd = w['headers'];
        h = _s(w['host']).isNotEmpty ? _s(w['host']) : (hd is Map ? _s(hd['Host'] ?? hd['host']) : '');
        break;
      case 'grpc':
        final gs = (ss['grpcSettings'] is Map) ? ss['grpcSettings'] as Map : const {};
        service = _s(gs['serviceName']);
        break;
      case 'http':
      case 'h2':
        final hs = (ss['httpSettings'] is Map) ? ss['httpSettings'] as Map : const {};
        path = _s(hs['path']);
        final hl = hs['host'];
        h = hl is List ? hl.join(',') : _s(hl);
        break;
      case 'httpupgrade':
        final hu = (ss['httpupgradeSettings'] is Map) ? ss['httpupgradeSettings'] as Map : const {};
        path = _s(hu['path']);
        h = _s(hu['host']);
        break;
      case '':
      case 'tcp':
      case 'raw':
        final tc = (ss['tcpSettings'] is Map) ? ss['tcpSettings'] as Map : (ss['rawSettings'] is Map ? ss['rawSettings'] as Map : const {});
        final hdr = tc['header'];
        headerType = hdr is Map ? _s(hdr['type']) : '';
        break;
    }
    final tr = _transport(network: network, path: path, host: h, serviceName: service, headerType: headerType);
    if (tr != null) o['transport'] = tr;
    if (host.isEmpty) throw const SingBoxConfigError('Adresse du serveur V2Ray manquante.');
    if (chain != null) o['_chain'] = chain;
    return o;
  }

  // ---------------------------------------------------------------------
  // Outils
  // ---------------------------------------------------------------------

  static Map<String, dynamic>? _tls({
    required String security,
    String sni = '',
    String fingerprint = '',
    String alpn = '',
    bool insecure = false,
    String publicKey = '',
    String shortId = '',
  }) {
    final sec = security.toLowerCase();
    if (sec.isEmpty || sec == 'none' || sec == 'false' || sec == '0') return null;
    final t = <String, dynamic>{'enabled': true};
    if (sni.isNotEmpty) t['server_name'] = sni;
    if (insecure) t['insecure'] = true;
    final a = alpn.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (a.isNotEmpty) t['alpn'] = a;
    if (sec == 'reality') {
      if (publicKey.isEmpty) throw const SingBoxConfigError('REALITY : clé publique (pbk) manquante.');
      t['utls'] = {'enabled': true, 'fingerprint': fingerprint.isNotEmpty ? fingerprint : 'chrome'};
      t['reality'] = {'enabled': true, 'public_key': publicKey, if (shortId.isNotEmpty) 'short_id': shortId};
      t.remove('insecure');
    } else if (fingerprint.isNotEmpty && fingerprint != 'none') {
      t['utls'] = {'enabled': true, 'fingerprint': fingerprint};
    }
    return t;
  }

  static Map<String, dynamic> _quicTls({required String sni, bool insecure = false, String alpn = ''}) {
    final t = <String, dynamic>{'enabled': true};
    if (sni.isNotEmpty) t['server_name'] = sni;
    if (insecure) t['insecure'] = true;
    final a = alpn.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (a.isNotEmpty) t['alpn'] = a;
    return t;
  }

  static Map<String, dynamic>? _transport({
    required String network,
    String path = '',
    String host = '',
    String serviceName = '',
    String headerType = '',
  }) {
    switch (network.toLowerCase()) {
      case '':
      case 'tcp':
      case 'raw':
        if (headerType == 'http') {
          throw const SingBoxConfigError('Config « TCP + en-tête HTTP » non prise en charge par cette version de l\'appli. Utilisez une config WebSocket (ws) à la place.');
        }
        return null;
      case 'ws':
        final t = <String, dynamic>{'type': 'ws'};
        var p = path.isEmpty ? '/' : path;
        // « /chemin?ed=2048 » : early data de Xray
        final qi = p.indexOf('?');
        if (qi >= 0) {
          final params = Uri.splitQueryString(p.substring(qi + 1));
          final ed = int.tryParse(params['ed'] ?? '');
          if (ed != null && ed > 0) {
            t['max_early_data'] = ed;
            t['early_data_header_name'] = 'Sec-WebSocket-Protocol';
            params.remove('ed');
            p = p.substring(0, qi) + (params.isEmpty ? '' : '?${Uri(queryParameters: params).query}');
          }
        }
        t['path'] = p;
        if (host.isNotEmpty) t['headers'] = {'Host': host};
        return t;
      case 'grpc':
        return {'type': 'grpc', 'service_name': serviceName};
      case 'http':
      case 'h2':
        return {
          'type': 'http',
          if (host.isNotEmpty) 'host': host.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
          if (path.isNotEmpty) 'path': path,
        };
      case 'httpupgrade':
        return {
          'type': 'httpupgrade',
          if (path.isNotEmpty) 'path': path,
          if (host.isNotEmpty) 'host': host,
        };
      case 'quic':
        return {'type': 'quic'};
    }
    throw SingBoxConfigError('Transport « $network » non géré par sing-box.');
  }

  /// « 443 », « 20000-30000 » ou « 443,20000-30000 » (saut de ports).
  static void _putPorts(Map<String, dynamic> o, String spec, int def) {
    final parts = spec.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (parts.isEmpty) {
      o['server_port'] = def;
      return;
    }
    final ranges = <String>[];
    int? single;
    for (final p in parts) {
      final m = RegExp(r'^(\d+)\s*[-:]\s*(\d+)$').firstMatch(p);
      if (m != null) {
        ranges.add('${m.group(1)}:${m.group(2)}');
      } else {
        final n = int.tryParse(p);
        if (n != null) {
          single ??= n;
          ranges.add('$n:$n');
        }
      }
    }
    if (single != null && ranges.length == 1) {
      o['server_port'] = single;
    } else if (ranges.isNotEmpty) {
      o['server_ports'] = ranges;
    } else {
      o['server_port'] = def;
    }
  }

  static String _s(dynamic v) => v == null ? '' : v.toString().trim();

  static bool _truthy(String? v) {
    final t = (v ?? '').trim().toLowerCase();
    return t == '1' || t == 'true' || t == 'yes';
  }

  static int _int(String? v, int def) {
    final m = RegExp(r'\d+').firstMatch(v ?? '');
    return m == null ? def : (int.tryParse(m.group(0)!) ?? def);
  }

  static String _b64(String s) {
    var t = s.trim().replaceAll('-', '+').replaceAll('_', '/').replaceAll(RegExp(r'\s'), '');
    while (t.length % 4 != 0) {
      t += '=';
    }
    return utf8.decode(base64.decode(t));
  }
}

class _HostPort {
  final String host;
  final String portSpec;
  const _HostPort(this.host, this.portSpec);

  int? get singlePort => int.tryParse(portSpec);

  static _HostPort parse(String raw) {
    final t = raw.trim();
    if (t.startsWith('[')) {
      final e = t.indexOf(']');
      if (e > 0) {
        final rest = t.substring(e + 1);
        return _HostPort(t.substring(1, e), rest.startsWith(':') ? rest.substring(1) : '');
      }
    }
    final c = t.indexOf(':');
    if (c < 0) return _HostPort(t, '');
    return _HostPort(t.substring(0, c), t.substring(c + 1));
  }
}

/// Lien « schema://utilisateur@hote:port/?params#nom », découpé à la main
/// (Uri.parse refuse les plages de ports « 20000-30000 »).
class _Link {
  final String user;
  final String host;
  final String portSpec;
  final Map<String, String> q;
  const _Link(this.user, this.host, this.portSpec, this.q);

  int port(int def) => int.tryParse(portSpec) ?? def;

  static _Link parse(String link) {
    var body = link.substring(link.indexOf('://') + 3).split('#').first;
    var query = '';
    final qi = body.indexOf('?');
    if (qi >= 0) {
      query = body.substring(qi + 1);
      body = body.substring(0, qi);
    }
    final slash = body.indexOf('/');
    if (slash >= 0) body = body.substring(0, slash);
    var user = '';
    final at = body.lastIndexOf('@');
    if (at >= 0) {
      user = body.substring(0, at);
      body = body.substring(at + 1);
    }
    try {
      user = Uri.decodeComponent(user);
    } catch (_) {}
    final hp = _HostPort.parse(body);
    if (hp.host.isEmpty) throw const SingBoxConfigError('Lien : adresse du serveur manquante.');
    Map<String, String> q = {};
    if (query.isNotEmpty) {
      try {
        q = Uri.splitQueryString(query);
      } catch (_) {}
    }
    return _Link(user, hp.host, hp.portSpec, q);
  }
}
