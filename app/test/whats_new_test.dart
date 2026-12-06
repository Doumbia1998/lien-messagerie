import 'dart:io';

import 'package:axis/config.dart';
import 'package:axis/ui/whats_new.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('les nouveautés de la version installée existent, aussi dans docs/NOUVEAUTES.md (texte de la version GitHub)', () {
    final news = newsFor(appVersion);
    expect(news, isNotNull, reason: 'ajoute les nouveautés de $appVersion dans whats_new.dart');
    final doc = File('../docs/NOUVEAUTES.md').readAsStringSync();
    expect(doc, contains('## $appVersion'));
    for (final i in news!.items) {
      expect(doc, contains('**${i.title.replaceAll('’', "'")}**'));
    }
  });

  test('texte court des notes', () {
    expect(shortNotes('## Titre\n- **Lives** : direct'), 'Titre\n- Lives : direct');
    expect(shortNotes('a' * 800).length, 701);
  });
}
