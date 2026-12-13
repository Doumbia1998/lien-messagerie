import 'package:flutter_test/flutter_test.dart';
import 'package:axis/state/app_state.dart';

void main() {
  final names = {'a': 'Awa', 'm': 'Moussa', 'f': 'Fanta', 'me': 'Lassine'};
  Map<String, dynamic> ev(String action, String actor, List<String> targets) =>
      {'action': action, 'actor': actor, 'targets': targets, 'names': names, 'groupName': 'Famille'};

  test('lignes d’événements de groupe comme WhatsApp', () {
    expect(groupEventText(ev('member_added', 'a', ['m', 'f']), 'me'), 'Awa a ajouté Moussa et Fanta');
    expect(groupEventText(ev('member_added', 'me', ['m']), 'me'), 'Vous avez ajouté Moussa');
    expect(groupEventText(ev('member_added', 'a', ['me']), 'me'), 'Awa vous a ajouté');
    expect(groupEventText(ev('member_added', 'a', ['me', 'm']), 'me'), 'Awa vous a ajouté, ainsi que Moussa');
    expect(groupEventText(ev('member_joined', 'm', ['m']), 'me'), 'Moussa a rejoint le groupe avec le code d’invitation');
    expect(groupEventText(ev('member_left', 'f', ['f']), 'me'), 'Fanta a quitté le groupe');
    expect(groupEventText(ev('member_removed', 'a', ['m']), 'me'), 'Awa a retiré Moussa');
    expect(groupEventText(ev('member_removed', 'a', ['me']), 'me'), isNull);
    expect(groupEventText(ev('created', 'a', ['me']), 'me'), 'Awa a créé le groupe « Famille » et vous a ajouté');
    expect(groupEventText(ev('updated', 'a', []), 'me'), isNull);
  });
}
