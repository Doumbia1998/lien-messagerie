# Installer Axis Free avec Coolify

À utiliser si ton VPS fait déjà tourner Coolify (son proxy Traefik occupe les ports 80 et 443).
Ne lance pas `docker compose up` dans ce cas : Coolify gère le HTTPS et le domaine.

1. **DNS** : un enregistrement `A` `chat` vers l'IP du VPS (ex. `chat.axis-ml.com`).
2. **Clé d'accès au dépôt privé** : Coolify → *Keys & Tokens* → *Private Keys* → *+ Add* → *Generate new ED25519 SSH Key*, enregistre.
   Copie la **clé publique**, puis sur GitHub : dépôt → *Settings* → *Deploy keys* → *Add deploy key* (lecture seule).
3. **Nouvelle ressource** : Coolify → ton projet → *+ New* → *Private Repository (with Deploy Key)* → choisis la clé.
   - Repository : `git@github.com:Doumbia1998/lien-messagerie.git`, branche **`deploy`**
   - Build Pack : **Dockerfile**
   - Base Directory : `/`
   - Dockerfile Location : **`/server/Dockerfile.prebuilt`**

   La branche `deploy` est mise à jour automatiquement par GitHub à chaque modification de `main`,
   avec l'app web déjà compilée. Le VPS n'a donc rien de lourd à construire (moins de 1 minute, peu de mémoire).
   Si ton VPS a plus de 4 Go de mémoire libre, tu peux utiliser la branche `main` avec `/server/Dockerfile`.
   - Ports Exposes : `8080`
4. **Configuration** de la ressource :
   - Domains : `https://chat.axis-ml.com`
   - Environment Variables : `AXIS_ADMIN_TOKEN` = un secret long (`openssl rand -hex 24`), `AXIS_MAX_UPLOAD_MB` = `50`
   - Persistent Storage : *+ Add* → *Volume* → nom `axis-data`, destination `/data`
5. **Deploy**. La première construction prend 5 à 15 minutes (elle compile la version web).
6. Vérifie : `https://chat.axis-ml.com/health` doit afficher `{"ok":true}`.

Créer une invitation (sur le VPS ou n'importe où) :

```bash
curl -X POST -H "Authorization: Bearer TON_AXIS_ADMIN_TOKEN" https://chat.axis-ml.com/api/admin/invites
```

Mises à jour : bouton *Redeploy* dans Coolify (ou active *Auto Deploy* avec un webhook GitHub).

Ressources du serveur : Espace propriétaire › Réglages › « Ressources du serveur » (processeur, mémoire, disque,
trafic du mois, utilisateurs actifs, et quand passer à l'offre Hostinger suivante). L'offre KVM est devinée d'après
la mémoire du VPS ; pour la fixer, ajoute la variable `AXIS_VPS_PLAN` (par exemple `KVM 2`) puis **Redeploy**.

## Notifications quand l'appli est fermée (Firebase, facultatif)

1. Console Firebase → ⚙️ Paramètres du projet → **Comptes de service** → **Générer une nouvelle clé privée** (fichier JSON, secret).
2. Transforme ce fichier en une seule ligne base64 (le plus sûr : rien ne peut casser la clé privée) :
   - Mac / Linux : `base64 -w0 fichier.json` (sur Mac : `base64 -i fichier.json`)
   - Windows (PowerShell) : `[Convert]::ToBase64String([IO.File]::ReadAllBytes("fichier.json"))`
   Le JSON brut marche aussi : le serveur accepte les deux.
3. Coolify → Axis Free → **Environment Variables** → ajoute `AXIS_FCM_SERVICE_ACCOUNT` (exactement ce nom), colle la valeur, coche « Is Literal » si Coolify le propose, **Save**.
   La variable doit être disponible à l'exécution (*Runtime*), pas seulement à la construction (*Build*).
4. **Redeploy** (un simple *Restart* ne prend pas toujours les nouvelles variables). Le journal doit afficher « Notifications Firebase activées (projet axis-free) ».
5. Vérification dans l'appli : Outils > Espace propriétaire > Réglages > « Réveil des téléphones (Firebase) » doit être vert. S'il est rouge, la raison exacte est écrite dessous.

Le fichier doit venir du projet Firebase de l'appli (`axis-free`) ; sinon Google refuse les réveils (erreur `SENDER_ID_MISMATCH`).

Google ne reçoit qu'un signal « réveille-toi » (type message ou appel), jamais le contenu, l'expéditeur ni le nom.

## Lives (facultatif)

Les Lives utilisent un serveur vidéo LiveKit à installer à côté d'Axis Free (domaine `live.…`, ports `7881/tcp` et `7882/udp`).
Étapes : [docs/LIVES.md](LIVES.md).
