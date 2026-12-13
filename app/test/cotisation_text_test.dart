import 'package:axis/services/cotisation_text.dart';
import 'package:axis/ui/cotisation_screens.dart' show cotisationReport;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('montants en FCFA lisibles', () {
    expect(formatFcfa(5000), '5 000 F');
    expect(formatFcfa(150000), '150 000 F');
    expect(formatFcfa(500), '500 F');
    expect(formatFcfa(null), 'libre');
  });

  test('compte à rebours en jours', () {
    final now = DateTime(2026, 12, 13, 22);
    expect(eventCountdown(DateTime(2026, 12, 14, 10), now: now), 'demain');
    expect(eventCountdown(DateTime(2026, 12, 13, 23), now: now), 'aujourd’hui');
    expect(eventCountdown(DateTime(2026, 12, 20, 10), now: now), 'dans 7 jours');
  });

  test('notifications : annonce, rappel à qui n’a pas payé, cotisation reçue', () {
    final base = {
      'kind': 'cotisation', 'id': 'c1', 'type': 'bapteme', 'title': 'Baptême chez Moussa', 'groupName': 'Grin',
      'eventAt': DateTime(2026, 12, 20, 10).millisecondsSinceEpoch, 'amount': 5000, 'collector': 'Fatoumata Doumbia',
      'due': true, 'paid': false,
    };
    final created = cotisationNotice({...base, 'action': 'created', 'by': 'Mohamed'})!;
    expect(created.title, 'Nouvelle cotisation · Grin');
    expect(created.body, contains('Mohamed annonce : Baptême chez Moussa le dimanche 20 décembre'));
    expect(created.body, contains(' à 10 h.'));
    expect(created.body, contains('5 000 F, à remettre à Fatoumata Doumbia'));

    final veille = cotisationNotice({...base, 'action': 'reminder', 'step': 'veille'})!;
    expect(veille.title, '👶 Baptême chez Moussa demain');
    expect(veille.body, contains('Tu n’as pas encore cotisé'));
    final paidVeille = cotisationNotice({...base, 'action': 'reminder', 'step': 'veille', 'paid': true})!;
    expect(paidVeille.body, isNot(contains('pas encore cotisé')));

    final paid = cotisationNotice({...base, 'action': 'paid', 'paidAmount': 5000, 'paid': true})!;
    expect(paid.body, 'Fatoumata Doumbia a noté ta cotisation de 5 000 F pour Baptême chez Moussa. Merci !');
    expect(cotisationNotice({...base, 'action': 'changed'}), isNull);
  });

  test('point de la cotisation à partager dans le groupe', () {
    final text = cotisationReport({
      'kind': 'mariage', 'title': 'Mariage de Mohamed', 'eventAt': DateTime(2026, 12, 27, 15).millisecondsSinceEpoch,
      'total': 10000, 'remaining': 5000,
      'people': [
        {'name': 'Fatoumata Doumbia', 'paid': true, 'amount': 5000, 'due': true},
        {'name': 'Moussa', 'paid': true, 'amount': 5000, 'due': true},
        {'name': 'Awa', 'paid': false, 'due': true},
        {'name': 'Mohamed', 'paid': false, 'due': false},
      ],
    });
    expect(text, contains('Collecté : 10 000 F · reste : 5 000 F'));
    expect(text, contains('Ont cotisé (2)'));
    expect(text, contains('Pas encore (1) :\n• Awa'));
    expect(text, isNot(contains('• Mohamed')));
  });
}
