// Recherche de texte sans tenir compte des majuscules ni des accents
// (« ecole » trouve « École »). Utilisée par la recherche des Outils et
// la recherche dans une discussion.

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a',
  'ç': 'c',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
  'ñ': 'n',
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
  'ý': 'y', 'ÿ': 'y',
  '’': "'", 'ʼ': "'",
};

/// Minuscules, sans accents. Garde exactement la même longueur que le texte
/// d'origine, pour que les positions trouvées servent à surligner l'original.
String foldText(String s) {
  final out = StringBuffer();
  for (final unit in s.codeUnits) {
    final ch = String.fromCharCode(unit);
    var low = ch.toLowerCase();
    if (low.length != 1) low = ch;
    out.write(_accents[low] ?? low);
  }
  return out.toString();
}

/// Vrai si [text] contient [query] (sans majuscules ni accents).
bool textMatches(String text, String query) {
  final q = foldText(query.trim());
  return q.isEmpty || foldText(text).contains(q);
}

/// Vrai si chaque mot de [query] se trouve dans l'un des [fields].
bool allWordsMatch(Iterable<String> fields, String query) {
  final hay = foldText(fields.join(' '));
  return foldText(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).every(hay.contains);
}

/// Positions (début, fin) de chaque occurrence de [query] dans [text].
List<(int, int)> matchRanges(String text, String query) {
  final q = foldText(query.trim());
  if (q.isEmpty) return const [];
  final hay = foldText(text);
  final out = <(int, int)>[];
  var i = hay.indexOf(q);
  while (i >= 0) {
    out.add((i, i + q.length));
    i = hay.indexOf(q, i + q.length);
  }
  return out;
}
