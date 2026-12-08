import 'package:axis/services/search_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sans majuscules ni accents', () {
    expect(textMatches('Rendez-vous à l’École demain', 'ecole'), isTrue);
    expect(textMatches('Mise à jour', 'MISE A JOUR'), isTrue);
    expect(textMatches('Bonjour', 'soir'), isFalse);
  });

  test('positions pour surligner le texte d’origine', () {
    expect(matchRanges('Été, été, ETE', 'ete'), [(0, 3), (5, 8), (10, 13)]);
    expect(matchRanges('abc', ''), isEmpty);
  });

  test('tous les mots, dans n’importe quel ordre', () {
    expect(allWordsMatch(['Rechercher une mise à jour', 'version'], 'jour version'), isTrue);
    expect(allWordsMatch(['Compte Business'], 'business photo'), isFalse);
  });

  test('foldText garde la même longueur', () {
    const s = 'Ça va, Émile ? Où ça ?';
    expect(foldText(s).length, s.length);
  });
}
