import 'package:material_ui/material_ui.dart';

/// Texte affiché pendant la bêta, quand le serveur n'en fournit pas (serveur plus ancien).
const betaPaymentsNotice = 'Axis Free est en version bêta. L’application est ouverte à un groupe d’utilisateurs invités '
    'pendant que nous finalisons les démarches officielles (enregistrement de la société, déclaration auprès de l’APDP, '
    'dépôt de la marque). Vos messages restent chiffrés de bout en bout et personne, pas même nous, ne peut les lire. '
    'Les fonctions payantes seront proposées une fois ces démarches terminées. Merci de votre confiance.';

/// Carte « Version bêta » : affichée à la place des paiements tant que le propriétaire ne les a pas ouverts.
class BetaNotice extends StatelessWidget {
  const BetaNotice({super.key, this.extra});

  /// Phrase ajoutée sous le message (ex. « Ton espace gratuit de 1 Go reste disponible. »).
  final String? extra;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: cs.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.science_outlined, color: cs.onSecondaryContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Version bêta', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: cs.onSecondaryContainer)),
              const SizedBox(height: 6),
              Text(betaPaymentsNotice, style: TextStyle(color: cs.onSecondaryContainer)),
              if (extra != null) ...[
                const SizedBox(height: 8),
                Text(extra!, style: TextStyle(fontWeight: FontWeight.w600, color: cs.onSecondaryContainer)),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}
