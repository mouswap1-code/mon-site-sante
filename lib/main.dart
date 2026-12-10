import 'package:flutter/material.dart';

import 'config/app_info.dart';
import 'screens/activation_screen.dart';
import 'screens/connection_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/servers_screen.dart';
import 'models/vpn_models.dart';
import 'services/supabase_service.dart';
import 'services/vpn_engine_service.dart';
import 'theme/kamer_design.dart';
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
      title: AppInfo.name,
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
    // L'écran de démarrage reste affiché au moins 1,5 s.
    final results = await Future.wait<dynamic>([
      _supabase.restoreSavedSession(),
      Future<void>.delayed(const Duration(milliseconds: 1500)),
    ]);
    final saved = results[0] as ClientSession?;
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
        body = const SplashView();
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
          onOpenProfile: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ProfileScreen(
                supabaseService: _supabase,
                vpnEngine: _engine,
                onLoggedOut: () => setState(() => _stage = _Stage.activation),
              ),
            ),
          ),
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


/// Écran de démarrage : logo, nom de l'application et développeur.
class SplashView extends StatefulWidget {
  const SplashView({super.key});

  @override
  State<SplashView> createState() => _SplashViewState();
}

class _SplashViewState extends State<SplashView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fade = CurvedAnimation(parent: _c, curve: Curves.easeOut);
    return Scaffold(
      backgroundColor: TchiromaColors.background,
      body: SizedBox.expand(
        child: TchiromaBackground(
          child: SafeArea(
            child: SizedBox(
              width: double.infinity,
              child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Spacer(flex: 3),
              FadeTransition(
                opacity: fade,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.85, end: 1).animate(fade),
                  child: Column(
                    children: [
                      // Blason avec halo doré (comme la maquette « Logo »)
                      Container(
                        width: 260,
                        height: 230,
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(
                          gradient: RadialGradient(
                            radius: 0.55,
                            colors: [Color(0x59F0BE5A), Color(0x00F0BE5A)],
                          ),
                        ),
                        child: const KvLogo(width: 150),
                      ),
                      const SizedBox(height: 22),
                      KvGoldText(AppInfo.name, style: Kv.c(32, ls: 4)),
                      const SizedBox(height: 8),
                      const Text(
                        'Internet rapide et sécurisé',
                        style: TextStyle(
                          fontSize: 14,
                          color: TchiromaColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 36),
              const SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(
                  strokeWidth: 2.6,
                  color: TchiromaColors.accentCyan,
                ),
              ),
              const Spacer(flex: 4),
              FadeTransition(
                opacity: fade,
                child: const Column(
                  children: [
                    Text(
                      'Développé par',
                      style: TextStyle(
                        fontSize: 12,
                        color: TchiromaColors.textSecondary,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      AppInfo.developer,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: TchiromaColors.accentCyan,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Version ${AppInfo.version}',
                      style: TextStyle(
                        fontSize: 11,
                        color: TchiromaColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 28),
            ],
          ),
            ),
          ),
        ),
      ),
    );
  }
}
