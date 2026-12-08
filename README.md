<p align="center"><img src="docs/logo.png" alt="Axis Free" width="220"></p>

# Axis Free

Messagerie **chiffrée de bout en bout** et **auto-hébergée** : discussions privées et de groupe, photos,
vidéos, documents, et bientôt notes vocales et appels. Le serveur t'appartient et ne peut lire aucun message.

| Plateforme | Format | Coût |
| --- | --- | --- |
| Android | APK à installer directement | Gratuit |
| Windows, macOS, Linux | Application de bureau | Gratuit |
| iPhone, iPad, navigateur | Application web installable (PWA) servie par ton serveur | Gratuit |

## État du projet (MVP, phase 1)

- [x] Comptes sur invitation du propriétaire, connexion sans mot de passe par signature de l'appareil
- [x] Discussions privées chiffrées de bout en bout
- [x] Groupes : créer, ajouter et retirer des membres, code d'invitation, rejoindre, quitter
- [x] Photos, vidéos, documents et fichiers audio chiffrés (50 Mo max par défaut)
- [x] Numéro de sécurité pour vérifier un contact
- [x] Story : photo, vidéo ou texte visible 24 h par les contacts, réactions (❤️ 👍 …), commentaires, liste des vues
- [x] Filtres des discussions : Tout, Non lues, Favoris, Groupes et listes personnalisées, recherche
- [x] Livraison instantanée (WebSocket) et file d'attente hors ligne, supprimée après réception
- [x] Traduction des messages sur le téléphone Android, gratuite et hors ligne (français, anglais, arabe…), sans rien envoyer en ligne
- [ ] Notes vocales enregistrées dans l'app (phase 2)
- [x] Appels audio et vidéo à deux, chiffrés (WebRTC + relais TURN coturn) : voir [docs/APPELS.md](docs/APPELS.md)
- [ ] Appels de groupe (LiveKit)
- [ ] Confidentialité persistante (MLS ou Signal), plusieurs appareils, sauvegarde chiffrée (phase 4)
- [x] Notifications push (Android, via Firebase)
- [x] Publication programmée : messages et annonces des commerçants (photos, texte, prix) envoyés seuls à l'heure choisie, en Story et en message privé aux contacts cochés ; limite par jour, et chacun peut couper les annonces d'un commerçant
- [x] Axis Store (bêta) : boutiques validées par le propriétaire, produits vérifiés avant publication, catégories, panier, avis, signalement ; paiement Mobile Money en pause (Espace propriétaire > Paiements)
- [x] Version bêta : paiements (stockage, Business) fermés par défaut, 1 Go gratuit pour tous ; le propriétaire les ouvre dans Espace propriétaire > Paiements

Le fonctionnement du chiffrement est décrit dans [docs/PROTOCOLE.md](docs/PROTOCOLE.md).

## Structure

```
server/   Serveur Node.js (Fastify + SQLite) : relais de données chiffrées, groupes, fichiers
app/      Application Flutter : Android, iOS, Windows, macOS, Linux, web
deploy/   Configuration Caddy (HTTPS automatique)
docs/     Protocole de chiffrement, logo
```

## Installer le serveur (environ 15 minutes)

Il te faut un serveur Linux (VPS à 5–20 €/mois) avec Docker, et un nom de domaine qui pointe vers lui.

> Ton VPS utilise déjà **Coolify** ? Suis plutôt [docs/COOLIFY.md](docs/COOLIFY.md).

```bash
git clone https://github.com/Doumbia1998/lien-messagerie.git axis && cd axis
cp .env.example .env
nano .env                      # renseigne AXIS_DOMAIN et AXIS_ADMIN_TOKEN (openssl rand -hex 24)
docker compose up -d --build
```

Le serveur est alors disponible en HTTPS sur ton domaine. Il sert aussi la version web de l'app.

### Inviter quelqu'un

Seul le propriétaire (qui connaît `AXIS_ADMIN_TOKEN`) peut créer des comptes :

```bash
curl -X POST -H "Authorization: Bearer $AXIS_ADMIN_TOKEN" https://chat.mondomaine.com/api/admin/invites
# => {"code":"..."}   à envoyer à la personne, valable une fois
```

Lister ou supprimer des comptes : `GET /api/admin/users`, `DELETE /api/admin/users/<id>` (même en-tête).

### Sauvegarde

Toutes les données sont dans le volume Docker `axis-data` (base SQLite + fichiers chiffrés).
Le contenu des messages n'est de toute façon lisible que sur les appareils.

## Installer l'app

- **Android** : télécharge `AxisFree-android.apk` depuis l'onglet *Releases* du dépôt, autorise
  « Installer des applications inconnues », puis ouvre le fichier.
- **Windows / macOS / Linux** : télécharge l'archive correspondante dans *Releases* et lance `axis`.
  (Sans certificat payant, Windows et macOS affichent un avertissement « éditeur inconnu » la première fois.)
- **iPhone / iPad** : ouvre l'adresse de ton serveur dans **Safari**, touche *Partager* puis
  *Sur l'écran d'accueil*. L'app s'ouvre ensuite comme une application normale.

Au premier lancement : adresse du serveur, code d'invitation, nom d'utilisateur. Les clés sont créées sur l'appareil.

## Construire les versions

Chaque envoi sur `main` construit automatiquement (et gratuitement) toutes les versions avec GitHub Actions.
Pour publier une version téléchargeable :

```bash
git tag v0.1.0 && git push --tags
```

### Signature Android (à faire une fois)

Pour que les mises à jour de l'APK s'installent par-dessus l'ancienne version, il faut toujours la même clé :

```bash
keytool -genkey -v -keystore axis-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias axis
base64 -w0 axis-release.jks   # à copier dans le secret GitHub ANDROID_KEYSTORE_BASE64
```

Ajoute aussi les secrets `ANDROID_KEYSTORE_PASSWORD` et `ANDROID_KEY_ALIAS` (= `axis`) dans
*Settings → Secrets and variables → Actions*. Garde le fichier `.jks` en lieu sûr : le perdre empêche les mises à jour.

## Développement

```bash
# Serveur (Node.js 22.18 ou plus récent)
cd server && npm install && npm test
AXIS_ADMIN_TOKEN=un-secret-de-test-assez-long npm run dev

# App (Flutter 3.50)
cd app && flutter pub get && flutter test && flutter run
```

## Sécurité : à savoir

- Le protocole n'a **pas encore été audité** par un expert indépendant. Ne le présente pas comme
  « sécurité totale » au public avant un audit.
- Le serveur voit les métadonnées (qui parle à qui, quand), mais seul toi, propriétaire, y as accès.
- Perdre son appareil ou se déconnecter efface les clés : le compte ne peut plus être utilisé (sauvegarde en phase 4).
