// Cotisations du grin : textes simples (types d'événement, montants, dates, notifications).

const cotisationKinds = ['bapteme', 'mariage', 'deces', 'autre'];

String cotisationKindLabel(String? kind) => switch (kind) {
      'bapteme' => 'Baptême',
      'mariage' => 'Mariage',
      'deces' => 'Décès',
      _ => 'Événement',
    };

String cotisationEmoji(String? kind) => switch (kind) {
      'bapteme' => '👶',
      'mariage' => '💍',
      'deces' => '🕊️',
      _ => '🎉',
    };

/// 15000 -> « 15 000 F »
String formatFcfa(num? n) {
  if (n == null) return 'libre';
  final s = n.round().abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return '$b F';
}

const _days = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
const _months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];

/// « samedi 20 décembre à 10 h » (minutes seulement si besoin).
String formatEventDate(DateTime d) {
  final h = d.minute == 0 ? '${d.hour} h' : '${d.hour} h ${d.minute.toString().padLeft(2, '0')}';
  return '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}${d.year != DateTime.now().year ? ' ${d.year}' : ''} à $h';
}

/// « aujourd'hui », « demain », « dans 5 jours », « il y a 2 jours ».
String eventCountdown(DateTime d, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final days = DateTime(d.year, d.month, d.day).difference(DateTime(n.year, n.month, n.day)).inDays;
  if (days == 0) return 'aujourd’hui';
  if (days == 1) return 'demain';
  if (days == -1) return 'hier';
  if (days > 1) return 'dans $days jours';
  return 'il y a ${-days} jours';
}

/// Notification à afficher pour un événement « cotisation » reçu du serveur (null : rien à montrer).
({String title, String body})? cotisationNotice(Map<String, dynamic> p) {
  final kind = p['type'] as String?;
  final title = '${cotisationEmoji(kind)} ${p['title'] ?? cotisationKindLabel(kind)}';
  final group = (p['groupName'] as String?)?.isNotEmpty == true ? ' · ${p['groupName']}' : '';
  final at = p['eventAt'] is num ? DateTime.fromMillisecondsSinceEpoch((p['eventAt'] as num).toInt()) : null;
  final when = at != null ? formatEventDate(at) : '';
  final amount = p['amount'] is num ? formatFcfa(p['amount'] as num) : null;
  final due = p['due'] != false;
  final paid = p['paid'] == true;
  final collector = p['collector'] ?? 'le collecteur';
  final give = amount != null ? 'Cotisation conseillée : $amount, à remettre à $collector.' : 'Cotisation libre, à remettre à $collector.';
  switch (p['action']) {
    case 'created':
      return (
        title: 'Nouvelle cotisation$group',
        body: '${p['by'] ?? 'Un membre'} annonce : ${p['title']} le $when.${due ? ' $give' : ''}',
      );
    case 'moved':
      return (title: 'Date changée$group', body: '${p['title']} : maintenant le $when.');
    case 'cancelled':
      return (title: 'Cotisation annulée$group', body: '${p['by'] ?? 'Le collecteur'} a annulé « ${p['title']} ».');
    case 'paid':
      return (
        title: 'Cotisation reçue ✅',
        body: '$collector a noté ta cotisation de ${formatFcfa(p['paidAmount'] as num?)} pour ${p['title']}. Merci !',
      );
    case 'reminder':
      final step = p['step'];
      final unpaid = due && !paid ? ' Tu n’as pas encore cotisé : $give' : '';
      if (step == 'relance') {
        return (title: 'Rappel de cotisation$group', body: '${p['title']} le $when.$unpaid');
      }
      if (step == 'j3') return (title: '$title dans 3 jours', body: 'Le $when.$unpaid');
      if (step == 'veille') return (title: '$title demain', body: 'C’est demain, $when.$unpaid');
      if (step == 'jour') return (title: '$title aujourd’hui', body: 'C’est aujourd’hui, $when.$unpaid');
      return null;
  }
  return null;
}
