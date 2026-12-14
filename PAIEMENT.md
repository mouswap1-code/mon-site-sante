# KAMER VPN · Paiement, revendeurs et identifiant client (récapitulatif)

## Ce que fait le système

### Client
- **Acheter un forfait** (écran d'activation ou Profil) : il choisit un forfait et entre son numéro Orange. L'appli compose `#150*46*3848123*<prix>*2#`, et le client tape seulement son code secret.
- Le SMS « Paiement reussi » d'Orange arrive sur le téléphone marchand. **Sms Forwarder** l'envoie à Supabase, qui crédite tout seul :
  - **nouveau client** : un code est créé et activé sur son téléphone ;
  - **client existant** : les Go s'ajoutent et les jours sont prolongés.
- Si le VPN était connecté, il **se reconnecte tout seul** après le code de paiement.
- **« J'ai payé »** : si le SMS d'Orange n'arrive pas dans les 30 s, l'admin est prévenu sur Telegram et confirme dans le panel.
- **Paiement en retard** (téléphone marchand sans internet) : rien n'est perdu. Le paiement est crédité dès que le téléphone se reconnecte, grâce à l'heure réelle d'arrivée du SMS.

### Sécurité
- Seuls les SMS des expéditeurs Orange ou MoMo, **avec une référence de transaction**, peuvent créditer.
- Chaque référence ne sert qu'une fois.
- **Vérification du solde** : « Nouveau solde » doit valoir l'ancien solde + le montant reçu. Sinon le SMS est classé « ⚠️ Suspect » et rien n'est crédité.
- Le mot de passe SMS protège l'adresse qui reçoit les SMS. S'il a été vu par quelqu'un : Panel → Paiements → « Changer le mot de passe SMS », puis mets à jour Sms Forwarder.
- Les tables de paiement sont fermées : tout passe par des fonctions qui vérifient qui demande.

### Identifiant client permanent
- Il est calculé à partir de l'identifiant Android. Il ne change pas quand le client désinstalle l'appli, efface ses données ou son cache, ou installe une nouvelle version. Il change seulement après une réinitialisation d'usine.
- À la réinstallation, l'appli retrouve l'identifiant **et réactive le code** du client toute seule.
- ⚠️ **Signe toujours l'APK avec la même clé** (Build APK avec signature activée, mêmes secrets GitHub). Avec une autre clé, l'identifiant change.

### Revendeurs
- Chaque revendeur a un **code** (ex. `MOUST`), un **lien** et un **QR code** (dans sa page Paiements).
- **Commission à vie** : un client amené par un revendeur lui reste attaché. Tous ses achats et recharges lui rapportent, par défaut 50 F par Go vendu.
- **Versement** : dès que le seuil est atteint (par défaut 100 Go), il appuie sur « Demander mon versement ». Tu reçois un message Telegram, tu envoies l'argent, puis tu cliques « Payé ».

### Admin (Panel → Paiements)
- 🔔 **Paiements à confirmer** : cases à cocher et « Valider la sélection » pour plusieurs commandes d'un coup.
- **SMS à vérifier**, **Forfaits**, **Commandes**, **Revendeurs**, **Notifications Telegram**, **Réglages**.
- Un clic sur le bouton d'une notification Telegram ouvre directement la commande à confirmer.

## Installation

### 1. Supabase (SQL Editor → New query → coller tout → Run), dans l'ordre
`supabase_paiement_1.sql` → `_2` → `_3` → `_4` → `_5` → `_6` → `_7` → `_8`,
puis `supabase_telegram_A_NE_PAS_METTRE_SUR_GITHUB.sql`. Ce dernier envoie un message de test sur Telegram.
Tous ces fichiers peuvent être relancés sans risque.

### 2. GitHub, dépôt de l'appli (puis Build APK avec signature)
| Fichier | Action |
|---|---|
| `lib/screens/shop_screen.dart` | créer |
| `lib/services/singbox_config.dart` | créer (sing-box) |
| `native/com/Tchiroma VPN/VPN/SingBoxRunner.kt` | créer (sing-box) |
| `lib/main.dart` | remplacer |
| `lib/models/vpn_models.dart` | remplacer |
| `lib/services/supabase_service.dart` | remplacer |
| `lib/services/vpn_engine_service.dart` | remplacer |
| `lib/screens/activation_screen.dart` | remplacer |
| `lib/screens/profile_screen.dart` | remplacer |
| `lib/theme/kamer_design.dart` | remplacer |
| `native/MainActivity.kt.tpl` | remplacer |
| `native/com/Tchiroma VPN/VPN/TchiromaVpnService.kt` | remplacer |
| `native/com/Tchiroma VPN/VPN/XrayRunner.kt` | remplacer |
| `.github/workflows/build.yml` | remplacer |

### 3. GitHub, dépôt du panel
| Fichier | Action |
|---|---|
| `index.html` | remplacer (le grand fichier, le panel) |
| `r/index.html` | créer (la page du lien revendeur) |

### 4. Téléphone marchand : Sms Forwarder (F-Droid)
- Sender : `(?i)orange|momo|mtn`, avec « Sender is a regular expression » activé.
- URL, Headers, Payload : à copier depuis Panel → Paiements. Le payload se termine par `"p_received":"%receivedStamp%"}`.
- « Store failed messages for retry » activé, et batterie de l'appli sur « Aucune restriction ».

### 5. Panel → Paiements
- Forfaits : au moins un, avec ses serveurs cochés.
- Réglages : code USSD, ton numéro marchand, « Paiement activé », « Vérifier le solde ».
- Revendeurs : code, gain par Go et seuil de versement.
