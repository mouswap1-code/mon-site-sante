import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Informations de l'application (nom, développeur, liens de contact).
/// Modifiez ce fichier pour changer le nom ou les liens partout dans l'appli.
class AppInfo {
  static const String name = 'KAMER VPN';
  static const String developer = 'WAP';
  static const String version = '1.0.0';

  /// Lien de la chaîne WhatsApp. Valeur par défaut ; elle est remplacée au
  /// démarrage par celle définie dans le panel (app_config → whatsapp_url).
  static String whatsappUrl =
      'https://whatsapp.com/channel/0029VbESLqQE50UrnwABYe1w';
  static const String telegramUrl = 'https://t.me/moustvpn';

  static const MethodChannel _channel = MethodChannel('com.tchiroma.vpn/engine');

  /// Ouvre un lien dans WhatsApp / Telegram / le navigateur.
  static Future<void> openLink(BuildContext context, String url) async {
    try {
      await _channel.invokeMethod<bool>('openUrl', {'url': url});
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: url));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Impossible d\'ouvrir le lien : il a été copié.'),
          ),
        );
      }
    }
  }

  /// Télécharge la mise à jour et lance l'installation, sans passer par le navigateur.
  /// Le téléchargement se fait via le gestionnaire Android (reprise automatique
  /// sur mauvaise connexion) ; l'installation démarre toute seule à la fin.
  static Future<bool> downloadAndInstall(String url) async {
    try {
      final ok = await _channel.invokeMethod<bool>('downloadAndInstall', {'url': url});
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Progression du téléchargement en cours : { status, progress (0-100) }.
  /// status : 'running', 'paused', 'done', 'failed', 'idle' ou 'error'.
  static Future<Map<String, dynamic>> downloadProgress() async {
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>('downloadProgress');
      return r ?? {'status': 'idle', 'progress': 0};
    } catch (_) {
      return {'status': 'error', 'progress': 0};
    }
  }
}
