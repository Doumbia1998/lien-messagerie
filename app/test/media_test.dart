import 'dart:convert';
import 'dart:typed_data';

import 'package:axis/crypto/e2ee.dart';
import 'package:axis/services/image_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('pièce jointe : chiffrement puis déchiffrement (hors du fil principal)', () async {
    final data = Uint8List.fromList(List.generate(300000, (i) => i % 251));
    final enc = await encryptFile(data);
    expect(enc.blob.length, data.length + 16);
    expect(await decryptFile(enc.blob, enc.key, enc.nonce), data);
  });

  test('grande photo : réduite à 1600 px en JPEG, avec dimensions et vignette', () async {
    final big = img.Image(width: 4000, height: 3000);
    img.fill(big, color: img.ColorRgb8(200, 80, 40));
    final png = Uint8List.fromList(img.encodePng(big));
    final p = await prepareImageForSending(png, 'photo.png');
    expect(p.name, 'photo.jpg');
    final out = img.decodeJpg(p.bytes)!;
    expect(out.width, 1600);
    expect(out.height, 1200);
    expect((p.width, p.height), (4000, 3000));
    expect(base64.decode(p.thumb!).length, lessThan(2000));
  });

  test('fichier illisible : envoyé tel quel', () async {
    final junk = Uint8List.fromList([1, 2, 3, 4]);
    final p = await prepareImageForSending(junk, 'x.heic');
    expect(p.bytes, junk);
    expect(p.thumb, isNull);
  });
}
