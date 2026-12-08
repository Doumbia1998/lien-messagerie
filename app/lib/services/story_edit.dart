// Éditeur de Story : modèle des retouches (filtres, réglages, textes, autocollants, dessin)
// et rendu commun à l'aperçu et au fichier final. Toutes les positions et tailles sont en
// fractions de la largeur de l'image : le rendu est identique à l'écran et en pleine résolution.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:image/image.dart' as img;

// ---------- filtres et réglages ----------

/// Matrice de couleur 4×5 (format de [ColorFilter.matrix]).
typedef ColorMatrix = List<double>;

const ColorMatrix identityMatrix = [
  1, 0, 0, 0, 0, //
  0, 1, 0, 0, 0, //
  0, 0, 1, 0, 0, //
  0, 0, 0, 1, 0, //
];

/// Applique [a] puis [b].
ColorMatrix combineMatrices(ColorMatrix a, ColorMatrix b) {
  final out = List<double>.filled(20, 0);
  for (var r = 0; r < 4; r++) {
    for (var c = 0; c < 5; c++) {
      var v = c == 4 ? b[r * 5 + 4] : 0.0;
      for (var k = 0; k < 4; k++) {
        v += b[r * 5 + k] * a[k * 5 + c];
      }
      out[r * 5 + c] = v;
    }
  }
  return out;
}

ColorMatrix saturationMatrix(double s) {
  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  final sr = (1 - s) * lr, sg = (1 - s) * lg, sb = (1 - s) * lb;
  return [
    sr + s, sg, sb, 0, 0, //
    sr, sg + s, sb, 0, 0, //
    sr, sg, sb + s, 0, 0, //
    0, 0, 0, 1, 0, //
  ];
}

/// [b] de -1 à 1 : décale toutes les couleurs (±80 sur 255).
ColorMatrix brightnessMatrix(double b) {
  final o = b * 80;
  return [1, 0, 0, 0, o, 0, 1, 0, 0, o, 0, 0, 1, 0, o, 0, 0, 0, 1, 0];
}

/// [c] de -1 à 1 : écarte ou rapproche les couleurs du gris moyen.
ColorMatrix contrastMatrix(double c) {
  final k = 1 + c * 0.6;
  final o = 128 * (1 - k);
  return [k, 0, 0, 0, o, 0, k, 0, 0, o, 0, 0, k, 0, o, 0, 0, 0, 1, 0];
}

/// [w] de -1 (froid) à 1 (chaud).
ColorMatrix warmthMatrix(double w) {
  final o = w * 30;
  return [1, 0, 0, 0, o, 0, 1, 0, 0, o * 0.3, 0, 0, 1, 0, -o, 0, 0, 0, 1, 0];
}

class StoryFilter {
  final String name;
  final ColorMatrix matrix;
  const StoryFilter(this.name, this.matrix);
}

final storyFilters = <StoryFilter>[
  const StoryFilter('Original', identityMatrix),
  StoryFilter('Éclat', combineMatrices(saturationMatrix(1.35), contrastMatrix(0.15))),
  StoryFilter('Soleil', combineMatrices(warmthMatrix(0.7), saturationMatrix(1.15))),
  StoryFilter('Lagune', combineMatrices(warmthMatrix(-0.7), saturationMatrix(1.1))),
  StoryFilter('Noir et blanc', combineMatrices(saturationMatrix(0), contrastMatrix(0.2))),
  const StoryFilter('Sépia', [
    0.393, 0.769, 0.189, 0, 0, //
    0.349, 0.686, 0.168, 0, 0, //
    0.272, 0.534, 0.131, 0, 0, //
    0, 0, 0, 1, 0, //
  ]),
  StoryFilter('Rétro', combineMatrices(combineMatrices(saturationMatrix(0.7), contrastMatrix(-0.35)), warmthMatrix(0.35))),
  StoryFilter('Intense', combineMatrices(contrastMatrix(0.55), saturationMatrix(0.8))),
  StoryFilter('Doux', combineMatrices(contrastMatrix(-0.25), brightnessMatrix(0.12))),
];

/// Filtre choisi et réglages fins d'une photo.
class StoryAdjust {
  int filter = 0;
  double brightness = 0, contrast = 0, saturation = 0, warmth = 0;

  bool get isNeutral => filter == 0 && brightness == 0 && contrast == 0 && saturation == 0 && warmth == 0;

  ColorMatrix get matrix {
    var m = storyFilters[filter].matrix;
    if (brightness != 0) m = combineMatrices(m, brightnessMatrix(brightness));
    if (contrast != 0) m = combineMatrices(m, contrastMatrix(contrast));
    if (saturation != 0) m = combineMatrices(m, saturationMatrix(1 + saturation));
    if (warmth != 0) m = combineMatrices(m, warmthMatrix(warmth));
    return m;
  }
}

// ---------- textes, autocollants et dessin ----------

enum LayerKind { text, sticker }

/// Style d'un texte : simple avec ombre, sur fond plein, ou sur fond sombre transparent.
enum TextLook { plain, filled, shaded }

class StoryLayer {
  LayerKind kind;
  String text;
  int color;
  TextLook look;

  /// Centre, en fraction de la largeur (x) et de la hauteur (y).
  double x, y;

  /// Taille du texte en fraction de la largeur de l'image.
  double size;
  double rotation;

  StoryLayer.text(this.text, {this.color = 0xFFFFFFFF, this.look = TextLook.plain, this.x = 0.5, this.y = 0.4, this.size = 0.08})
      : kind = LayerKind.text,
        rotation = 0;

  StoryLayer.sticker(this.text, {this.x = 0.5, this.y = 0.5, this.size = 0.2})
      : kind = LayerKind.sticker,
        color = 0xFFFFFFFF,
        look = TextLook.plain,
        rotation = 0;
}

class StoryStroke {
  final List<Offset> points; // fractions de la largeur et de la hauteur
  final int color;
  final double width; // fraction de la largeur
  StoryStroke(this.color, this.width) : points = [];
}

const storyColors = [
  0xFFFFFFFF, 0xFF000000, 0xFF0A8FD0, 0xFF00B3A6, 0xFFFF7A45, 0xFFFFD233, //
  0xFFE53935, 0xFFEC407A, 0xFF8E24AA, 0xFF43A047, 0xFF6D4C41, //
];

const storyStickers = [
  '😂', '😍', '🥰', '😎', '🤩', '🥳', '😭', '😡', '🤔', '🙏', '👏', '💪', //
  '🔥', '❤️', '💯', '✨', '🎉', '🎂', '🎁', '⚽', '🏆', '🎶', '📍', '☀️', //
  '🌙', '⭐', '🌸', '🌴', '🍔', '🍕', '☕', '🍾', '💰', '🚗', '✈️', '📸', //
  '👑', '💎', '🤝', '👍', '👀', '💬', '🇨🇮', '🇸🇳', '🇲🇱', '🇧🇫', '🇬🇳', '🇨🇲', //
];

/// Mise en page d'un calque pour une image de largeur [width] (sert au dessin et au toucher).
class LaidOutLayer {
  final TextPainter painter;
  final Rect box; // non tourné, centré sur le calque
  final double pad;
  LaidOutLayer(this.painter, this.box, this.pad);
}

LaidOutLayer layoutLayer(StoryLayer l, Size size) {
  final fontSize = math.max(4.0, l.size * size.width);
  final c = Color(l.color);
  final textColor = l.look == TextLook.filled ? (c.computeLuminance() > 0.6 ? const Color(0xFF000000) : const Color(0xFFFFFFFF)) : c;
  final shadow = l.look == TextLook.plain && l.kind == LayerKind.text
      ? [Shadow(color: const Color(0x99000000), blurRadius: fontSize * 0.12, offset: Offset(0, fontSize * 0.04))]
      : null;
  final tp = TextPainter(
    text: TextSpan(
      text: l.text,
      style: TextStyle(color: textColor, fontSize: fontSize, fontWeight: FontWeight.w700, height: 1.2, shadows: shadow),
    ),
    textAlign: TextAlign.center,
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: size.width * 0.9);
  final pad = l.kind == LayerKind.text && l.look != TextLook.plain ? fontSize * 0.35 : 0.0;
  final center = Offset(l.x * size.width, l.y * size.height);
  final box = Rect.fromCenter(center: center, width: tp.width + pad * 2, height: tp.height + pad * 2);
  return LaidOutLayer(tp, box, pad);
}

/// Le calque touché au point [p] (le plus haut d'abord), ou null.
int? hitLayer(List<StoryLayer> layers, Size size, Offset p) {
  for (var i = layers.length - 1; i >= 0; i--) {
    final l = layers[i];
    final lay = layoutLayer(l, size);
    // Ramène le point dans le repère non tourné du calque.
    final c = lay.box.center;
    final d = p - c;
    final cos = math.cos(-l.rotation), sin = math.sin(-l.rotation);
    final q = Offset(d.dx * cos - d.dy * sin, d.dx * sin + d.dy * cos) + c;
    if (lay.box.inflate(size.width * 0.03).contains(q)) return i;
  }
  return null;
}

void paintStrokes(Canvas canvas, Size size, List<StoryStroke> strokes) {
  for (final s in strokes) {
    if (s.points.isEmpty) continue;
    final paint = Paint()
      ..color = Color(s.color)
      ..strokeWidth = s.width * size.width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final pts = [for (final p in s.points) Offset(p.dx * size.width, p.dy * size.height)];
    if (pts.length == 1) {
      canvas.drawCircle(pts.first, paint.strokeWidth / 2, paint..style = PaintingStyle.fill);
      continue;
    }
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length - 1; i++) {
      final mid = Offset((pts[i].dx + pts[i + 1].dx) / 2, (pts[i].dy + pts[i + 1].dy) / 2);
      path.quadraticBezierTo(pts[i].dx, pts[i].dy, mid.dx, mid.dy);
    }
    path.lineTo(pts.last.dx, pts.last.dy);
    canvas.drawPath(path, paint);
  }
}

void paintLayers(Canvas canvas, Size size, List<StoryLayer> layers, {int? hidden}) {
  for (var i = 0; i < layers.length; i++) {
    if (i == hidden) continue;
    final l = layers[i];
    final lay = layoutLayer(l, size);
    canvas.save();
    canvas.translate(lay.box.center.dx, lay.box.center.dy);
    canvas.rotate(l.rotation);
    final local = Rect.fromCenter(center: Offset.zero, width: lay.box.width, height: lay.box.height);
    if (l.kind == LayerKind.text && l.look != TextLook.plain) {
      final bg = l.look == TextLook.filled ? Color(l.color) : const Color(0x88000000);
      canvas.drawRRect(RRect.fromRectAndRadius(local, Radius.circular(lay.pad * 0.9)), Paint()..color = bg);
    }
    lay.painter.paint(canvas, Offset(-lay.painter.width / 2, -lay.painter.height / 2));
    canvas.restore();
  }
}

// ---------- logo Axis Free ----------

ui.Image? _logo;

Future<ui.Image> _loadLogo() async {
  if (_logo != null) return _logo!;
  final data = await rootBundle.load('assets/icon-rounded.png');
  final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(), targetWidth: 256);
  return _logo = (await codec.getNextFrame()).image;
}

/// Logo Axis Free et @nom en bas à droite, comme sur les vidéos des réseaux sociaux.
Future<void> paintWatermark(Canvas canvas, Size size, String handle) async {
  final logo = await _loadLogo();
  final unit = math.min(size.width, size.height);
  final icon = unit * 0.085;
  final margin = unit * 0.04;
  final shadow = [Shadow(color: const Color(0x99000000), blurRadius: unit * 0.01)];
  final title = TextPainter(
    text: TextSpan(
        text: 'Axis Free',
        style: TextStyle(color: const Color(0xEEFFFFFF), fontSize: unit * 0.042, fontWeight: FontWeight.w800, shadows: shadow)),
    textDirection: TextDirection.ltr,
  )..layout();
  final name = handle.isEmpty
      ? null
      : (TextPainter(
          text: TextSpan(
              text: '@$handle',
              style: TextStyle(color: const Color(0xDDFFFFFF), fontSize: unit * 0.03, fontWeight: FontWeight.w600, shadows: shadow)),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: size.width * 0.5));
  final textW = math.max(title.width, name?.width ?? 0);
  final textH = title.height + (name?.height ?? 0);
  final blockH = math.max(icon, textH);
  final left = size.width - margin - textW - icon - unit * 0.015;
  final top = size.height - margin - blockH;
  canvas.drawImageRect(
    logo,
    Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()),
    Rect.fromLTWH(left, top + (blockH - icon) / 2, icon, icon),
    Paint()
      ..filterQuality = FilterQuality.medium
      ..color = const Color(0xEEFFFFFF),
  );
  final tx = left + icon + unit * 0.015;
  final ty = top + (blockH - textH) / 2;
  title.paint(canvas, Offset(tx, ty));
  name?.paint(canvas, Offset(tx, ty + title.height));
}

// ---------- rendu final ----------

/// Côté le plus long des photos produites.
const storyMaxSide = 1920;

Size fitSize(int w, int h, int maxSide) {
  final k = math.min(1.0, maxSide / math.max(w, h));
  return Size((w * k).roundToDouble(), (h * k).roundToDouble());
}

/// Photo retouchée en JPEG, avec le logo si [watermarkHandle] n'est pas null.
Future<Uint8List> renderStoryPhoto(
  ui.Image base, {
  required StoryAdjust adjust,
  required List<StoryLayer> layers,
  required List<StoryStroke> strokes,
  String? watermarkHandle,
}) async {
  final size = fitSize(base.width, base.height, storyMaxSide);
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  final paint = Paint()..filterQuality = FilterQuality.high;
  if (!adjust.isNeutral) paint.colorFilter = ColorFilter.matrix(adjust.matrix);
  canvas.drawImageRect(base, Rect.fromLTWH(0, 0, base.width.toDouble(), base.height.toDouble()), Offset.zero & size, paint);
  paintStrokes(canvas, size, strokes);
  paintLayers(canvas, size, layers);
  if (watermarkHandle != null) await paintWatermark(canvas, size, watermarkHandle);
  final out = await rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
  final data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
  out.dispose();
  return compute(_rgbaToJpeg, [data!.buffer.asUint8List(), size.width.toInt(), size.height.toInt()]);
}

Uint8List _rgbaToJpeg(List<Object> a) {
  final im = img.Image.fromBytes(width: a[1] as int, height: a[2] as int, bytes: (a[0] as Uint8List).buffer, numChannels: 4);
  return Uint8List.fromList(img.encodeJpg(im, quality: 88));
}

/// Calque transparent (PNG) de la taille de la vidéo : textes, autocollants, dessin et logo.
/// Le téléphone (ou le navigateur) le pose sur chaque image de la vidéo.
Future<Uint8List> renderVideoOverlay(
  Size videoSize, {
  required List<StoryLayer> layers,
  required List<StoryStroke> strokes,
  String? watermarkHandle,
}) async {
  final size = fitSize(videoSize.width.round(), videoSize.height.round(), storyMaxSide);
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  paintStrokes(canvas, size, strokes);
  paintLayers(canvas, size, layers);
  if (watermarkHandle != null) await paintWatermark(canvas, size, watermarkHandle);
  final out = await rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
  final data = await out.toByteData(format: ui.ImageByteFormat.png);
  out.dispose();
  return data!.buffer.asUint8List();
}

/// Recadre [src] sur [rect] (fractions) et le tourne de [quarterTurns] × 90°.
Future<ui.Image> cropAndRotate(ui.Image src, Rect rect, int quarterTurns) async {
  final from = Rect.fromLTRB(rect.left * src.width, rect.top * src.height, rect.right * src.width, rect.bottom * src.height);
  final turns = quarterTurns % 4;
  final w = from.width.round(), h = from.height.round();
  final outW = turns.isOdd ? h : w, outH = turns.isOdd ? w : h;
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.translate(outW / 2, outH / 2);
  canvas.rotate(turns * math.pi / 2);
  canvas.drawImageRect(src, from, Rect.fromCenter(center: Offset.zero, width: w.toDouble(), height: h.toDouble()),
      Paint()..filterQuality = FilterQuality.high);
  return rec.endRecording().toImage(outW, outH);
}

/// Réglages de montage d'une vidéo.
class VideoEdit {
  int startMs = 0;
  int endMs = 0; // 0 : jusqu'à la fin
  bool keepSound = true;
  Uint8List? music;
  String? musicName;

  bool get trimmed => startMs > 0 || endMs > 0;
}

/// Extension de fichier d'après un type MIME de vidéo.
String videoExtFor(String? mime) {
  final m = (mime ?? '').toLowerCase();
  if (m.contains('webm')) return 'webm';
  if (m.contains('quicktime')) return 'mov';
  return 'mp4';
}
