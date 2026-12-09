# Lives (diffusion en direct)

Une personne lance un Live depuis l'onglet **Story** : ses contacts (les personnes avec qui elle a une discussion)
sont prévenus, regardent, commentent et envoient des cœurs. Un compteur affiche le nombre de spectateurs.
**Rien n'est enregistré** : la vidéo passe en direct et n'est gardée nulle part.

La vidéo passe par **LiveKit**, un serveur vidéo open source installé sur le même VPS, à côté d'Axis Free.
Axis Free garde le contrôle : il donne les autorisations d'entrer, compte les spectateurs et applique l'offre Live.

## Offre Live

- Live gratuit : **50 spectateurs** au maximum.
- Quand le 51e essaie d'entrer, il voit « Ce Live est complet ». Le diffuseur est prévenu (« Limite de spectateurs atteinte »)
  avec le bouton **Voir l'offre Live**.
- Offre Live : **2 000 FCFA par mois**, ou **un an avec 10 % de remise** (21 600 FCFA au lieu de 24 000, calculé tout seul).
  Avec l'offre, jusqu'à **300 spectateurs** (réglable selon la puissance du VPS) et le **Live public** :
  visible par tous les utilisateurs d'Axis Free, qui sont prévenus qu'un Live commence. Sans l'offre, un Live est visible par les contacts seulement.
- Paiement : même parcours que le stockage (demande, notification avec sonnerie pour le propriétaire, validation dans
  **Espace propriétaire > Paiements**). Il respecte l'interrupteur **Paiements ouverts** : en bêta, l'offre affiche
  « Pas disponible pour le moment ».
- Prix, remise et nombres de spectateurs : **Espace propriétaire > Réglages > Lives**.

## Installer LiveKit avec Coolify

1. **DNS** : ajoute un enregistrement `A` `live` vers l'IP du VPS (ex. `live.axis-ml.com`).
2. **Clés** : sur le VPS, crée une clé et un secret :
   ```bash
   echo "API$(openssl rand -hex 6)"   # clé, ex. API3f9a1c2b7d4e
   openssl rand -hex 32               # secret (64 caractères)
   ```
3. **Coolify** → ton projet → **+ New** → **Docker Compose Empty**, colle le contenu de
   [`deploy/livekit/docker-compose.yml`](../deploy/livekit/docker-compose.yml), enregistre.
4. Dans la ressource LiveKit :
   - **Environment Variables** : `LIVEKIT_API_KEY` = la clé, `LIVEKIT_API_SECRET` = le secret.
   - **Domains** du service `livekit` : `https://live.axis-ml.com:7880`
     (le `:7880` dit à Coolify vers quel port du conteneur envoyer ; le public utilise le 443 normal).
   - **Deploy**.
5. **Pare-feu du VPS** (et celui de l'hébergeur s'il y en a un) : ouvre
   - `7881/tcp`
   - `7882/udp`

   Exemple avec ufw : `ufw allow 7881/tcp && ufw allow 7882/udp`.
   Ces ports ne passent pas par Traefik : ils transportent la vidéo directement. Ils n'entrent pas en conflit avec coturn (3478).
6. Vérifie : `https://live.axis-ml.com` doit afficher `OK`.
7. **Ressource Axis Free** → **Environment Variables**, ajoute :
   - `AXIS_LIVEKIT_URL` = `wss://live.axis-ml.com`
   - `AXIS_LIVEKIT_KEY` = la même clé
   - `AXIS_LIVEKIT_SECRET` = le même secret

   puis **Redeploy**. Dans l'appli, **Espace propriétaire > État du serveur** affiche « Lives (LiveKit) : Activé ».

Sans ces variables, Axis Free fonctionne comme avant et l'onglet Story indique que les Lives sont à activer.

## Capacité

Chaque spectateur reçoit la vidéo (environ 1 à 1,5 Mbit/s). 50 spectateurs demandent donc environ 75 Mbit/s en sortie,
300 spectateurs environ 450 Mbit/s. Vérifie le débit et le trafic mensuel inclus dans l'offre de ton VPS, et baisse
le nombre de spectateurs de l'offre Live dans l'Espace propriétaire si besoin.

## Invités (écran partagé)

Pendant un Live, le diffuseur peut inviter un spectateur à passer en direct avec lui (bouton **Inviter**), et un
spectateur peut demander à monter (le diffuseur accepte ou refuse). 3 invités au plus en même temps : l'écran est
partagé entre le diffuseur et ses invités. Seul un invité accepté reçoit le droit de diffuser (caméra et micro
seulement) ; quand il est retiré, Axis Free le lui retire aussi dans LiveKit.

Chaque invité envoie aussi sa vidéo à tous les spectateurs : avec 3 invités, la sortie du serveur LiveKit est
environ 4 fois plus grande qu'avec le diffuseur seul.
