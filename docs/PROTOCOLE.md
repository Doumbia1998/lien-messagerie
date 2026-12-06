# Protocole de chiffrement d'Axis Free (v1)

Ce document décrit exactement ce que font l'app Flutter (`app/lib/crypto/e2ee.dart`) et le client de
référence Node (`server/client/axis-client.ts`). Les deux implémentations sont testées l'une contre l'autre
(`server/scripts/interop.ts` + `app/test/e2ee_test.dart`).

> ⚠️ Ce protocole n'a pas encore été audité par un expert indépendant. Il utilise uniquement des
> primitives standard, mais il n'offre pas encore la *confidentialité persistante* du protocole Signal
> ou de MLS (prévue en phase 4).

## Primitives

| Usage | Algorithme |
| --- | --- |
| Signature (identité) | Ed25519 |
| Échange de clés | X25519 |
| Dérivation de clé | HKDF-SHA256 |
| Chiffrement authentifié | ChaCha20-Poly1305 (IETF, nonce 12 octets aléatoire, tag 16 octets ajouté au chiffré) |
| Encodage | base64 standard avec `=` |

## Identité d'un appareil

Chaque appareil génère sur place :
- une paire **Ed25519** `IK` (identité, signature) ;
- une paire **X25519** `EK` (chiffrement).

Seules les clés publiques sont envoyées au serveur, avec `encSig = Sign(IK, "axis-enc-key-v1:" ‖ EK.pub)`.
Les clés privées restent dans le coffre sécurisé du système (Keychain, Keystore, Credential Manager, libsecret).

## Inscription et connexion (sans mot de passe)

1. Le propriétaire du serveur crée un code d'invitation (`POST /api/admin/invites`, protégé par `AXIS_ADMIN_TOKEN`).
2. `POST /api/register { invite, username, identityKey, encKey, encSig }` : le serveur vérifie `encSig`.
3. Connexion : `POST /api/auth/challenge { username }` renvoie un `nonce` valable 2 minutes, puis
   `POST /api/auth/login { username, nonce, signature = Sign(IK, "axis-login-v1:" ‖ nonce) }` renvoie un jeton de session.
   Sans la clé privée de l'appareil, impossible de se connecter.

## Message (privé ou groupe)

Pour envoyer `contenu` (JSON) dans la conversation `conv` :

```
id          = UUID v4
contentKey  = 32 octets aléatoires
ct          = AEAD(contentKey, nonce, JSON(contenu), aad = "axis-msg-v1|id|conv|sender")
eph         = nouvelle paire X25519 éphémère (une par message)
pour chaque destinataire r (sauf soi) :
    shared  = X25519(eph.priv, r.EK)
    wrapKey = HKDF-SHA256(ikm = shared, salt = eph.pub ‖ r.EK, info = "axis-wrap-v1|" ‖ r.id, 32 octets)
    keys[r.id] = { n, k = AEAD(wrapKey, n, contentKey, aad = "axis-wrap-v1|id") }
sig = Sign(IK, "axis-sig-v1|id|conv|sender|eph|nonce|ct")
```

Enveloppe envoyée à `POST /api/messages` :
`{ v:1, id, conv, sender, eph, nonce, ct, keys, sig }`.

Le serveur vérifie que l'expéditeur est membre de `conv` et que `sig` est valide, puis remet à chaque
membre une copie qui ne contient que **sa** clé enveloppée. Les enveloppes sont supprimées du serveur dès
l'accusé de réception.

Le destinataire vérifie `sig` avec la clé d'identité de l'expéditeur, recalcule `wrapKey`, récupère
`contentKey` puis déchiffre `ct`. Toute modification (contenu, expéditeur, conversation) fait échouer le déchiffrement.

## Contenus

```json
{ "type": "text", "text": "Bonjour", "ts": 1733300000000 }
{ "type": "image" | "video" | "audio" | "file", "name": "photo.jpg", "size": 123456,
  "blob": "<id serveur>", "key": "<clé 32 octets>", "nonce": "<nonce 12 octets>", "ts": ... }
```

Les pièces jointes sont chiffrées sur l'appareil avec une clé à usage unique (`AEAD(key, nonce, fichier)`),
envoyées à `POST /api/blobs`, et la clé ne voyage que dans le message chiffré.

Photos : avant l'envoi, l'appareil les réduit (1600 px au plus, JPEG qualité 80) et ajoute au contenu
`"w"`, `"h"` (dimensions, pour dessiner la bulle au bon format) et `"thumb"` (vignette JPEG de 32 px en base64,
moins de 1 Ko). La vignette est dans le message chiffré : le serveur ne la voit pas. Les anciens clients ignorent ces champs.
Côté réception, les pièces jointes déchiffrées sont gardées dans le cache privé de l'appli (500 Mo au plus).

## Story (statuts 24 h)

Une story est chiffrée comme un message, avec `conv = "status"` et une clé enveloppée pour l'auteur et chacun
de ses contacts (personnes avec qui il a une discussion privée). La photo ou la vidéo est chiffrée comme une
pièce jointe ; son identifiant est envoyé à part pour que le serveur puisse l'effacer.

```json
{ "type": "text", "text": "Bonjour", "bg": 4278882256, "ts": ... }
{ "type": "image" | "video", "name": "photo.jpg", "size": 123456, "blob": "<id>", "key": "...", "nonce": "...", "caption": "...", "ts": ... }
```

- `POST /api/statuses { envelope, blob? }` : le serveur vérifie la signature et retire les clés destinées à des non-contacts.
- `GET /api/statuses` : stories en ligne (les miennes avec `views`, `reactions`, `comments` ; celles des contacts avec `seen`, `myReaction`).
- `POST /api/statuses/:id/view`, `GET /api/statuses/:id/views` (auteur seulement, avec la réaction de chacun).
- `PUT /api/statuses/:id/reaction { emoji }` parmi ❤️ 👍 😂 😮 😢 🔥 👏 🙏 (vide pour retirer). La réaction est visible par le serveur.
- `POST /api/statuses/:id/comments { envelope }` : commentaire chiffré (`conv = "story-comment:<id>"`) pour l'auteur et le
  commentateur ; `GET` les rend à l'auteur (tous) ou au commentateur (les siens).
- `DELETE /api/statuses/:id`. Au bout de 24 h, la story, sa pièce jointe, ses vues, réactions et commentaires sont effacés.

## Espace de stockage

Chaque utilisateur a un espace (1 Go gratuit, réglable dans l'Espace propriétaire) qui compte tout ce qu'il
envoie : messages (taille chiffrée), pièces jointes (`POST /api/blobs`), médias importés de WhatsApp
(`x-axis-purpose: import`) et sauvegarde chiffrée des discussions (`PUT /api/me/history`). Au-delà, le serveur
répond `402` à tout nouvel envoi (les modifications et suppressions passent) ; la réception et les anciennes
discussions ne sont jamais bloquées. Les comptes abonnés aux alertes du propriétaire ne sont jamais bloqués.

`GET /api/me/storage` donne l'espace utilisé, le niveau (`ok`, `warn` ≥ 80 %, `critical` ≥ 95 %, `full`), les offres
(prix par mois, remise et prix par an) et le texte de paiement. `POST /api/me/storage/request`
(`{ plan, period: "month" | "year", payerName, payerPhone, reference }`) crée une demande ; les appareils du
propriétaire (`PUT /api/me/owner-alerts` avec le secret) reçoivent l'événement `storage-request` et un réveil
Firebase `owner`. Le propriétaire valide (`POST /api/admin/payments/:id/validate`, 30 jours ou 365 jours pour
un an) ou refuse (`.../reject`) ; `GET /api/admin/payments` donne le rapport et les totaux.

## Inscription et connexion par numéro

Avec les inscriptions libres, l'appli ne demande que le nom, le numéro et un mot de passe : le nom d'utilisateur
est créé tout seul. Le serveur ne garde que l'empreinte du numéro (`SHA-256("axis-phone-v1:" ‖ E.164)`).
`POST /api/backup/params` et `/api/backup/fetch` acceptent `phoneHash` à la place de `username`.

## Numéro de sécurité

`SHA-512("axis-safety-v1|" ‖ min(IK_A, IK_B) ‖ "|" ‖ max(IK_A, IK_B))` affiché en 12 groupes de 5 chiffres.
Deux personnes qui comparent ce numéro détectent une éventuelle substitution de clés par le serveur.

## Ce que le serveur voit

| Le serveur voit | Le serveur ne voit pas |
| --- | --- |
| Noms d'utilisateur, clés publiques | Le texte des messages |
| Qui est membre de quel groupe, noms des groupes | Les photos, vidéos, documents, vocaux |
| Qui envoie un message à quelle conversation, et quand | Les clés privées |
| Taille des messages et des fichiers | |
| Qui a publié une story, qui l'a vue, les réactions (❤️ 👍…) | Le contenu des stories et des commentaires |

## Limites connues (prévues dans les phases suivantes)

- Pas de confidentialité persistante : si la clé privée d'un appareil est volée, les anciens messages
  interceptés peuvent être déchiffrés. Passage à MLS ou Signal en phase 4.
- Un seul appareil par compte ; perdre l'appareil = perdre le compte (sauvegarde chiffrée en phase 4).
- Les noms de groupe sont visibles par le serveur.
- Le serveur pourrait ajouter un faux membre à un groupe : l'app affiche la liste des membres, et le numéro
  de sécurité permet de vérifier chaque personne.
