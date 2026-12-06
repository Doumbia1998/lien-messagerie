import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:axis/services/whatsapp_import.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('export Android en français, messages sur plusieurs lignes et pièces jointes', () {
    const txt = '06/12/2026 14:28 - Les messages et les appels sont chiffrés de bout en bout.\n'
        '06/12/2026 14:30 - Mld: Bonjour\n'
        'ça va ?\n'
        '06/12/2026 14:31 - Sira: IMG-20261206-WA0001.jpg (fichier joint)\n'
        '06/12/2026 14:32 - Sira: PTT-20261206-WA0002.opus (fichier joint)\n'
        '13/12/2026 09:05 - Mld: <Médias omis>\n';
    final m = parseWhatsAppText(txt);
    expect(m.length, 4);
    expect(m[0].sender, 'Mld');
    expect(m[0].text, 'Bonjour\nça va ?');
    expect(m[0].time, DateTime(2026, 12, 6, 14, 30));
    expect(m[1].attachment, 'IMG-20261206-WA0001.jpg');
    expect(m[2].attachment, 'PTT-20261206-WA0002.opus');
    expect(m[3].mediaOmitted, true);
    expect(m[3].time, DateTime(2026, 12, 13, 9, 5));
  });

  test('export iPhone avec secondes et pièce jointe', () {
    const txt = '‎[06/12/2026 14:30:15] Mld: Salut\n'
        '[06/12/2026 14:31:02] Sira: ‎<pièce jointe : 00000012-PHOTO-2026-12-06-14-31-02.jpg>\n';
    final m = parseWhatsAppText(txt);
    expect(m.length, 2);
    expect(m[0].time, DateTime(2026, 12, 6, 14, 30, 15));
    expect(m[1].attachment, '00000012-PHOTO-2026-12-06-14-31-02.jpg');
  });

  test('export anglais (mois en premier, AM/PM)', () {
    const txt = '12/26/26, 2:30 PM - Awa: Hello\n12/26/26, 12:05 AM - Awa: Late';
    final m = parseWhatsAppText(txt);
    expect(m[0].time, DateTime(2026, 12, 26, 14, 30));
    expect(m[1].time, DateTime(2026, 12, 26, 0, 5));
  });

  test('archive .zip avec médias', () {
    final a = Archive()
      ..addFile(ArchiveFile.bytes('WhatsApp Chat with Sira.txt', utf8.encode('06/12/2026 14:31 - Sira: IMG-1.jpg (fichier joint)\n')))
      ..addFile(ArchiveFile.bytes('IMG-1.jpg', [1, 2, 3]));
    final zip = Uint8List.fromList(ZipEncoder().encode(a));
    final e = parseWhatsAppExport('export.zip', zip);
    expect(e.messages.single.attachment, 'IMG-1.jpg');
    expect(e.files['IMG-1.jpg'], [1, 2, 3]);
    expect(e.senders, ['Sira']);
  });

  test('partage Android en plusieurs fichiers (.txt + médias)', () {
    final e = parseWhatsAppFiles([
      ('IMG-1.jpg', Uint8List.fromList([4, 5])),
      ('Discussion WhatsApp avec Sira.txt', Uint8List.fromList(utf8.encode('06/12/2026 14:31 - Sira: IMG-1.jpg (fichier joint)\n'))),
    ]);
    expect(e.messages.single.attachment, 'IMG-1.jpg');
    expect(e.files['IMG-1.jpg'], [4, 5]);
  });

  test('événements WhatsApp (messages éphémères, sans auteur) marqués système', () {
    const txt = '21/07/2026 10:00 - Les messages et les appels sont chiffrés de bout en bout.\n'
        '21/07/2026 10:01 - Mld: \u200eTiguida Cousine Sira a mis à jour le délai avant disparition. Modifier le délai\n'
        '21/07/2026 10:02 - Vous avez désactivé les messages éphémères. Modifier le délai\n'
        '21/07/2026 10:03 - Tiguida: Bonjour';
    final m = parseWhatsAppText(txt);
    expect(m.length, 3);
    expect(m[0].system, isTrue);
    expect(m[1].system, isTrue);
    expect(m[1].sender, '');
    expect(m[2].system, isFalse);
    expect(WaExport(m, {}).senders, ['Tiguida']);
  });

  test('contact deviné depuis le nom du fichier, et « moi » deviné', () {
    expect(whatsAppContactFromFileName('Discussion WhatsApp avec Tiguida Cousine Sira.txt'), 'Tiguida Cousine Sira');
    expect(whatsAppContactFromFileName('WhatsApp Chat with Awa (1).zip'), 'Awa');
    expect(whatsAppContactFromFileName('photo.jpg'), isNull);
    final m = parseWhatsAppText('21/07/2026 10:03 - Tiguida Cousine Sira: Bonjour\n21/07/2026 10:04 - Mld: Salut');
    expect(guessMe(WaExport(m, {}), 'Tiguida Cousine Sira'), 'Mld');
    expect(guessMe(WaExport(m, {}), 'Inconnu'), isNull);
  });

  test('durée des vocaux Ogg Opus', () {
    // En-tête OpusHead (pre-skip 312) puis dernière page à 48000*2+312 échantillons : 2 s.
    final b = BytesBuilder();
    List<int> page(int granule, List<int> payload) {
      final g = List<int>.generate(8, (k) => (granule >> (8 * k)) & 0xff);
      return [...'OggS'.codeUnits, 0, 0, ...g, ...List.filled(13, 0), ...payload];
    }
    b.add(page(0, [...'OpusHead'.codeUnits, 1, 1, 312 & 0xff, 312 >> 8, 0, 0, 0, 0]));
    b.add(page(48000 * 2 + 312, List.filled(40, 0)));
    expect(audioDurationMs(b.toBytes()), 2000);
  });
}
