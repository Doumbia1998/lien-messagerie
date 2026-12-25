<!-- Journal réservé au propriétaire (Espace propriétaire › Journal technique).
     Garder identique à ownerNewsReleases dans app/lib/ui/whats_new.dart. Jamais montré aux utilisateurs. -->
# Journal technique d'Axis Free

## 1.32.1

- **Appels coupés** : accept() n'annulait pas la minuterie de sonnerie de 60 s : l'appelé coupait l'appel décroché 60 s après le début de la sonnerie. Réseau perdu : l'appelant relance la connexion (ICE restart, signal reoffer avec restart et seq) pendant 45 s au lieu de raccrocher tout de suite (appels à deux seulement). Android : service CallService de type microphone et écran allumé pendant l'appel. Version web : Screen Wake Lock. Play Store : déclarer l'usage du service de premier plan « microphone » (appels) dans la Play Console.
- **Haut-parleur Android** : livekit_client désactive au démarrage la gestion audio de flutter_webrtc (setAudioSessionManagementEnabled(false)) : Helper.setSpeakerphoneOn ne faisait plus rien depuis l'ajout des Lives (1.13.0). La sortie du son est maintenant gérée par CallAudio.kt (setCommunicationDevice sur Android 12 et plus, isSpeakerphoneOn avant), avec casque et capteur de proximité. La tonalité d'attente ne remet plus le mode audio normal pendant l'appel.

## 1.32.0

- **Cotisations du grin** : Nouveau module server/src/cotisations.ts : tables cotisations (groupe, type, titre, bénéficiaire, collecteur, date, montant conseillé, statut, rappels envoyés) et cotisation_payments (qui, combien, noté par qui). Données en clair sur le serveur (nécessaire pour les calculs et les rappels), messages toujours chiffrés. Routes /api/conversations/:id/cotisations, /api/cotisations (+ /:id, /payments/:userId, /remind une fois par heure, /close). Rappels automatiques chaque minute : 3 jours avant (non-payés), veille et 3 h avant (tout le groupe). Événement « cotisation » et nouveau réveil push « cotisation » (Android et Web Push). Faire Redeploy dans Coolify.

## 1.31.0

- **Indicateur « écrit… » / « enregistre un vocal… »** : Nouvelle trame WebSocket éphémère { type: 'typing', conv, state: typing | recording | idle } : le serveur vérifie que l'auteur est membre et la relaie aux autres membres connectés, sans file d'attente ni Firebase. L'appli renvoie l'état toutes les 3 s au plus pendant la saisie ou l'enregistrement ; chez le destinataire il s'efface après 6 s sans nouvelle ou dès qu'un message de cette personne arrive. Les anciennes versions ignorent la trame. Faire Redeploy dans Coolify.

## 1.30.0

- **Web Push pour la version web** : Le serveur envoie lui-même les notifications Web Push (iPhone sur l'écran d'accueil, navigateurs) : clés VAPID générées une fois et gardées dans la base, contenu chiffré (RFC 8291) réduit au type de réveil. Aucun réglage Firebase en plus. Abonnements dans push_tokens (platform web). Faire Redeploy dans Coolify.

## 1.29.0

- **Abonnements entre profils** : Nouveau module server/src/follows.ts : table follows (abonné, suivi, date ; effacée avec le compte), colonne users.likes_received (J'aime cumulés, +1 à la première réaction sur une story, -1 si elle est retirée, gardés après les 24 h). Routes /api/profiles/:id (+ /followers, /following, 200 personnes au plus), PUT et DELETE /api/follows/:id, DELETE /api/followers/:id ; événement « follow » envoyé à la personne suivie. 5000 abonnements au plus par compte. Faire Redeploy dans Coolify.

## 1.28.0

- **Ajout de membres réparé + lignes d'événements de groupe** : POST /api/conversations/:id/members accepte usernames[] et userIds[] (plusieurs d'un coup), trouve le compte par nom d'utilisateur (sans tenir compte des majuscules ni du @) ou par nom affiché s'il est unique ; message clair si inconnu ou déjà membre. La création de groupe accepte aussi les noms affichés. /join retrouve le code dans un message d'invitation collé en entier et ne renotifie pas un membre déjà présent. L'événement conv porte maintenant targets, names, groupName, ts et eid : l'appli en fait une ligne système locale (sys-<eid>, sans doublon). Faire Redeploy dans Coolify.

## 1.27.0

- **Séances multiples des salles** : Colonne classrooms.sessions (débuts en JSON, l'ancienne starts_at = première séance) et table classroom_attendance (présence par séance). Prix = places × prix par place × séances ; réglage « séances au maximum » (20 par défaut). Ouverture possible une heure avant chaque séance ; le Live se ferme 15 min après la fin de la séance en cours. PUT /schedule prend la liste complète (même nombre, séances finies inchangées). GET /api/classrooms/:id?session= donne la présence d'une séance. Faire Redeploy dans Coolify.

## 1.26.2

- **Copier-coller et appli en français** : Bouton Copier dans la barre de sélection des messages (texte ou légende ; plusieurs messages au format « [date heure] Nom : texte »), et feuille « Sélectionner le texte » (SelectableText). MaterialApp en locale fr avec GlobalMaterialLocalizations.delegates (Material, Cupertino, Widgets) : barre Copier/Coller, boutons des boîtes de dialogue et calendriers en français. <html lang="fr"> sur la version web. Faire Redeploy dans Coolify.

## 1.26.1

- **PDF des salles en lecture seule** : Choix du propriétaire : plus de téléchargement des documents de salle pour les participants. Colonne downloadable forcée à 0 (anciens documents compris), réglage par fichier retiré de l'appli et ignoré par le serveur. Le formateur garde le bouton Télécharger sur ses propres fichiers. Faire Redeploy dans Coolify.

## 1.26.0

- **Documents des salles de classe** : Table classroom_documents et fichiers dans <données>/classroom-docs (PDF vérifié par sa signature %PDF-, 20 Mo et 30 documents au plus par salle). Routes /api/classrooms/:id/documents (liste, dépôt en application/pdf, lecture, téléchargement autorisé ou non, suppression), réservées au formateur et aux inscrits. Lecteur PDF intégré (paquet pdfrx, PDFium en WebAssembly servi par le serveur sur la version web). « Lecture seulement » cache le bouton Télécharger dans l'appli mais ne peut pas empêcher une capture d'écran. Faire Redeploy dans Coolify.

## 1.25.1

- **Nouvel horaire d'une salle** : Route PUT /api/classrooms/:id/schedule (formateur seulement) : change starts_at, avant validation comme après. Durée, places et prix inchangés, code et inscrits gardés. Refusé pendant que la salle est ouverte ou après la fin de la location. Les inscrits reçoivent l'événement classroom « rescheduled » (notification). Faire Redeploy dans Coolify.

## 1.25.0

- **Salles de classe louées** : Nouveau module server/src/classrooms.ts : tables classrooms et classroom_members, routes /api/classrooms (demande, code d'accès, inscription, ouverture, présence) et /api/admin/classrooms (prix par place, minimum et maximum de places, durée maximum, validation, refus, annulation). Prix = places × prix par place (500 FCFA par défaut). Ouvrir la salle démarre un Live réservé aux inscrits, limité aux places louées, fermé automatiquement 15 min après la fin de la location. L'invité d'une salle peut aussi partager son écran (canPublishSources avec screen_share).
- **Paiement des salles** : Case « Paiement des salles de classe » dans Espace propriétaire › Salles de classe, fermée par défaut (bêta : tu valides à la main, gratuit). Ouverte : la demande arrive aussi dans Paiements (produit classroom) et la valider là donne le code d'accès. Faire Redeploy dans Coolify.

## 1.24.2

- **Volume des appels (Android)** : Nouveau canal natif axis/audio (MainActivity) : au début de l'appel volumeControlStream = STREAM_VOICE_CALL, et le volume STREAM_VOICE_CALL est remonté à 85 % s'il est plus bas (jamais baissé), aussi après chaque passage écouteur / haut-parleur. Gain WebRTC du son reçu passé de 2,5 à 4 (environ +12 dB, limiteur du mélangeur WebRTC).
- **Haut-parleur sur la version web (iPhone)** : Bouton Haut-parleur affiché sur la version web ouverte sur un téléphone. Il change la sortie avec setSinkId (sorties trouvées par enumerateDevices : Haut-parleur / iPhone). À l'écouteur, l'amplificateur Web Audio est coupé ; au haut-parleur, il est remis. Si Safari ne donne pas les sorties ou refuse setSinkId (iOS plus ancien), un message l'explique. Faire Redeploy dans Coolify.

## 1.24.1 (propriétaire seulement)

- **Sécurité** : Reconnexion par numéro : le serveur ne donne plus le nom du compte avant le bon mot de passe (sinon on retrouvait le compte de n'importe quel numéro). En-têtes de sécurité sur toutes les pages : l'appli ne peut pas être affichée dans le cadre d'un autre site. Faire Redeploy dans Coolify.

## 1.24.0

- **Invités dans les Lives** : nouvelles routes `/api/lives/:id/stage` (request, invite, accept, decline, join, leave). Seul un invité accepté reçoit un jeton LiveKit avec caméra + micro (`canPublishSources` limité à camera et microphone), 3 invités au plus. Retirer un invité lui retire le droit de diffuser côté LiveKit (UpdateParticipant). Faire Redeploy dans Coolify.
- **Sécurité** : recherche de contacts limitée à 10 000 numéros différents par jour et par compte (empêche de retrouver le numéro de tous les comptes). Cœurs d'un Live comptés seulement pour les spectateurs présents. 20 défis de connexion en attente au plus par compte.

## 1.23.0

- Version Google Play Store : la CI construit aussi `AxisFree-playstore.aab` (`PLAY_STORE=true`, `--dart-define=PLAY_STORE=true`) : pas de mise à jour par APK dans l'appli, permission REQUEST_INSTALL_PACKAGES retirée (manifeste `src/play`). Le bouton « Rechercher une mise à jour » ouvre la page Play Store.
- Suppression de compte par l'utilisateur (`DELETE /api/me`), exigée par Google Play. La suppression par le propriétaire réutilise la même fonction, qui ne bloque plus sur les discussions créées par le compte (passées à un autre membre).
- Pages web publiques `confidentialite.html` et `suppression-compte.html` (liens à donner dans la Play Console). Faire Redeploy dans Coolify.

## 1.22.0

- **Live public (offre Live)** : POST /api/lives accepte public: true seulement si l'offre Live est active (ou pour le propriétaire), sinon 402. Un Live public est visible par tous les comptes et annoncé à tous (événement live start). L'offre Live renvoie canPublic. Faire Redeploy dans Coolify.

## 1.21.1

- **Colonne d'actions sans capsule** : capsule en verre dépoli retirée : icônes posées sur la story avec une ombre, remplies d'un dégradé quand elles sont actives. Rien ne change sur le serveur.

## 1.21.0

- **Colonne d'actions des Stories** : lecteur de Story : colonne à droite (profil, j'aime, commentaires, vues pour l'auteur, enregistrer, partager) avec compteurs. Serveur : table status_actions (enregistrements et partages, un par personne) et route POST /api/statuses/:id/actions ; nombres de j'aime, d'enregistrements et de partages visibles par tous (jamais qui), vues et commentaires toujours réservés à l'auteur. Faire Redeploy dans Coolify.

## 1.20.0

- **Caméra et éditeur des Stories** : caméra plein écran (paquet camera : CameraX sur Android, getUserMedia sur la version web). Éditeur : filtres et réglages (matrices de couleur), recadrage, textes, autocollants et dessin dessinés par le même code à l'écran et dans le fichier final. Vidéo : montage sur le téléphone avec Media3 Transformer (Android) ou canvas + MediaRecorder (version web, en temps réel). Logo Axis Free et @nom seulement sur les fichiers enregistrés ou partagés, pas sur la Story publiée. Rien ne change sur le serveur.

## 1.19.0

- **Fond d'écran des discussions** : motif « Doodle Axis » original (dessins + logo) en tuile PNG clair/sombre, couleurs unies, ou photo de la galerie réduite à 1280 px (JPEG) et gardée seulement sur l'appareil. Rien ne change sur le serveur.

## 1.18.0

- **Outils par rubriques et recherche** : Outils : profil en haut, barre de recherche (sans accents ni majuscules) puis 9 rubriques ouvrant chacune leur page. Discussion : ⋮ › Rechercher, mots surlignés, flèches pour passer d'un résultat à l'autre. Rien ne change sur le serveur.

## 1.17.0

- **Discussions et Cloud** : nouvel écran Outils › Discussions (taille du texte, liens vers la sauvegarde et le stockage) et écran Cloud à deux onglets : Sauvegarder (sauvegarde chiffrée existante, comptée dans l'espace de stockage) et Importer (export WhatsApp .zip/.txt avec choix automatique de la discussion, ou restauration de la sauvegarde). Rien ne change sur le serveur.

## 1.16.0

- **Publication programmée** : messages et annonces chiffrés sur le téléphone au moment où on programme ; le serveur garde seulement les enveloppes chiffrées et les libère à l'heure prévue (vérification toutes les 15 s), même téléphone éteint. Annonce : jusqu'à 6 photos publiées en Story (copies effacées après 24 h) et envoyées en message privé aux contacts cochés.
- **Anti-spam** : par commerçant et par jour : 5 annonces et 200 personnes en message privé au maximum. 100 envois en attente au maximum par personne, jusqu'à 60 jours à l'avance. Chaque destinataire peut couper les annonces d'un commerçant (table announce_mutes) : il ne les reçoit plus en message privé, la Story reste visible.
- **Serveur** : nouveau module server/src/scheduled.ts : tables scheduled et announce_mutes, routes /api/scheduled et /api/announce/*. Historique des envois gardé 30 jours. Faire Redeploy dans Coolify.

## 1.15.3

- **Mise à jour Android fiable** : téléchargement par le gestionnaire de téléchargements d'Android (reprise après coupure, continue appli réduite, progression dans les notifications), jusqu'à 4 nouvelles tentatives, puis bouton « Navigateur ». Nouvelle APK légère AxisFree-android-arm64.apk (téléphones 64 bits) publiée à côté de l'APK complète (171 Mo), choisie automatiquement. Les téléphones encore en 1.15.2 ou avant utilisent l'ancienne méthode une dernière fois.
- **Point de connexion orange** : causes : le serveur coupait une connexion lente dès qu'un ping restait sans réponse quelques secondes (surtout à l'arrivée d'un message), l'appli coupait sa connexion si le serveur ne répondait pas en 4 s, et une requête bloquée en 4G laissait la reconnexion figée. Maintenant : coupure seulement après ~1 min sans aucune réponse, vérification de 10 s, délai maximum sur chaque requête et sur la reconnexion, signe de vie toutes les 25 s. Faire Redeploy dans Coolify.

## 1.15.2 (propriétaire seulement)

- **Ressources du serveur** : Espace propriétaire › État du serveur › Ressources du serveur : processeur, mémoire, disque et trafic du mois du VPS, utilisateurs actifs (aujourd'hui, 30 jours, en ligne), et un repère vert / orange / rouge pour savoir quand passer à l'offre Hostinger suivante (KVM 2 vers 5 000 utilisateurs actifs). Offre devinée d'après la mémoire, ou fixée avec la variable AXIS_VPS_PLAN (ex. « KVM 2 »). Faire Redeploy dans Coolify.
- **Versions « propriétaire seulement »** : une version qui ne change que l'Espace propriétaire ne montre plus rien aux utilisateurs : pas d'écran Nouveautés, pas de fenêtre de mise à jour (Android et iPhone). Le détail reste ici. La 1.15.1 a aussi été retirée des Nouveautés.
- **Serveur** : nouveau module server/src/resources.ts et route /api/admin/resources. Le serveur garde seulement le jour de la dernière activité de chaque compte (pas l'heure) pour compter les utilisateurs actifs. docs/NOUVEAUTES.md est copié à côté de la version web (nouveautes.md).

## 1.15.1 (propriétaire seulement)

- **Vie privée** : Android : sauvegarde automatique Google Drive désactivée (allowBackup=false), l'historique déchiffré ne part plus chez Google. Serveur : les journaux n'écrivent plus le jeton de connexion ni l'adresse IP, et seulement les avertissements et erreurs (AXIS_LOG_LEVEL=info pour tout voir). Faire Redeploy dans Coolify.

## 1.15.0

- **Axis Store (bêta)** : Espace propriétaire › Axis Store : valider, refuser ou suspendre les boutiques, publier ou refuser chaque produit (un produit modifié repasse en vérification), traiter les signalements et suivre les commandes. Une alerte arrive pour chaque demande, produit, signalement ou commande.
- **Paiement d'Axis Store en pause** : nouvelle case « Paiement d'Axis Store », décochée par défaut : les clients voient « Pas disponible pour le moment » et envoient leur commande au vendeur par message. Cochée : paiement Orange Money, Moov Money ou Wave, argent bloqué jusqu'à la réception confirmée par l'acheteur, puis reversé au vendeur moins la commission (8 % par défaut, réglable).
- **Serveur** : nouveau module server/src/store.ts : tables store_shops, store_products, store_reviews, store_reports, store_orders ; photos dans data/store/. Faire Redeploy dans Coolify.

## 1.14.9

- **Nouveautés séparées** : les utilisateurs ne voient plus que les fonctionnalités, en mots simples. Le détail technique et ce qui concerne le propriétaire est rangé dans ce journal.

## 1.14.7

- **Erreur Firebase plus claire** : si le réveil des téléphones est désactivé, l'Espace propriétaire dit précisément quel fichier a été collé par erreur et où trouver le bon (clé privée du compte de service).
- **Appels de groupe** : chiffrés de bout en bout, jusqu'à 8 personnes à l'écran. Détails dans docs/APPELS.md.

## 1.14.5

- **Son amplifié** : vocaux et appels amplifiés avec limiteur (sans saturer) sur iPhone et dans le navigateur, gain des appels plus fort sur Android, micro avec gain automatique.

## 1.14.4

- **Paiements réglables un par un** : une case pour chaque paiement : stockage, offre Live et activation Business. Tant qu'une case n'est pas cochée, l'offre affiche « Pas disponible pour le moment » et rien n'est demandé.

## 1.14.3

- **Mises à jour sans erreur 403** : si GitHub limite les vérifications (« Serveur des mises à jour indisponible (403) »), l'appli passe par la page publique des versions.
- **Clé Firebase** : le serveur accepte la clé Firebase quelle que soit la façon dont elle a été collée, et l'Espace propriétaire explique pourquoi le réveil serait désactivé.

## 1.14.2

- **Invitation d'appel jamais perdue** : l'appel arrive même si la connexion de l'appelé change pendant l'appel ; sinon notification « Appel manqué ».

## 1.14.1

- **Photos** : aperçu flou, cache sur le téléphone, déchiffrement en arrière-plan, photos souvent 10 fois plus légères à l'envoi.

## 1.14.0

- **Réveil des téléphones** : si l'appli est fermée ou endormie par Android, le téléphone est réveillé (Firebase). « Ça sonne… » réessaie pendant une minute.

## 1.13.0

- **Lives (LiveKit)** : nécessite LiveKit dans Coolify (voir docs/LIVES.md). Live gratuit : 50 spectateurs ; l'offre Live payante permet d'en avoir plus.
- **Bêta** : les offres payantes (stockage, Live, Business) restent fermées tant que les démarches officielles ne sont pas terminées.
