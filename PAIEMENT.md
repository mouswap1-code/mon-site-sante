# Paiement Orange Money dans l'appli KAMER VPN

## Comment ça marche
1. Dans l'appli, le client choisit un forfait, entre son numéro Orange et appuie sur « Payer ».
2. L'appli compose elle-même `#150*46*3848123*<prix>*2#`. Le client tape seulement son code secret.
3. Orange t'envoie le SMS « Paiement reussi par … Reference de la transaction : … Montant net credite : … ».
4. L'appli « SMS to URL Forwarder », installée sur ton téléphone marchand, envoie ce SMS à Supabase.
5. Supabase retrouve la commande (même montant, puis le nom du client s'il y a plusieurs commandes) et crédite tout seul les Go et les jours :
   - nouveau client : un code est créé et activé sur son téléphone ;
   - client existant : les Go s'ajoutent et les jours sont prolongés.

## Installation (une seule fois)
1. **Supabase** : SQL Editor > New query > colle `supabase_paiement.sql` > Run.
2. **GitHub** : mets en ligne les fichiers modifiés, puis lance « Build APK ».
3. **Panel** : remplace `index.html`, puis ouvre la page **Paiements** :
   - ajoute tes forfaits (prix, Go, jours, serveurs) ;
   - dans les réglages, vérifie le code USSD et mets ton numéro marchand, puis active le paiement ;
   - copie les valeurs du bloc « Appli de transfert de SMS ».
4. **Téléphone marchand** : installe « SMS to URL Forwarder » depuis F-Droid et crée une règle :
   - Sender : `(?i)orange|momo|mtn`, avec « Sender is a regular expression » coché ;
   - URL, Headers et Payload : copiés depuis le panel ;
   - désactive l'économie de batterie pour cette appli et garde internet allumé.
5. **Test** : achète le forfait le moins cher avec un autre numéro. Les Go doivent arriver en quelques secondes.

## Sécurité
- Les SMS qui ne viennent pas d'Orange ou de MoMo sont ignorés. Un SMS sans référence de transaction ne crédite jamais rien.
- Chaque référence de transaction ne sert qu'une fois.
- Si deux clients paient le même montant au même moment et que le nom ne suffit pas à les départager, le SMS va dans « SMS à vérifier » du panel. Tu choisis alors la bonne commande en un clic.
- Utilise ce code marchand **uniquement** pour le VPN : tout paiement reçu dessus est relié à une commande.

## Revendeurs (commission à vie)
- **Panel > Paiements > Revendeurs > Ajouter** : choisis le compte du revendeur, son code (ex. `MOUST`), son gain par Go (ex. 50 F) et un pourcentage si tu veux, puis le seuil de versement (ex. 100 Go).
- **Commission à vie** : un client amené par un revendeur (lien, QR code ou code tapé) lui reste attaché. Tous ses achats et toutes ses recharges lui rapportent sa commission, même s'il ne retape pas le code. Les clients que le revendeur a créés lui-même dans le panel lui rapportent aussi quand ils rechargent dans l'appli. Un autre revendeur ne peut pas les lui prendre.
- **Forfait illimité** : renseigne « Go comptés au revendeur » (ex. 20) dans le forfait. Sinon, seul le pourcentage compte.
- **Lien et QR code** : chaque revendeur les trouve dans sa page Paiements, avec un bouton « Partager sur WhatsApp ». Le lien ouvre l'appli avec la boutique et son code déjà remplis. Si l'appli n'est pas installée, le code est gardé et rempli tout seul après l'installation.
- **Versement** : quand le revendeur a vendu le nombre de Go prévu (ex. 100 Go = 5 000 F), il appuie sur « Demander mon versement ». La demande apparaît chez toi. Tu envoies l'argent par OM ou MoMo au numéro indiqué, puis tu cliques « Payé » et tu colles la référence. Le revendeur voit « Reçu ».
- **Versement automatique** : ce n'est pas possible avec un code marchand Orange, car il ne permet pas d'envoyer de l'argent depuis un programme. Ça deviendra possible avec un compte NotchPay ou Fapshi, qui ont une API de versement.
- **Page du lien** : `r/index.html` dans le dépôt du panel, accessible à l'adresse `https://kamer.moustwap.eu.cc/r/?c=CODE`. Le lien de téléchargement de l'APK se change en haut du script de cette page (`DOWNLOAD_URL`).
