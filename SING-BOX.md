# Moteur sing-box : intégration dans KAMER VPN

## Ce qui passe par sing-box

| Type du panel | Avant | Maintenant |
|---|---|---|
| V (V2Ray / Xray) | Xray | sing-box (le JSON Xray est converti). Xray reste en secours |
| Y (Hysteria) | non disponible | sing-box, Hysteria 2 (Hysteria 1 si `hysteriaVersion` = 1) |
| U (UDP) | non disponible | sing-box, Hysteria 1 (« UDP Custom ») |
| SB (nouveau) | — | sing-box : lien `vless://` `vmess://` `trojan://` `ss://` `hy2://` `hysteria://` `tuic://` `anytls://` ou JSON sing-box |
| D, S, P, WS, RT (SSH + payload) | moteur SSH maison | inchangé (sing-box ne gère pas les payloads) |
| L (SlowDNS), H (SSH + proxy) | non disponible | toujours non disponible |

## Fichiers modifiés ou ajoutés

**Appli Flutter**
- `lib/services/singbox_config.dart` (nouveau) : lecture des liens, conversion du JSON Xray, champs Hysteria/UDP du panel.
- `lib/services/vpn_engine_service.dart` : envoie `engine: singbox` au service natif.
- `lib/models/vpn_models.dart` : type `SB`, champs `sbConfig`, `hysteriaObfs`, `hysteriaVersion`.
- `lib/theme/kamer_design.dart` : couleur du protocole sing-box.

**Natif Android**
- `native/.../SingBoxRunner.kt` (nouveau) : lance le binaire sing-box et ouvre le proxy local 127.0.0.1:10808. hev-socks5-tunnel y envoie le trafic, comme pour Xray.
- `native/.../TchiromaVpnService.kt` : moteur `singbox`, surveillance et arrêt. Xray prend le relais si sing-box manque ou refuse la config.

**GitHub Actions** (`.github/workflows/build.yml`)
- Compile sing-box `v1.14.4` (variable `SINGBOX_VERSION`) pour arm64 et arm32, avec `with_quic,with_utls`. Le binaire est placé dans `jniLibs/*/libsingbox.so`.
- Si la compilation échoue, l'APK est quand même construit (avertissement dans le journal).

**Panel**
- Nouveau type « sing-box (lien ou JSON) », avec vérification du lien ou du JSON.
- Hysteria : nouveaux champs `hysteriaObfs` (mot de passe salamander) et `hysteriaVersion` (1 ou 2, vide = 2).

## Points à vérifier sur un vrai téléphone
- `udpbuffer` : une valeur inférieure à 65536 est comptée en Ko, une valeur plus grande en octets.
- Hysteria / UDP : le certificat n'est pas vérifié (même comportement qu'avant).
- Le fichier de config sing-box est supprimé dès que le moteur a démarré.
