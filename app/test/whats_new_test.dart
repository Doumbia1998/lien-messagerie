import 'dart:io';

import 'package:axis/config.dart';
import 'package:axis/services/updater.dart';
import 'package:axis/ui/whats_new.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('les nouveautés de la version installée existent, aussi dans docs/NOUVEAUTES.md (texte de la version GitHub)', () {
    final doc = File('../docs/NOUVEAUTES.md').readAsStringSync();
    expect(doc, contains('## $appVersion'));
    final section = notesSection(doc, appVersion);
    if (isOwnerOnlyVersion(appVersion)) {
      // Version « propriétaire seulement » : rien pour les utilisateurs, seulement la marque.
      expect(newsFor(appVersion), isNull, reason: '$appVersion ne concerne que le propriétaire : pas de nouveautés');
      expect(isOwnerOnlyNotes(section), isTrue, reason: 'ajoute $ownerOnlyMarker sous « ## $appVersion » dans docs/NOUVEAUTES.md');
      expect(visibleNotes(section), isEmpty);
      return;
    }
    final news = newsFor(appVersion);
    expect(news, isNotNull, reason: 'ajoute les nouveautés de $appVersion dans whats_new.dart (ou marque-la ownerOnly)');
    for (final i in news!.items) {
      expect(doc, contains('**${i.title.replaceAll('’', "'")}**'));
    }
  });

  test('chaque version a son entrée dans le journal technique', () {
    expect(ownerNewsReleases.any((r) => r.version == appVersion), isTrue);
  });

  test('marque « propriétaire seulement » dans les notes de version', () {
    final r = AppRelease('9.9.9', '$ownerOnlyMarker\n', 'u', null, null);
    expect(r.ownerOnly, isTrue);
    expect(r.notes, isEmpty);
    final n = AppRelease('9.9.9', '- **Lives** : direct', 'u', null, null);
    expect(n.ownerOnly, isFalse);
    expect(n.notes, '- **Lives** : direct');
    expect(notesSection('## 2.0.0\n\nA\n\n## 1.0.0\n\nB', '2.0.0'), 'A');
  });

  test('texte court des notes', () {
    expect(shortNotes('## Titre\n- **Lives** : direct'), 'Titre\n- Lives : direct');
    expect(shortNotes('a' * 800).length, 701);
  });
}
