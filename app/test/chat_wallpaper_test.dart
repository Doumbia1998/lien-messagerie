import 'dart:typed_data';

import 'package:axis/services/chat_wallpaper.dart';
import 'package:axis/ui/wallpaper_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('une grande photo est réduite à 1280 px en JPEG', () {
    final big = Uint8List.fromList(img.encodePng(img.Image(width: 3000, height: 2000)));
    final small = ChatWallpaper.shrinkPhoto(big)!;
    final out = img.decodeJpg(small)!;
    expect(out.width, 1280);
    expect(out.height, 853);
  });

  test('un fichier qui n\'est pas une image est refusé', () {
    expect(ChatWallpaper.shrinkPhoto(Uint8List.fromList([1, 2, 3])), isNull);
  });

  testWidgets('écran Fond d\'écran : choisir une couleur puis Axis Free', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final w = ChatWallpaper.instance;
    await w.load();
    expect(w.kind, WallpaperKind.axis);
    await tester.pumpWidget(const MaterialApp(home: WallpaperScreen()));
    await tester.pump();
    await tester.tap(find.byTooltip('Menthe'));
    await tester.pump();
    expect(w.kind, WallpaperKind.color);
    expect(w.label, 'Couleur : Menthe');
    await tester.tap(find.text('Dessins Axis Free'));
    await tester.pump();
    expect(w.kind, WallpaperKind.axis);
    expect(w.decoration(Brightness.dark)?.color, ChatWallpaper.axisDark);
  });
}
