// « Nouveautés » : ce qui vient d'être ajouté, montré une fois après chaque mise à jour,
// puis toujours consultable dans Outils > Nouveautés. Le détail technique est à part, dans
// le journal de l'Espace propriétaire ([ownerNewsReleases]). Garder docs/NOUVEAUTES.md identique
// (il sert de texte à la version publiée sur GitHub, montré avant d'installer une mise à jour).
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart' show appVersion;

class NewsItem {
  final IconData icon;
  final String title;
  final String text;
  const NewsItem(this.icon, this.title, this.text);
}

class NewsRelease {
  final String version;
  final List<NewsItem> items;
  /// Version qui ne change que l'Espace propriétaire (seulement dans [ownerNewsReleases]).
  final bool ownerOnly;
  const NewsRelease(this.version, this.items, {this.ownerOnly = false});
}

/// Ce que voient les utilisateurs, du plus récent au plus ancien.
/// Seulement les fonctionnalités, en mots simples : rien de technique ni de réservé au propriétaire
/// (serveur, Firebase, LiveKit, réglages des paiements, erreurs…). Ça, c'est dans [ownerNewsReleases].
///
/// Version qui ne change que l'Espace propriétaire : RIEN ici. On la met seulement dans [ownerNewsReleases]
/// avec `ownerOnly: true`, et dans docs/NOUVEAUTES.md on écrit sous « ## x.y.z » la seule ligne
/// `<!-- propriétaire seulement -->` : pas d'écran Nouveautés, pas de fenêtre de mise à jour pour les
/// utilisateurs (ils l'auront avec la prochaine vraie version).
const newsReleases = [
  NewsRelease('1.32.1', [
    NewsItem(Icons.call_rounded, 'Les appels ne se coupent plus',
        'Un appel décroché dure aussi longtemps que tu veux. Si Internet saute un instant, Axis Free affiche « Reconnexion… » et reprend l’appel au lieu de raccrocher. Mets l’appli à jour sur les deux téléphones.'),
    NewsItem(Icons.volume_up_rounded, 'Haut-parleur pendant les appels',
        'Sur Android, le bouton « Haut-parleur » change vraiment la sortie du son, et un casque branché est pris en compte. Quand tu mets le téléphone à l’oreille, l’écran s’éteint pour que ta joue ne raccroche pas.'),
  ]),
  NewsRelease('1.32.0', [
    NewsItem(Icons.volunteer_activism_rounded, 'Cotisations du grin',
        'Baptême, mariage, décès… Dans un groupe, touche ⋮ > « Cotisations » puis « Nouvelle cotisation » : choisis pour qui, le jour, et le montant par personne (ou libre). Tout le groupe est prévenu. Celui qui ramasse l’argent coche qui a cotisé : l’appli calcule le total et ce qui reste, et peut rappeler ceux qui n’ont pas encore payé. Chacun reçoit un rappel 3 jours avant s’il n’a pas cotisé, puis la veille et le jour de l’événement.'),
  ]),
  NewsRelease('1.31.0', [
    NewsItem(Icons.chat_bubble_rounded, 'Voir quand on t’écrit',
        'Quand ton contact écrit ou enregistre un message vocal, tu vois « écrit… » ou « enregistre un vocal… » à la place du dernier message dans la liste des discussions, et sous son nom en haut de la discussion ouverte. Dans les groupes, tu vois qui : « Awa écrit… ».'),
  ]),
  NewsRelease('1.30.0', [
    NewsItem(Icons.notifications_active_rounded, 'Notifications sur iPhone',
        'Sur iPhone, ajoute Axis Free à l’écran d’accueil (Safari > Partager > Sur l’écran d’accueil), puis touche Outils > « Activer les notifications ». '
            'Tu es prévenu des appels et des messages même quand Axis Free est fermée.'),
  ]),
  NewsRelease('1.29.0', [
    NewsItem(Icons.people_alt_rounded, 'Abonnés, Suivis et J’aime sur les profils',
        'Touche le nom d’un contact puis « Voir le profil », ou un membre d’un groupe : tu vois ses Suivis, ses Abonnés et les J’aime reçus sur ses stories, et tu peux t’abonner en un geste. Touche un compteur pour voir la liste des personnes. Ton propre profil est dans Outils › Mon profil, où tu peux aussi retirer un abonné.'),
  ]),
  NewsRelease('1.28.0', [
    NewsItem(Icons.group_add_rounded, 'Ajouter des membres à un groupe',
        'Dans les infos du groupe, touche « Ajouter des membres » : coche tes contacts dans la liste, ou tape un nom, un nom d’utilisateur ou un numéro. Tu peux aussi partager le code d’invitation par WhatsApp ou SMS : il suffit de coller le message reçu dans « Rejoindre un groupe ».'),
    NewsItem(Icons.info_outline_rounded, 'Qui arrive, qui part',
        'Comme sur WhatsApp, une ligne s’affiche dans la discussion du groupe : « Awa a ajouté Moussa », « Issa a rejoint le groupe », « Fanta a quitté le groupe ».'),
  ]),
  NewsRelease('1.27.0', [
    NewsItem(Icons.repeat_rounded, 'Plusieurs séances dans une même salle',
        'Formateurs : en louant une salle, ajoute plusieurs dates, ou touche « Chaque semaine… » pour répéter le cours (par exemple 5 lundis à 18 h). Le code d’accès et les participants sont les mêmes pour toutes les séances. Le prix est calculé par place et par séance. Tu peux déplacer une séance, et la liste de présence se consulte séance par séance.'),
  ]),
  NewsRelease('1.26.2', [
    NewsItem(Icons.copy_rounded, 'Copier un message',
        'Appuie longuement sur un message puis touche l’icône Copier. Tu peux copier plusieurs messages d’un coup, ou choisir « Sélectionner le texte » dans le menu ⋮ pour n’en copier qu’un morceau. Les menus Copier, Coller et Tout sélectionner sont maintenant en français.'),
  ]),
  NewsRelease('1.26.1', [
    NewsItem(Icons.lock_outline_rounded, 'Documents du cours en lecture seule',
        'Les PDF déposés par le formateur se lisent dans Axis Free, à tout moment, mais ne se téléchargent plus : le bouton Télécharger a disparu pour les participants.'),
  ]),
  NewsRelease('1.26.0', [
    NewsItem(Icons.picture_as_pdf_rounded, 'Documents du cours en PDF',
        'Formateurs : dans ta salle de classe, touche « Documents » pour déposer le programme et les supports du cours en PDF. Tes participants les lisent dans Axis Free quand ils veulent, même après le cours, et sont prévenus à chaque nouveau document. Pour chaque PDF, tu choisis si le téléchargement est autorisé ou si c’est en lecture seulement.'),
  ]),
  NewsRelease('1.25.1', [
    NewsItem(Icons.edit_calendar_rounded, 'Changer la date d’une salle',
        'Formateurs : dans Salles de classe, touche « Changer la date » sur ta salle pour choisir un nouveau jour et une nouvelle heure. Le code d’accès et les inscrits restent les mêmes, et tes participants sont prévenus du nouvel horaire.'),
  ]),
  NewsRelease('1.25.0', [
    NewsItem(Icons.school_rounded, 'Salles de classe et conférences',
        'Formateurs : dans Story › Salles de classe et conférences, loue une salle pour donner un cours ou une conférence en ligne. Choisis la date, la durée et le nombre de places : le prix dépend du nombre de places. Une fois ta salle validée, tu reçois un code d’accès à partager à tes participants.'),
    NewsItem(Icons.key_rounded, 'Entre en classe avec un code',
        'Participants : entre le code donné par ton formateur pour prendre ta place. Tu es prévenu quand la salle ouvre. En classe : chat, et tu peux lever la main pour demander la parole.'),
    NewsItem(Icons.screen_share_rounded, 'Partage d’écran et liste de présence',
        'Dans sa salle, le formateur peut partager l’écran de son ordinateur, donner la parole à un participant et voir qui est présent, depuis quand et combien de temps.'),
  ]),
  NewsRelease('1.24.2', [
    NewsItem(Icons.volume_up_rounded, 'Appels plus forts sur Android',
        'Pendant un appel, le volume de l’appel est remonté automatiquement s’il est trop bas (écouteur comme haut-parleur), et la voix de l’autre est amplifiée davantage. Les boutons de volume règlent bien le son de l’appel.'),
    NewsItem(Icons.phone_iphone_rounded, 'Bouton Haut-parleur sur iPhone',
        'Pendant un appel sur iPhone, le bouton Haut-parleur apparaît maintenant. Touche-le pour passer du haut-parleur à l’écouteur. Si ton iPhone ne le permet pas encore, un message te l’explique.'),
  ]),
  NewsRelease('1.24.0', [
    NewsItem(Icons.group_add_rounded, 'Invite un spectateur en direct',
        'Pendant ton Live, touche le bouton Inviter : choisis un spectateur, il passe en direct avec toi et l’écran est partagé entre vous (3 invités au plus). Tu peux le retirer quand tu veux.'),
    NewsItem(Icons.person_add_alt_1_rounded, 'Demande à rejoindre un Live',
        'Quand tu regardes un Live, touche le bouton pour demander à passer en direct. Si le diffuseur accepte, ta caméra et ton micro s’allument et tu apparais à côté de lui.'),
  ]),
  NewsRelease('1.23.0', [
    NewsItem(Icons.delete_forever_outlined, 'Supprimer mon compte',
        'Dans Outils › Compte, tu peux supprimer définitivement ton compte et toutes tes données du serveur.'),
  ]),
  NewsRelease('1.22.0', [
    NewsItem(Icons.public_rounded, 'Live public',
        'Avec l’offre Live, lance un Live visible par tous les utilisateurs d’Axis Free : ils sont prévenus que tu es en direct et peuvent te regarder. '
            'Sans l’offre, ton Live reste visible par tes contacts.'),
  ]),
  NewsRelease('1.21.1', [
    NewsItem(Icons.favorite_rounded, 'Boutons des Stories plus légers',
        'Les boutons à droite d’une Story sont posés directement sur l’image, sans fond transparent derrière.'),
  ]),
  NewsRelease('1.21.0', [
    NewsItem(Icons.favorite_rounded, 'Boutons des Stories',
        'Pendant une Story, la colonne à droite te permet d’aimer, de commenter, d’enregistrer et de partager, avec le nombre de j’aime, d’enregistrements et de partages. Touche deux fois l’écran pour aimer.'),
    NewsItem(Icons.chat_bubble_rounded, 'Écris à l’auteur',
        'Touche sa photo dans la colonne pour ouvrir votre discussion.'),
  ]),
  NewsRelease('1.20.0', [
    NewsItem(Icons.photo_camera_rounded, 'Caméra des Stories',
        'Touche + dans Story : la caméra s’ouvre en plein écran. Touche pour une photo, maintiens pour une vidéo. Flash, minuteur et caméra avant ou arrière.'),
    NewsItem(Icons.auto_fix_high_rounded, 'Retouche tes photos et vidéos',
        'Ajoute du texte, des autocollants, un dessin, un filtre ou de la musique. Recadre une photo, coupe le début ou la fin d’une vidéo.'),
    NewsItem(Icons.ios_share_rounded, 'Enregistre et partage',
        'Enregistre ta création sur ton téléphone ou partage-la sur TikTok, WhatsApp, Instagram ou Facebook, avec le logo Axis Free.'),
  ]),
  NewsRelease('1.19.0', [
    NewsItem(Icons.wallpaper_rounded, 'Fond des discussions',
        'Nouveau fond Axis Free derrière tes messages. Tu peux aussi choisir une couleur ou ta propre photo dans Outils › Discussions › Fond d’écran.'),
  ]),
  NewsRelease('1.18.0', [
    NewsItem(Icons.tune_rounded, 'Outils mieux rangés',
        'Les réglages sont classés par rubriques : Compte, Confidentialité, Discussions, Notifications, Commerce…'),
    NewsItem(Icons.search_rounded, 'Recherche',
        'Trouve un réglage avec la barre de recherche des Outils, et un message dans une discussion avec ⋮ › Rechercher.'),
  ]),
  NewsRelease('1.17.0', [
    NewsItem(Icons.reply_rounded, 'Glisser pour répondre',
        'Fais glisser un message vers la droite : il s’affiche au-dessus de ta réponse.'),
    NewsItem(Icons.cloud_rounded, 'Cloud',
        'Dans Outils › Cloud : sauvegarde tes discussions, ou importe une discussion exportée de WhatsApp.'),
    NewsItem(Icons.format_size_rounded, 'Taille du texte',
        'Dans Outils › Discussions, choisis des messages en petit, moyen ou grand.'),
  ]),
  NewsRelease('1.16.0', [
    NewsItem(Icons.campaign_rounded, 'Annonces programmées',
        'Pour les commerçants : prépare les photos de ta nouvelle marchandise avec un texte et un prix, choisis le jour et l’heure. '
            'À l’heure prévue, elles partent toutes seules dans ta Story et chez les contacts que tu as cochés. '
            'Dans Outils › Publication programmée.'),
    NewsItem(Icons.schedule_send_rounded, 'Messages programmés',
        'Écris ton message, puis appuie longtemps sur le bouton d’envoi pour choisir quand il part.'),
    NewsItem(Icons.notifications_off_rounded, 'Tu choisis ce que tu reçois',
        'Tu reçois trop d’annonces d’un commerçant ? Touche « ne plus recevoir ses annonces » sous son message.'),
  ]),
  NewsRelease('1.15.3', [
    NewsItem(Icons.system_update_rounded, 'Mises à jour plus rapides',
        'Le fichier de mise à jour est bien plus léger. Si le réseau coupe, le téléchargement reprend tout seul là où il s’était arrêté, '
            'et tu peux continuer à utiliser l’appli pendant ce temps.'),
    NewsItem(Icons.wifi_rounded, 'Connexion plus stable',
        'Avec un réseau lent, l’appli reste connectée au lieu de se reconnecter sans arrêt : le point en haut à droite reste vert.'),
  ]),
  NewsRelease('1.15.0', [
    NewsItem(Icons.storefront_rounded, 'Axis Store',
        'La boutique d’Axis Free : touche l’icône boutique en haut de l’écran. Parcours les produits par catégorie, '
            'avec photo et prix en CFA, et mets-les dans ton panier.'),
    NewsItem(Icons.chat_rounded, 'Écris au vendeur',
        'Une question sur un produit ? Touche « Contacter le vendeur » : la discussion s’ouvre directement dans Axis Free.'),
    NewsItem(Icons.add_business_rounded, 'Vends tes produits',
        'Dans Axis Store, ouvre « Ma boutique » pour demander à vendre. Une fois ta boutique acceptée, ajoute tes produits avec une photo et un prix.'),
    NewsItem(Icons.star_rounded, 'Avis sur les boutiques',
        'Donne une note de 1 à 5 étoiles aux boutiques, et signale ce qui ne va pas.'),
  ]),
  NewsRelease('1.14.9', [
    NewsItem(Icons.auto_awesome_rounded, 'Nouveautés plus simples',
        'Cette liste ne montre plus que ce qui change pour toi, expliqué simplement.'),
  ]),
  NewsRelease('1.14.7', [
    NewsItem(Icons.video_call_rounded, 'Appels vidéo de groupe',
        'Dans un groupe, touche la caméra ou le combiné en haut : tout le groupe reçoit l’appel et peut le rejoindre. '
            'Jusqu’à 8 personnes à l’écran, aussi privé que les appels à deux.'),
  ]),
  NewsRelease('1.14.6', [
    NewsItem(Icons.dark_mode_rounded, 'Mode sombre',
        'Dans Outils › Général, choisis l’apparence : clair, automatique (comme ton téléphone) ou sombre.'),
    NewsItem(Icons.palette_rounded, 'Deux styles au choix',
        'Gradient garde les couleurs d’Axis Free avec un haut d’écran en dégradé ; Neutre est plus sobre, en gris.'),
  ]),
  NewsRelease('1.14.5', [
    NewsItem(Icons.volume_up_rounded, 'Son plus fort',
        'Les vocaux et les appels s’entendent beaucoup mieux, sur tous les téléphones.'),
    NewsItem(Icons.mic_rounded, 'Vocaux bien audibles',
        'Ta voix arrive à un bon volume, même si tu parles un peu loin du téléphone.'),
  ]),
  NewsRelease('1.14.3', [
    NewsItem(Icons.system_update_rounded, 'Mises à jour plus fiables',
        'L’appli trouve les nouvelles versions sans message d’erreur.'),
  ]),
  NewsRelease('1.14.2', [
    NewsItem(Icons.ring_volume_rounded, 'Appels plus fiables',
        'Tes appels sonnent bien chez ton contact. Ton écran affiche « Appel… », puis « Ça sonne… » dès que son téléphone sonne.'),
    NewsItem(Icons.phone_missed_rounded, 'Appels manqués',
        'Si tu n’as pas pu répondre à temps, tu reçois une notification « Appel manqué » et l’appel apparaît dans l’onglet Appels.'),
  ]),
  NewsRelease('1.14.1', [
    NewsItem(Icons.photo_rounded, 'Photos qui s’affichent tout de suite',
        'Un aperçu apparaît dès l’arrivée du message, puis la photo nette en quelques instants. '
            'Les photos déjà vues s’ouvrent sans attendre.'),
    NewsItem(Icons.compress_rounded, 'Photos plus légères',
        'Les photos envoyées restent nettes mais partent plus vite et consomment moins de données mobiles.'),
  ]),
  NewsRelease('1.14.0', [
    NewsItem(Icons.ring_volume_rounded, 'Appels même appli fermée',
        'Ton contact reçoit ton appel même si son appli Axis Free est fermée.'),
    NewsItem(Icons.battery_saver_rounded, 'Guide batterie',
        'Outils › « Recevoir les appels appli fermée » : les réglages pas à pas pour ton téléphone '
            '(Samsung, Xiaomi, Tecno, Oppo et les autres).'),
    NewsItem(Icons.mark_chat_unread_rounded, 'Messages plus fiables',
        'Tes messages arrivent dès que ton téléphone a Internet, même s’il était en veille.'),
  ]),
  NewsRelease('1.13.0', [
    NewsItem(Icons.videocam_rounded, 'Lives',
        'Diffuse en direct pour tes contacts depuis l’onglet Story. Ils regardent, commentent et envoient des cœurs.'),
    NewsItem(Icons.amp_stories_rounded, 'Stories',
        'Publie un texte, une photo ou une vidéo que tes contacts voient pendant 24 heures. Réactions, commentaires et liste des vues.'),
    NewsItem(Icons.filter_list_rounded, 'Filtres des discussions',
        'Tout, Non lues, Favoris, Groupes, et tes propres listes pour retrouver vite une discussion.'),
    NewsItem(Icons.lock_rounded, 'Verrouillage de l’appli',
        'Protège l’appli avec un code, un mot de passe, ton empreinte ou ton visage.'),
    NewsItem(Icons.science_outlined, 'Version d’essai',
        'Axis Free est en version d’essai : tout est gratuit pour l’instant.'),
  ]),
];

/// Journal technique, visible seulement dans l'Espace propriétaire (Réglages › Journal technique).
/// Garder docs/JOURNAL-TECHNIQUE.md identique.
const ownerNewsReleases = [
  NewsRelease('1.32.1', [
    NewsItem(Icons.call_outlined, 'Appels coupés',
        'accept() n’annulait pas la minuterie de sonnerie de 60 s : l’appelé coupait l’appel décroché 60 s après le début de la sonnerie. Réseau perdu : l’appelant relance la connexion (ICE restart, signal reoffer avec restart et seq) pendant 45 s au lieu de raccrocher tout de suite (appels à deux seulement). Android : service CallService de type microphone et écran allumé pendant l’appel. Version web : Screen Wake Lock. Play Store : déclarer l’usage du service de premier plan « microphone » (appels) dans la Play Console.'),
    NewsItem(Icons.volume_up_outlined, 'Haut-parleur Android',
        'livekit_client désactive au démarrage la gestion audio de flutter_webrtc (setAudioSessionManagementEnabled(false)) : Helper.setSpeakerphoneOn ne faisait plus rien depuis l’ajout des Lives (1.13.0). La sortie du son est maintenant gérée par CallAudio.kt (setCommunicationDevice sur Android 12 et plus, isSpeakerphoneOn avant), avec casque et capteur de proximité. La tonalité d’attente ne remet plus le mode audio normal pendant l’appel.'),
  ]),
  NewsRelease('1.32.0', [
    NewsItem(Icons.volunteer_activism_outlined, 'Cotisations du grin',
        'Nouveau module server/src/cotisations.ts : tables cotisations (groupe, type, titre, bénéficiaire, collecteur, date, montant conseillé, statut, rappels envoyés) et cotisation_payments (qui, combien, noté par qui). Données en clair sur le serveur (nécessaire pour les calculs et les rappels), messages toujours chiffrés. Routes /api/conversations/:id/cotisations, /api/cotisations (+ /:id, /payments/:userId, /remind une fois par heure, /close). Rappels automatiques chaque minute : 3 jours avant (non-payés), veille et 3 h avant (tout le groupe). Événement « cotisation » et nouveau réveil push « cotisation » (Android et Web Push). Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.31.0', [
    NewsItem(Icons.chat_bubble_outline_rounded, 'Indicateur « écrit… » / « enregistre un vocal… »',
        "Nouvelle trame WebSocket éphémère { type: 'typing', conv, state: typing | recording | idle } : le serveur vérifie que l'auteur est membre et la relaie aux autres membres connectés, sans file d'attente ni Firebase. L'appli renvoie l'état toutes les 3 s au plus pendant la saisie ou l'enregistrement ; chez le destinataire il s'efface après 6 s sans nouvelle ou dès qu'un message de cette personne arrive. Les anciennes versions ignorent la trame. Faire Redeploy dans Coolify."),
  ]),
  NewsRelease('1.30.0', [
    NewsItem(Icons.notifications_active_rounded, 'Web Push pour la version web',
        'Le serveur envoie lui-même les notifications Web Push (iPhone sur l’écran d’accueil, navigateurs) : clés VAPID générées une fois et gardées dans la base, contenu chiffré (RFC 8291) réduit au type de réveil. Aucun réglage Firebase en plus. Abonnements dans push_tokens (platform web). Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.29.0', [
    NewsItem(Icons.people_alt_outlined, 'Abonnements entre profils',
        'Nouveau module server/src/follows.ts : table follows (abonné, suivi, date ; effacée avec le compte), colonne users.likes_received (J’aime cumulés, +1 à la première réaction sur une story, -1 si elle est retirée, gardés après les 24 h). Routes /api/profiles/:id (+ /followers, /following, 200 personnes au plus), PUT et DELETE /api/follows/:id, DELETE /api/followers/:id ; événement « follow » envoyé à la personne suivie. 5000 abonnements au plus par compte. Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.28.0', [
    NewsItem(Icons.group_add_outlined, 'Ajout de membres réparé + lignes d’événements de groupe',
        'POST /api/conversations/:id/members accepte usernames[] et userIds[] (plusieurs d’un coup), trouve le compte par nom d’utilisateur (sans tenir compte des majuscules ni du @) ou par nom affiché s’il est unique ; message clair si inconnu ou déjà membre. La création de groupe accepte aussi les noms affichés. /join retrouve le code dans un message d’invitation collé en entier et ne renotifie pas un membre déjà présent. L’événement conv porte maintenant targets, names, groupName, ts et eid : l’appli en fait une ligne système locale (sys-<eid>, sans doublon). Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.27.0', [
    NewsItem(Icons.repeat_rounded, 'Séances multiples des salles',
        'Colonne classrooms.sessions (débuts en JSON, l’ancienne starts_at = première séance) et table classroom_attendance (présence par séance). Prix = places × prix par place × séances ; réglage « séances au maximum » (20 par défaut). Ouverture possible une heure avant chaque séance ; le Live se ferme 15 min après la fin de la séance en cours. PUT /schedule prend la liste complète (même nombre, séances finies inchangées). GET /api/classrooms/:id?session= donne la présence d’une séance. Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.26.2', [
    NewsItem(Icons.copy_outlined, 'Copier-coller et appli en français',
        'Bouton Copier dans la barre de sélection des messages (texte ou légende ; plusieurs messages au format « [date heure] Nom : texte »), et feuille « Sélectionner le texte » (SelectableText). MaterialApp en locale fr avec GlobalMaterialLocalizations.delegates (Material, Cupertino, Widgets) : barre Copier/Coller, boutons des boîtes de dialogue et calendriers en français. <html lang="fr"> sur la version web. Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.26.1', [
    NewsItem(Icons.lock_outline_rounded, 'PDF des salles en lecture seule',
        'Choix du propriétaire : plus de téléchargement des documents de salle pour les participants. Colonne downloadable forcée à 0 (anciens documents compris), réglage par fichier retiré de l’appli et ignoré par le serveur. Le formateur garde le bouton Télécharger sur ses propres fichiers. Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.26.0', [
    NewsItem(Icons.picture_as_pdf_outlined, 'Documents des salles de classe',
        'Table classroom_documents et fichiers dans <données>/classroom-docs (PDF vérifié par sa signature %PDF-, 20 Mo et 30 documents au plus par salle). Routes /api/classrooms/:id/documents (liste, dépôt en application/pdf, lecture, téléchargement autorisé ou non, suppression), réservées au formateur et aux inscrits. Lecteur PDF intégré (paquet pdfrx, PDFium en WebAssembly servi par le serveur sur la version web). « Lecture seulement » cache le bouton Télécharger dans l’appli mais ne peut pas empêcher une capture d’écran. Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.25.1', [
    NewsItem(Icons.edit_calendar_outlined, 'Nouvel horaire d’une salle',
        'Route PUT /api/classrooms/:id/schedule (formateur seulement) : change starts_at, avant validation comme après. Durée, places et prix inchangés, code et inscrits gardés. Refusé pendant que la salle est ouverte ou après la fin de la location. Les inscrits reçoivent l’événement classroom « rescheduled » (notification). Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.25.0', [
    NewsItem(Icons.school_outlined, 'Salles de classe louées',
        'Nouveau module server/src/classrooms.ts : tables classrooms et classroom_members, routes /api/classrooms (demande, code d’accès, inscription, ouverture, présence) et /api/admin/classrooms (prix par place, minimum et maximum de places, durée maximum, validation, refus, annulation). Prix = places × prix par place (500 FCFA par défaut). Ouvrir la salle démarre un Live réservé aux inscrits, limité aux places louées, fermé automatiquement 15 min après la fin de la location. L’invité d’une salle peut aussi partager son écran (canPublishSources avec screen_share).'),
    NewsItem(Icons.payments_outlined, 'Paiement des salles',
        'Case « Paiement des salles de classe » dans Espace propriétaire › Salles de classe, fermée par défaut (bêta : tu valides à la main, gratuit). Ouverte : la demande arrive aussi dans Paiements (produit classroom) et la valider là donne le code d’accès. Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.24.2', [
    NewsItem(Icons.volume_up_rounded, 'Volume des appels (Android)',
        'Nouveau canal natif axis/audio (MainActivity) : au début de l’appel volumeControlStream = STREAM_VOICE_CALL, et le volume STREAM_VOICE_CALL est remonté à 85 % s’il est plus bas (jamais baissé), aussi après chaque passage écouteur / haut-parleur. Gain WebRTC du son reçu passé de 2,5 à 4 (environ +12 dB, limiteur du mélangeur WebRTC).'),
    NewsItem(Icons.phone_iphone_rounded, 'Haut-parleur sur la version web (iPhone)',
        'Bouton Haut-parleur affiché sur la version web ouverte sur un téléphone. Il change la sortie avec setSinkId (sorties trouvées par enumerateDevices : Haut-parleur / iPhone). À l’écouteur, l’amplificateur Web Audio est coupé ; au haut-parleur, il est remis. Si Safari ne donne pas les sorties ou refuse setSinkId (iOS plus ancien), un message l’explique. Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.24.1', ownerOnly: true, [
    NewsItem(Icons.security_outlined, 'Sécurité',
        'Reconnexion par numéro : le serveur ne donne plus le nom du compte avant le bon mot de passe (sinon on retrouvait le compte de n’importe quel numéro). En-têtes de sécurité sur toutes les pages : l’appli ne peut pas être affichée dans le cadre d’un autre site. Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.24.0', [
    NewsItem(Icons.connected_tv_rounded, 'Invités dans les Lives',
        'Nouvelles routes /api/lives/:id/stage (request, invite, accept, decline, join, leave). Seul un invité accepté reçoit un jeton LiveKit '
            'avec caméra + micro (canPublishSources limité à camera et microphone), 3 invités au plus. Retirer un invité lui retire le droit '
            'de diffuser côté LiveKit (UpdateParticipant). Faire Redeploy dans Coolify.'),
    NewsItem(Icons.shield_outlined, 'Sécurité',
        'Recherche de contacts limitée à 10 000 numéros différents par jour et par compte (empêche de retrouver le numéro de tous les comptes). '
            'Cœurs d’un Live comptés seulement pour les spectateurs présents. 20 défis de connexion en attente au plus par compte.'),
  ]),
  NewsRelease('1.23.0', [
    NewsItem(Icons.shop_outlined, 'Version Google Play Store',
        'La CI construit aussi AxisFree-playstore.aab (PLAY_STORE=true, --dart-define=PLAY_STORE=true) : pas de mise à jour par APK dans l’appli, '
            'permission REQUEST_INSTALL_PACKAGES retirée (manifeste src/play). Le bouton « Rechercher une mise à jour » ouvre la page Play Store.'),
    NewsItem(Icons.delete_forever_outlined, 'Suppression de compte',
        'DELETE /api/me, exigée par Google Play. La suppression par le propriétaire réutilise la même fonction, '
            'qui ne bloque plus sur les discussions créées par le compte (passées à un autre membre). Faire Redeploy dans Coolify.'),
    NewsItem(Icons.policy_outlined, 'Pages publiques',
        'confidentialite.html et suppression-compte.html, liens à donner dans la Play Console.'),
  ]),
  NewsRelease('1.22.0', [
    NewsItem(Icons.public_rounded, 'Live public (offre Live)',
        'POST /api/lives accepte public: true seulement si l’offre Live est active (ou pour le propriétaire), sinon 402. '
            'Un Live public est visible par tous les comptes et annoncé à tous (événement live start). '
            'L’offre Live renvoie canPublic. Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.21.1', [
    NewsItem(Icons.favorite_outline_rounded, 'Colonne d’actions sans capsule',
        'Capsule en verre dépoli retirée : icônes posées sur la story avec une ombre, remplies d’un dégradé quand elles sont actives. Rien ne change sur le serveur.'),
  ]),
  NewsRelease('1.21.0', [
    NewsItem(Icons.favorite_outline_rounded, 'Colonne d’actions des Stories',
        'Lecteur de Story : colonne à droite (profil, j’aime, commentaires, vues pour l’auteur, enregistrer, partager) avec compteurs. '
            'Serveur : table status_actions (enregistrements et partages, un par personne) et route POST /api/statuses/:id/actions ; '
            'nombres de j’aime, d’enregistrements et de partages visibles par tous (jamais qui), vues et commentaires toujours réservés à l’auteur. '
            'Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.20.0', [
    NewsItem(Icons.photo_camera_outlined, 'Caméra et éditeur des Stories',
        'Caméra plein écran (paquet camera : CameraX sur Android, getUserMedia sur la version web). Éditeur : filtres et réglages '
            '(matrices de couleur), recadrage, textes, autocollants et dessin dessinés par le même code à l’écran et dans le fichier final. '
            'Vidéo : montage sur le téléphone avec Media3 Transformer (Android) ou canvas + MediaRecorder (version web, en temps réel). '
            'Logo Axis Free et @nom seulement sur les fichiers enregistrés ou partagés, pas sur la Story publiée. Rien ne change sur le serveur.'),
  ]),
  NewsRelease('1.19.0', [
    NewsItem(Icons.wallpaper_outlined, 'Fond d’écran des discussions',
        'Motif « Doodle Axis » original (dessins + logo) en tuile PNG clair/sombre, couleurs unies, ou photo de la galerie '
            'réduite à 1280 px (JPEG) et gardée seulement sur l’appareil. Rien ne change sur le serveur.'),
  ]),
  NewsRelease('1.18.0', [
    NewsItem(Icons.tune_rounded, 'Outils par rubriques et recherche',
        'Outils : profil en haut, barre de recherche (sans accents ni majuscules) puis 9 rubriques ouvrant chacune leur page. '
            'Discussion : ⋮ › Rechercher, mots surlignés, flèches pour passer d’un résultat à l’autre. Rien ne change sur le serveur.'),
  ]),
  NewsRelease('1.17.0', [
    NewsItem(Icons.chat_outlined, 'Discussions et Cloud',
        'Nouvel écran Outils › Discussions (taille du texte, liens vers la sauvegarde et le stockage) et écran Cloud à deux onglets : '
            'Sauvegarder (sauvegarde chiffrée existante, comptée dans l’espace de stockage) et Importer (export WhatsApp .zip/.txt '
            'avec choix automatique de la discussion, ou restauration de la sauvegarde). Rien ne change sur le serveur.'),
  ]),
  NewsRelease('1.16.0', [
    NewsItem(Icons.schedule_send_rounded, 'Publication programmée',
        'Messages et annonces chiffrés sur le téléphone au moment où on programme ; le serveur garde seulement les enveloppes '
            'chiffrées et les libère à l’heure prévue (vérification toutes les 15 s), même téléphone éteint. Annonce : jusqu’à '
            '6 photos publiées en Story (copies effacées après 24 h) et envoyées en message privé aux contacts cochés.'),
    NewsItem(Icons.shield_outlined, 'Anti-spam',
        'Par commerçant et par jour : 5 annonces et 200 personnes en message privé au maximum. 100 envois en attente au maximum '
            'par personne, jusqu’à 60 jours à l’avance. Chaque destinataire peut couper les annonces d’un commerçant '
            '(table announce_mutes) : il ne les reçoit plus en message privé, la Story reste visible.'),
    NewsItem(Icons.dns_outlined, 'Serveur',
        'Nouveau module server/src/scheduled.ts : tables scheduled et announce_mutes, routes /api/scheduled et /api/announce/*. '
            'Historique des envois gardé 30 jours. Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.15.3', [
    NewsItem(Icons.system_update_rounded, 'Mise à jour Android fiable',
        'Téléchargement par le gestionnaire de téléchargements d’Android (reprise après coupure, continue appli réduite, '
            'progression dans les notifications), jusqu’à 4 nouvelles tentatives, puis bouton « Navigateur ». Nouvelle APK légère '
            'AxisFree-android-arm64.apk (téléphones 64 bits) publiée à côté de l’APK complète (171 Mo), choisie automatiquement. '
            'Les téléphones encore en 1.15.2 ou avant utilisent l’ancienne méthode une dernière fois.'),
    NewsItem(Icons.wifi_rounded, 'Point de connexion orange',
        'Causes : le serveur coupait une connexion lente dès qu’un ping restait sans réponse quelques secondes (surtout à '
            'l’arrivée d’un message), l’appli coupait sa connexion si le serveur ne répondait pas en 4 s, et une requête bloquée '
            'en 4G laissait la reconnexion figée. Maintenant : coupure seulement après ~1 min sans aucune réponse, vérification de 10 s, '
            'délai maximum sur chaque requête et sur la reconnexion, signe de vie toutes les 25 s. Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.15.2', ownerOnly: true, [
    NewsItem(Icons.speed_outlined, 'Ressources du serveur',
        'Espace propriétaire › État du serveur › Ressources du serveur : processeur, mémoire, disque et trafic du mois du VPS, '
            'utilisateurs actifs (aujourd’hui, 30 jours, en ligne), et un repère vert / orange / rouge pour savoir quand passer '
            'à l’offre Hostinger suivante (KVM 2 vers 5 000 utilisateurs actifs). Offre devinée d’après la mémoire, '
            'ou fixée avec la variable AXIS_VPS_PLAN (ex. « KVM 2 »). Faire Redeploy dans Coolify.'),
    NewsItem(Icons.visibility_off_outlined, 'Versions « propriétaire seulement »',
        'Une version qui ne change que l’Espace propriétaire ne montre plus rien aux utilisateurs : pas d’écran Nouveautés, '
            'pas de fenêtre de mise à jour (Android et iPhone). Le détail reste ici. La 1.15.1 a aussi été retirée des Nouveautés.'),
    NewsItem(Icons.dns_outlined, 'Serveur',
        'Nouveau module server/src/resources.ts et route /api/admin/resources. Le serveur garde seulement le jour de la dernière '
            'activité de chaque compte (pas l’heure) pour compter les utilisateurs actifs. docs/NOUVEAUTES.md est copié à côté '
            'de la version web (nouveautes.md).'),
  ]),
  NewsRelease('1.15.1', ownerOnly: true, [
    NewsItem(Icons.shield_outlined, 'Vie privée',
        'Android : sauvegarde automatique Google Drive désactivée (allowBackup=false), l’historique déchiffré ne part plus chez Google. '
            'Serveur : les journaux n’écrivent plus le jeton de connexion ni l’adresse IP, et seulement les avertissements et erreurs '
            '(AXIS_LOG_LEVEL=info pour tout voir). Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.15.0', [
    NewsItem(Icons.storefront_outlined, 'Axis Store (bêta)',
        'Espace propriétaire › Axis Store : valider, refuser ou suspendre les boutiques, publier ou refuser chaque produit '
            '(un produit modifié repasse en vérification), traiter les signalements et suivre les commandes. '
            'Une alerte arrive pour chaque demande, produit, signalement ou commande.'),
    NewsItem(Icons.lock_clock_outlined, 'Paiement d’Axis Store en pause',
        'Nouvelle case « Paiement d’Axis Store », décochée par défaut : les clients voient « Pas disponible pour le moment » '
            'et envoient leur commande au vendeur par message. Cochée : paiement Orange Money, Moov Money ou Wave, argent bloqué '
            'jusqu’à la réception confirmée par l’acheteur, puis reversé au vendeur moins la commission (8 % par défaut, réglable).'),
    NewsItem(Icons.dns_outlined, 'Serveur',
        'Nouveau module server/src/store.ts : tables store_shops, store_products, store_reviews, store_reports, store_orders ; '
            'photos dans data/store/. Faire Redeploy dans Coolify.'),
  ]),
  NewsRelease('1.14.9', [
    NewsItem(Icons.article_outlined, 'Nouveautés séparées',
        'Les utilisateurs ne voient plus que les fonctionnalités, en mots simples. Le détail technique et ce qui concerne '
            'le propriétaire est rangé dans ce journal.'),
  ]),
  NewsRelease('1.14.7', [
    NewsItem(Icons.notifications_active_rounded, 'Erreur Firebase plus claire',
        'Si le réveil des téléphones est désactivé, l’Espace propriétaire dit précisément quel fichier a été collé par erreur '
            'et où trouver le bon (clé privée du compte de service).'),
    NewsItem(Icons.video_call_rounded, 'Appels de groupe',
        'Chiffrés de bout en bout, jusqu’à 8 personnes à l’écran. Détails dans docs/APPELS.md.'),
  ]),
  NewsRelease('1.14.5', [
    NewsItem(Icons.volume_up_rounded, 'Son amplifié',
        'Vocaux et appels amplifiés avec limiteur (sans saturer) sur iPhone et dans le navigateur, gain des appels plus fort '
            'sur Android, micro avec gain automatique.'),
  ]),
  NewsRelease('1.14.4', [
    NewsItem(Icons.toggle_on_rounded, 'Paiements réglables un par un',
        'Une case pour chaque paiement : stockage, offre Live et activation Business. '
            'Tant qu’une case n’est pas cochée, l’offre affiche « Pas disponible pour le moment » et rien n’est demandé.'),
  ]),
  NewsRelease('1.14.3', [
    NewsItem(Icons.system_update_rounded, 'Mises à jour sans erreur 403',
        'Si GitHub limite les vérifications (« Serveur des mises à jour indisponible (403) »), '
            'l’appli passe par la page publique des versions.'),
    NewsItem(Icons.notifications_active_rounded, 'Clé Firebase',
        'Le serveur accepte la clé Firebase quelle que soit la façon dont elle a été collée, et l’Espace propriétaire '
            'explique pourquoi le réveil serait désactivé.'),
  ]),
  NewsRelease('1.14.2', [
    NewsItem(Icons.ring_volume_rounded, 'Invitation d’appel jamais perdue',
        'L’appel arrive même si la connexion de l’appelé change pendant l’appel ; sinon notification « Appel manqué ».'),
  ]),
  NewsRelease('1.14.1', [
    NewsItem(Icons.photo_rounded, 'Photos',
        'Aperçu flou, cache sur le téléphone, déchiffrement en arrière-plan, photos souvent 10 fois plus légères à l’envoi.'),
  ]),
  NewsRelease('1.14.0', [
    NewsItem(Icons.ring_volume_rounded, 'Réveil des téléphones',
        'Si l’appli est fermée ou endormie par Android, le téléphone est réveillé (Firebase). « Ça sonne… » réessaie pendant une minute.'),
  ]),
  NewsRelease('1.13.0', [
    NewsItem(Icons.videocam_rounded, 'Lives (LiveKit)',
        'Nécessite LiveKit dans Coolify (voir docs/LIVES.md). Live gratuit : 50 spectateurs ; l’offre Live payante permet d’en avoir plus.'),
    NewsItem(Icons.science_outlined, 'Bêta',
        'Les offres payantes (stockage, Live, Business) restent fermées tant que les démarches officielles ne sont pas terminées.'),
  ]),
];

NewsRelease? newsFor(String version) => newsReleases.where((r) => r.version == version).firstOrNull;

/// La version ne change-t-elle que l'Espace propriétaire ?
bool isOwnerOnlyVersion(String version) => ownerNewsReleases.any((r) => r.version == version && r.ownerOnly);

/// Montre les nouveautés de cette version une seule fois, au premier lancement après la mise à jour.
Future<void> showWhatsNewIfUpdated(BuildContext context) async {
  final prefs = await SharedPreferences.getInstance();
  final seen = prefs.getString('whatsnew.seen');
  if (seen == appVersion) return;
  await prefs.setString('whatsnew.seen', appVersion);
  final news = newsFor(appVersion);
  if (news == null || !context.mounted) return;
  await Navigator.push(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => WhatsNewScreen(only: news)));
}

/// Liste des nouveautés : [only] pour une seule version (après une mise à jour), sinon toutes.
class WhatsNewScreen extends StatelessWidget {
  final NewsRelease? only;
  final List<NewsRelease> releases;
  final String title;
  const WhatsNewScreen({super.key, this.only, this.releases = newsReleases, this.title = 'Nouveautés'});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final list = only == null ? releases : [only!];
    return Scaffold(
      appBar: AppBar(title: Text(only == null ? title : 'Nouveautés de la version ${only!.version}')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
        for (final r in list) ...[
          if (only == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
              child: Text('Version ${r.version}${r.version == appVersion ? ' (installée)' : ''}'
                  '${r.ownerOnly && releases != newsReleases ? ' · propriétaire seulement' : ''}',
                  style: text.titleMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
            ),
          for (final i in r.items)
            Card(
              child: ListTile(
                leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(i.icon, color: cs.onPrimaryContainer)),
                title: Text(i.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Padding(padding: const EdgeInsets.only(top: 4), child: Text(i.text)),
              ),
            ),
        ],
        if (only != null) ...[
          const SizedBox(height: 16),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('C’est parti !')),
          const SizedBox(height: 8),
          Text('Tu retrouves cette liste dans Outils > Nouveautés.',
              textAlign: TextAlign.center, style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ],
      ]),
    );
  }
}

/// Texte court des nouveautés (pour la fenêtre de mise à jour), à partir des notes publiées.
String shortNotes(String notes, {int max = 700}) {
  final t = notes.replaceAll(RegExp(r'^#+\s*', multiLine: true), '').replaceAll('**', '').trim();
  return t.length <= max ? t : '${t.substring(0, max).trimRight()}…';
}
