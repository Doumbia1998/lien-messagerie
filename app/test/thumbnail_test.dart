import 'dart:io';
import 'dart:ui' as ui;

import 'package:axis/services/image_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('photo de profil : recadrage carré et réduction', (tester) async {
    await tester.runAsync(() async {
      final src = File('assets/logo.png').readAsBytesSync();
      final out = await squareThumbnail(src, size: 128);
      final img = (await (await ui.instantiateImageCodec(out)).getNextFrame()).image;
      expect(img.width, 128);
      expect(img.height, 128);
      expect(out.sublist(1, 4), [0x50, 0x4e, 0x47]); // PNG
    });
  });
}
