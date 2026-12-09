# TCHIROMA VPN (Client Mobile)

Application VPN cliente Flutter (Android & iOS) conçue pour fonctionner avec le panel d'administration **Tchiroma VPN** sur Supabase.

## Arborescence du projet

```text
lib/
├── main.dart
├── models/
│   └── vpn_models.dart
├── screens/
│   ├── activation_screen.dart
│   ├── connection_screen.dart
│   └── servers_screen.dart
├── services/
│   ├── supabase_service.dart
│   └── vpn_engine_service.dart
└── theme/
    └── tchiroma_theme.dart
```

## Fonctionnalités implémentées

1. **Activation par code (`TCH-XXXXXXXXXXXX`)** :
   - Vérification sur Supabase (`codes` : `actif`, `is_used`, `expires_at`).
   - Liaison automatique à l'identifiant unique de l'appareil (`device_activated_id` + table `devices`).
   - Mode démo intégré (`TCH-DEMO2025`) pour tester le flux hors ligne.
2. **Liste des serveurs autorisés** :
   - Récupération des configurations associées au code (`configs` JSONB + table `servers`).
   - Affichage du drapeau, du protocole (`SSH`, `V2Ray`, `SlowDNS`, `Hysteria`, `WebSocket`, `UDP`), du quota et de l'expiration.
3. **Générateur de configuration & Tunnel VPN** :
   - Génération dynamique du payload SSH, JSON V2Ray, config SlowDNS ou Hysteria/UDP selon le type du serveur.
   - Pont natif prêt pour `VpnService` Android / `NEPacketTunnelProvider` iOS via `MethodChannel('com.tchiroma.vpn/engine')` avec moteur de secours intégré pour validation complète.
4. **Télémétrie & Sécurité** :
   - Vérification de `bloque = false` et du quota avant connexion.
   - Synchronisation périodique toutes les 60 secondes vers Supabase (`UPDATE devices SET last_seen, data_used_gb`).
   - Kill Switch automatique en cas de coupure tunnel ou blocage distant.
