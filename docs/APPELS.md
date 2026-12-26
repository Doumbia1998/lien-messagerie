# Appels audio et vidéo

Les appels 1 à 1 utilisent WebRTC. Le son et l'image sont chiffrés (DTLS-SRTP) et passent directement
d'un appareil à l'autre quand c'est possible. La signalisation (offre, réponse, candidats réseau) est
chiffrée de bout en bout avec les clés des utilisateurs avant de passer par le serveur.

Sur les réseaux mobiles (4G/5G) et certains Wi-Fi, la connexion directe est bloquée : il faut alors un
**relais TURN**. On utilise coturn, installé sur ton propre VPS. Le relais ne peut pas déchiffrer les appels.

## 1. Lancer coturn sur le VPS (une seule commande)

Génère un secret pour le relais (différent de `AXIS_ADMIN_TOKEN`) :

```bash
TURN_SECRET=$(openssl rand -hex 32); echo "$TURN_SECRET"   # note-le
```

Puis, dans le même terminal (remplace l'IP et le domaine si besoin) :

```bash
docker run -d --name axis-turn --restart unless-stopped --network host coturn/coturn:4.6 \
  -n --listening-port=3478 --fingerprint --use-auth-secret --static-auth-secret="$TURN_SECRET" \
  --realm=chat.axis-ml.com --external-ip=2.25.13.123 --min-port=49160 --max-port=49200 \
  --no-cli --no-tls --no-dtls --no-multicast-peers \
  --denied-peer-ip=0.0.0.0-0.255.255.255 --denied-peer-ip=10.0.0.0-10.255.255.255 \
  --denied-peer-ip=127.0.0.0-127.255.255.255 --denied-peer-ip=172.16.0.0-172.31.255.255 \
  --denied-peer-ip=192.168.0.0-192.168.255.255 --denied-peer-ip=169.254.0.0-169.254.255.255
```

Les adresses privées sont interdites pour que personne ne puisse utiliser le relais pour atteindre tes autres services.

## 2. Ouvrir les ports

- **Pare-feu Hostinger** (hPanel → VPS → Pare-feu), s'il est activé : autoriser
  `3478` en **UDP** et **TCP**, et `49160-49200` en **UDP**.
- Si `ufw` est actif sur le VPS :
  ```bash
  ufw allow 3478/udp && ufw allow 3478/tcp && ufw allow 49160:49200/udp
  ```

## 3. Indiquer le relais au serveur Axis Free (Coolify → Environment Variables)

| Variable | Valeur |
| --- | --- |
| `AXIS_TURN_SECRET` | le même secret que `TURN_SECRET` |
| `AXIS_TURN_URLS` | `turn:chat.axis-ml.com:3478?transport=udp,turn:chat.axis-ml.com:3478?transport=tcp` |
| `AXIS_STUN_URLS` | `stun:chat.axis-ml.com:3478` |

Puis **Redeploy**. Le serveur distribue des identifiants TURN valables 24 h à chaque utilisateur connecté
(`GET /api/turn`) : le secret ne quitte jamais le serveur.

## Limites actuelles

- Appels à deux uniquement (les appels de groupe viendront avec un serveur LiveKit).
- Un appel ne sonne que si l'app est ouverte chez la personne appelée (les notifications push viendront ensuite).

## Appels quand l'appli est fermée

Quand l'appli du destinataire est fermée, le serveur garde l'appel 60 secondes et réveille son téléphone
par Firebase (message prioritaire sans contenu). L'appli affiche alors un appel en plein écran avec sonnerie.

- **Téléphone gelé** : Android peut geler une appli en arrière-plan sans fermer sa connexion. Le serveur
  vérifie donc que le téléphone répond (ping, 3 s) ; sinon il le réveille aussi par Firebase, sans couper
  la connexion (un téléphone lent la garde). Les connexions muettes sont aussi coupées toutes les 20 s.
- **Confirmation de sonnerie** : l'appli de l'appelé confirme qu'elle a reçu l'invitation (`ringing`). Tant qu'elle
  ne l'a pas fait, le serveur garde les signaux de l'appel et les renvoie à chaque reconnexion (les doublons sont
  ignorés). L'appelant voit « Appel… », puis « Ça sonne… » à la confirmation.
- **Appel manqué** : si l'appelant raccroche avant cette confirmation, le serveur dépose un événement
  `missed-call` pour l'appelé et le réveille par Firebase (notification « Appel manqué »).
- **L'appelant n'abandonne pas** : il voit « Ça sonne… » pendant 60 s. Si le réveil échoue, une explication
  s'affiche sous « Ça sonne… » et l'appel sonne quand même dès que l'autre ouvre l'appli.
- **Diagnostic** : Espace propriétaire > Réglages montre si Firebase est activé et la dernière erreur de Google ;
  la liste des comptes montre qui a un téléphone inscrit (« réveil activé »).
- **Côté téléphone** : Outils > « Recevoir les appels appli fermée » guide l'utilisateur (batterie non optimisée,
  notifications, plein écran, réglages Samsung et autres marques).
- **iPhone (Safari)** : Apple ne permet pas à une page web de sonner comme un vrai appel quand elle est fermée.
  Sur iPhone, l'appel n'arrive que si Axis Free est ouverte dans Safari.

## Pendant l'appel (1.32.1)

- **Réseau perdu** : l'écran affiche « Reconnexion… » et l'appelant relance la connexion (ICE restart) toutes les 8 s.
  Sans retour du réseau au bout de 45 s, l'appel s'arrête. Il faut la 1.32.1 des deux côtés. Pas encore pour les groupes.
- **Android** : `CallAudio.kt` choisit la sortie du son (ne pas utiliser `Helper.setSpeakerphoneOn`, désactivé par
  LiveKit) et `CallService.kt` garde le micro quand l'écran s'éteint ou que l'on change d'appli.
- **Version web (iPhone)** : l'écran reste allumé (iOS 16.4 et plus), car Safari suspend la page quand l'iPhone se verrouille.

## Appels de groupe (1.14.7)

Les appels audio et vidéo de groupe n'ont besoin d'aucun serveur vidéo (LiveKit n'est pas nécessaire) :
chaque participant est relié directement à chacun des autres (maillage WebRTC), en passant par le relais
TURN si un pare-feu bloque. La signalisation utilise le même relais chiffré de bout en bout que les appels
à deux, avec des signaux préfixés `g-` (`g-invite`, `g-join`, `g-here`, `g-offer`, `g-answer`, `g-ice`,
`g-leave`, `g-decline`) que les anciennes versions ignorent. Entre deux participants, seul celui dont
l'identifiant est le plus petit fait l'offre, ce qui évite les offres croisées.

Chaque téléphone envoie sa vidéo à tous les autres : l'appel est limité à 8 personnes et la vidéo est en
640×480. Pour de plus grands groupes, il faudra passer par LiveKit (déjà utilisé pour les Lives).
