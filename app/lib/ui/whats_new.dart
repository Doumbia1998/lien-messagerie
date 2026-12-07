// « Nouveautés » : ce qui vient d'être ajouté, montré une fois après chaque mise à jour,
// puis toujours consultable dans Outils > Nouveautés. Garder docs/NOUVEAUTES.md identique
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
  const NewsRelease(this.version, this.items);
}

/// Du plus récent au plus ancien.
const newsReleases = [
  NewsRelease('1.14.8', [
    NewsItem(Icons.storefront_rounded, 'Axis Store (bêta)',
        'La boutique d’Axis Free : touche l’icône boutique en haut de l’écran. Produits classés par catégories, avec photo, '
            'prix en CFA et étiquette « Nouveauté ! », panier, et un bouton pour écrire au vendeur.'),
    NewsItem(Icons.add_business_rounded, 'Vends tes produits',
        'Axis Store › Ma boutique : demande à ouvrir ta boutique. Le propriétaire d’Axis Free valide ta demande, '
            'puis vérifie chaque produit avant qu’il soit publié.'),
    NewsItem(Icons.star_rounded, 'Avis et signalement',
        'Chaque boutique a des avis de 1 à 5 étoiles et un bouton « Signaler » pour prévenir le propriétaire.'),
    NewsItem(Icons.account_balance_wallet_rounded, 'Paiement bientôt',
        'Le paiement par Orange Money, Moov Money ou Wave arrive après la bêta : l’argent sera gardé par Axis Free '
            'jusqu’à ce que tu confirmes la réception. Pour l’instant, la commande s’envoie au vendeur par message.'),
  ]),
  NewsRelease('1.14.6', [
    NewsItem(Icons.dark_mode_rounded, 'Mode sombre',
        'Dans Outils › Général, choisis l’apparence : clair, automatique (comme ton téléphone) ou sombre.'),
    NewsItem(Icons.palette_rounded, 'Style Gradient ou Neutre',
        'Gradient garde les couleurs d’Axis Free avec une barre du haut en dégradé ; Neutre donne des fonds gris plus sobres.'),
  ]),
  NewsRelease('1.14.5', [
    NewsItem(Icons.volume_up_rounded, 'Son plus fort',
        'Les vocaux et les appels s’entendent beaucoup mieux : le son est amplifié (sans saturer) sur iPhone et dans le navigateur, '
            'et le son des appels est plus fort sur Android.'),
    NewsItem(Icons.mic_rounded, 'Vocaux enregistrés plus fort',
        'Le micro règle lui-même le niveau de ta voix : tes vocaux arrivent à un bon volume, même si tu parles un peu loin du téléphone.'),
  ]),
  NewsRelease('1.14.4', [
    NewsItem(Icons.toggle_on_rounded, 'Paiements réglables un par un',
        'Dans l’Espace propriétaire, une case pour chaque paiement : stockage, offre Live et activation Business. '
            'Tant qu’une case n’est pas cochée, l’offre affiche « Pas disponible pour le moment » et rien n’est demandé.'),
  ]),
  NewsRelease('1.14.3', [
    NewsItem(Icons.system_update_rounded, 'Mises à jour plus fiables',
        'Plus d’erreur « Serveur des mises à jour indisponible (403) » : si GitHub limite les vérifications, '
            'l’appli passe par la page publique des versions.'),
    NewsItem(Icons.notifications_active_rounded, 'Réveil des téléphones',
        'Le serveur accepte la clé Firebase quelle que soit la façon dont elle a été collée, et l’Espace propriétaire '
            'explique pourquoi le réveil serait désactivé.'),
  ]),
  NewsRelease('1.14.2', [
    NewsItem(Icons.ring_volume_rounded, 'Appels réparés',
        'L’appel arrive et sonne à nouveau chez ton contact, même si sa connexion change au moment où tu appelles. '
            'Ton écran affiche « Appel… », puis « Ça sonne… » dès que son téléphone sonne vraiment.'),
    NewsItem(Icons.phone_missed_rounded, 'Notification « Appel manqué »',
        'Si on t’appelle et que ton téléphone n’a pas pu sonner à temps, tu reçois quand même une notification « Appel manqué », '
            'et l’appel apparaît dans l’onglet Appels.'),
  ]),
  NewsRelease('1.14.1', [
    NewsItem(Icons.photo_rounded, 'Photos qui s’affichent tout de suite',
        'Un aperçu flou apparaît dès l’arrivée du message, puis la photo nette en quelques instants. '
            'Les photos déjà vues restent sur le téléphone et s’ouvrent sans attendre.'),
    NewsItem(Icons.compress_rounded, 'Photos plus légères',
        'Les photos envoyées sont allégées (souvent 10 fois moins lourdes) tout en restant nettes : '
            'envoi plus rapide et moins de données mobiles.'),
  ]),
  NewsRelease('1.14.0', [
    NewsItem(Icons.ring_volume_rounded, 'Appels qui sonnent appli fermée',
        'Si l’appli de ton contact est fermée ou endormie par Android, son téléphone est réveillé et l’appel sonne chez lui. '
            'Ton écran affiche « Ça sonne… » et continue d’essayer pendant une minute au lieu d’abandonner tout de suite.'),
    NewsItem(Icons.battery_saver_rounded, 'Guide batterie',
        'Outils > « Recevoir les appels appli fermée » : vérifie la batterie, les notifications et le plein écran, '
            'avec les réglages pas à pas pour Samsung (Z Fold, Galaxy), Xiaomi, Tecno, Oppo et les autres.'),
    NewsItem(Icons.mark_chat_unread_rounded, 'Messages plus fiables',
        'Un téléphone mis en veille par Android est maintenant détecté et réveillé : les messages arrivent dès qu’il a Internet.'),
  ]),
  NewsRelease('1.13.0', [
    NewsItem(Icons.videocam_rounded, 'Lives',
        'Diffuse en direct pour tes contacts depuis l’onglet Story. Ils regardent, commentent et envoient des cœurs, '
            'avec un compteur de spectateurs. Un Live gratuit accueille 50 spectateurs ; l’offre Live permet d’en avoir beaucoup plus.'),
    NewsItem(Icons.amp_stories_rounded, 'Stories',
        'Publie un texte, une photo ou une vidéo visible 24 heures par tes contacts, chiffré de bout en bout. '
            'Réactions, commentaires et liste des vues.'),
    NewsItem(Icons.filter_list_rounded, 'Filtres des discussions',
        'Tout, Non lues, Favoris, Groupes, et tes propres listes pour retrouver vite une discussion.'),
    NewsItem(Icons.lock_rounded, 'Verrouillage de l’appli',
        'Code, mot de passe, empreinte ou visage à l’ouverture, avec délai automatique et code oublié.'),
    NewsItem(Icons.science_outlined, 'Version bêta',
        'Axis Free est en bêta : les offres payantes (stockage, Live, Business) seront proposées après les démarches officielles. '
            'Rien à payer pour l’instant.'),
  ]),
];

NewsRelease? newsFor(String version) => newsReleases.where((r) => r.version == version).firstOrNull;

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
  const WhatsNewScreen({super.key, this.only});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final list = only == null ? newsReleases : [only!];
    return Scaffold(
      appBar: AppBar(title: Text(only == null ? 'Nouveautés' : 'Nouveautés de la version ${only!.version}')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
        for (final r in list) ...[
          if (only == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
              child: Text('Version ${r.version}${r.version == appVersion ? ' (installée)' : ''}',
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
