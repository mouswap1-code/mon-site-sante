import 'package:flutter/material.dart';

import 'screens/activation_screen.dart';
import 'screens/connection_screen.dart';
import 'screens/servers_screen.dart';
import 'services/supabase_service.dart';
import 'services/vpn_engine_service.dart';
import 'theme/tchiroma_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TchiromaApp());
}

class TchiromaApp extends StatelessWidget {
  const TchiromaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tchiroma VPN',
      debugShowCheckedModeBanner: false,
      theme: buildTchiromaTheme(),
      home: const _RootScreen(),
    );
  }
}

enum _Stage { loading, activation, servers, connection }

class _RootScreen extends StatefulWidget {
  const _RootScreen();

  @override
  State<_RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends State<_RootScreen> with WidgetsBindingObserver {
  late final SupabaseService _supabase = SupabaseService();
  late final VpnEngineService _engine = VpnEngineService(_supabase);

  _Stage _stage = _Stage.loading;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _engine.addListener(_onEngineChanged);
    _restore();
  }

  Future<void> _restore() async {
    final saved = await _supabase.restoreSavedSession();
    if (!mounted) return;
    if (saved != null) {
      _engine.setSession(saved);
      setState(() => _stage = _Stage.servers);
      // Vérifie tout de suite auprès du panel (bloqué, supprimé, expiré...)
      _engine.syncNow();
    } else {
      setState(() => _stage = _Stage.activation);
    }
  }

  /// Quand le panel retire l'accès (code supprimé, réinitialisé...),
  /// on revient à l'écran d'activation avec un message.
  void _onEngineChanged() {
    final message = _engine.takeRevokedMessage();
    if (message == null || !mounted) return;
    setState(() => _stage = _Stage.activation);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 6)),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _engine.syncNow();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _engine.removeListener(_onEngineChanged);
    _engine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    switch (_stage) {
      case _Stage.loading:
        body = const Scaffold(
          body: TchiromaBackground(
            child: Center(
              child: CircularProgressIndicator(
                color: TchiromaColors.accentCyan,
              ),
            ),
          ),
        );
        break;
      case _Stage.activation:
        body = ActivationScreen(
          supabaseService: _supabase,
          vpnEngine: _engine,
          onActivated: () => setState(() => _stage = _Stage.servers),
        );
        break;
      case _Stage.servers:
        body = ServersScreen(
          supabaseService: _supabase,
          vpnEngine: _engine,
          onSelectServer: () => setState(() => _stage = _Stage.connection),
          onDeactivate: () => setState(() => _stage = _Stage.activation),
        );
        break;
      case _Stage.connection:
        body = ConnectionScreen(
          vpnEngine: _engine,
          onBack: () => setState(() => _stage = _Stage.servers),
        );
        break;
    }

    return PopScope(
      canPop: _stage != _Stage.connection,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _stage == _Stage.connection) {
          setState(() => _stage = _Stage.servers);
        }
      },
      child: body,
    );
  }
}
