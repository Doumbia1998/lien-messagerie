import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:axis/services/story_edit.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// Applique une matrice de couleur à un pixel (r, g, b de 0 à 255).
List<double> apply(ColorMatrix m, List<double> rgb) => [
      for (var r = 0; r < 3; r++) m[r * 5] * rgb[0] + m[r * 5 + 1] * rgb[1] + m[r * 5 + 2] * rgb[2] + m[r * 5 + 4],
    ];

Future<ui.Image> solid(int w, int h, Color c) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = c);
  return rec.endRecording().toImage(w, h);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('filtres', () {
    test('combiner avec l’identité ne change rien', () {
      final m = saturationMatrix(0.3);
      expect(combineMatrices(identityMatrix, m), m);
      expect(combineMatrices(m, identityMatrix), m);
    });

    test('noir et blanc : les trois couleurs deviennent égales', () {
      final out = apply(saturationMatrix(0), [200, 40, 90]);
      expect(out[0], closeTo(out[1], 1e-9));
      expect(out[1], closeTo(out[2], 1e-9));
    });

    test('combiner = appliquer l’une après l’autre', () {
      final a = brightnessMatrix(0.3), b = contrastMatrix(0.5);
      final px = [120.0, 30.0, 220.0];
      final twoSteps = apply(b, apply(a, px));
      final once = apply(combineMatrices(a, b), px);
      for (var i = 0; i < 3; i++) {
        expect(once[i], closeTo(twoSteps[i], 1e-9));
      }
    });

    test('réglages neutres par défaut', () {
      final a = StoryAdjust();
      expect(a.isNeutral, isTrue);
      expect(a.matrix, identityMatrix);
      a.brightness = 0.5;
      expect(a.isNeutral, isFalse);
      expect(apply(a.matrix, [100, 100, 100])[0], greaterThan(100));
    });

    test('chaque filtre a une matrice valide', () {
      for (final f in storyFilters) {
        expect(f.matrix.length, 20, reason: f.name);
      }
    });
  });

  group('calques', () {
    test('toucher un texte le sélectionne, à côté non', () {
      const size = Size(400, 700);
      final layers = [StoryLayer.text('Bonjour', x: 0.5, y: 0.5)];
      expect(hitLayer(layers, size, const Offset(200, 350)), 0);
      expect(hitLayer(layers, size, const Offset(20, 40)), isNull);
    });

    test('le calque du dessus est choisi en premier', () {
      const size = Size(400, 700);
      final layers = [StoryLayer.sticker('🔥', x: 0.5, y: 0.5), StoryLayer.sticker('⭐', x: 0.5, y: 0.5)];
      expect(hitLayer(layers, size, const Offset(200, 350)), 1);
    });

    test('la taille suit la largeur de l’image', () {
      final l = StoryLayer.text('Axis', size: 0.1);
      final small = layoutLayer(l, const Size(300, 500));
      final big = layoutLayer(l, const Size(1200, 2000));
      expect(big.box.width / small.box.width, closeTo(4, 0.3));
    });
  });

  test('fitSize réduit le côté le plus long', () {
    expect(fitSize(4000, 3000, 1920), const Size(1920, 1440));
    expect(fitSize(800, 600, 1920), const Size(800, 600));
  });

  test('extension de vidéo d’après le type', () {
    expect(videoExtFor('video/webm;codecs=vp8'), 'webm');
    expect(videoExtFor('video/mp4'), 'mp4');
    expect(videoExtFor(null), 'mp4');
  });

  test('recadrer et tourner', () async {
    final src = await solid(200, 100, const Color(0xFF0A8FD0));
    final crop = await cropAndRotate(src, const Rect.fromLTRB(0, 0, 0.5, 1), 0);
    expect([crop.width, crop.height], [100, 100]);
    final turned = await cropAndRotate(src, const Rect.fromLTRB(0, 0, 1, 1), 1);
    expect([turned.width, turned.height], [100, 200]);
  });

  test('photo finale en JPEG avec filtre, texte et dessin', () async {
    final src = await solid(640, 480, const Color(0xFF808080));
    final adjust = StoryAdjust()..filter = storyFilters.indexWhere((f) => f.name == 'Noir et blanc');
    final strokes = [StoryStroke(0xFFFF0000, 0.02)..points.addAll(const [Offset(0.1, 0.1), Offset(0.4, 0.4)])];
    final jpg = await renderStoryPhoto(src, adjust: adjust, layers: [StoryLayer.text('Salut')], strokes: strokes);
    final decoded = img.decodeJpg(jpg)!;
    expect([decoded.width, decoded.height], [640, 480]);
  });

  test('calque vidéo transparent à la taille de la vidéo', () async {
    final png = await renderVideoOverlay(const Size(720, 1280), layers: [StoryLayer.sticker('🎉')], strokes: []);
    final decoded = img.decodePng(Uint8List.fromList(png))!;
    expect([decoded.width, decoded.height], [720, 1280]);
    // Un coin sans rien dessus reste transparent.
    expect(decoded.getPixel(2, 2).a, 0);
  });

  test('logo Axis Free sur la photo enregistrée', () async {
    final src = await solid(720, 1280, const Color(0xFF203040));
    final plain = img.decodeJpg(await renderStoryPhoto(src, adjust: StoryAdjust(), layers: [], strokes: []))!;
    final marked = img.decodeJpg(
        await renderStoryPhoto(src, adjust: StoryAdjust(), layers: [], strokes: [], watermarkHandle: 'mld'))!;
    // Le coin en bas à droite change, le coin en haut à gauche non.
    int diff(int x0, int y0) {
      var d = 0;
      for (var y = y0; y < y0 + 120; y++) {
        for (var x = x0; x < x0 + 200; x++) {
          d += (plain.getPixel(x, y).r - marked.getPixel(x, y).r).abs().toInt();
        }
      }
      return d;
    }

    expect(diff(500, 1140), greaterThan(1000));
    expect(diff(0, 0), lessThan(500));
  });
}
