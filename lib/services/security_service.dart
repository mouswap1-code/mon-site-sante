import 'package:flutter/services.dart';

/// Résultat d'une vérification de sécurité de l'environnement.
class SecurityVerdict {
  /// Raison du blocage (à afficher), ou null si tout va bien.
  final String? block;

  /// Le téléphone est rooté (information ; bloqué seulement en mode strict).
  final bool rooted;

  final String tag;

  const SecurityVerdict({this.block, this.rooted = false, this.tag = 'na'});

  bool get safe => block == null;
}

/// Pont vers les protections natives : détection de triche / injection /
/// capture, chiffrement de la configuration (Android Keystore), signature.
///
/// Rappel : rien n'est absolu sur un téléphone rooté, mais ces couches
/// bloquent les outils grand public (GameGuardian, Frida, capture de trafic,
/// lecteurs d'APK) et rendent le vol de configuration très difficile.
class SecurityService {
  static const MethodChannel _native = MethodChannel('com.tchiroma.vpn/engine');

  /// Niveau réglé depuis le panel : 0 = off, 1 = normal, 2 = strict.
  int level = 1;

  String? _signature;
  SecurityVerdict? _last;

  SecurityVerdict? get last => _last;

  /// Vérifie l'environnement. Ne lance jamais d'exception.
  Future<SecurityVerdict> check() async {
    try {
      final m = await _native.invokeMapMethod<String, dynamic>(
        'securityCheck',
        {'level': level},
      );
      final v = SecurityVerdict(
        block: m?['block'] as String?,
        rooted: m?['rooted'] == true,
        tag: '${m?['tag'] ?? 'na'}',
      );
      _last = v;
      return v;
    } catch (_) {
      // Pont natif indisponible : on n'empêche pas l'utilisateur de se connecter.
      const v = SecurityVerdict();
      _last = v;
      return v;
    }
  }

  /// Empreinte de signature de l'APK (SHA-256), pour que le panel repère un clone.
  Future<String> signature() async {
    if (_signature != null) return _signature!;
    try {
      _signature = await _native.invokeMethod<String>('appSignature') ?? '';
    } catch (_) {
      _signature = '';
    }
    return _signature!;
  }

  /// Chiffre une chaîne avec la clé de l'Android Keystore (null si impossible).
  Future<String?> encrypt(String plain) async {
    try {
      return await _native.invokeMethod<String>('secEncrypt', {'data': plain});
    } catch (_) {
      return null;
    }
  }

  /// Déchiffre une chaîne produite par [encrypt] (null si impossible).
  Future<String?> decrypt(String blob) async {
    try {
      return await _native.invokeMethod<String>('secDecrypt', {'data': blob});
    } catch (_) {
      return null;
    }
  }
}
