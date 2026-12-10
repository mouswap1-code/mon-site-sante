import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Informations de l'application (nom, développeur, liens de contact).
/// Modifiez ce fichier pour changer le nom ou les liens partout dans l'appli.
class AppInfo {
  static const String name = 'KAMER VPN';
  static const String developer = 'Moustapha';
  static const String version = '1.0.0';

  static const String whatsappUrl =
      'https://chat.whatsapp.com/E3cCq5lOFD1Hfjorf4GW5n?s=cl&p=a&iam=2';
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
}
