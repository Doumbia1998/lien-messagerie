import 'package:axis/services/translator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('texte traduisible : message, légende, jamais un message supprimé', () {
    expect(translatableText({'type': 'text', 'text': ' Hello '}), 'Hello');
    expect(translatableText({'type': 'image', 'caption': 'Merci'}), 'Merci');
    expect(translatableText({'type': 'image'}), isNull);
    expect(translatableText({'type': 'deleted', 'text': 'x'}), isNull);
    expect(translatableText({'type': 'text', 'text': '   '}), isNull);
  });

  test('noms de langues en français', () {
    expect(fromLanguage('en'), "de l'anglais");
    expect(fromLanguage('ar'), "de l'arabe");
    expect(fromLanguage('fr'), 'du français');
    expect(languageName('zh-TW'), 'Chinois');
  });
}
