import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;

/// Recadre une image au centre en carré et la réduit (photo de profil légère, PNG).
Future<Uint8List> squareThumbnail(Uint8List bytes, {int size = 320}) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final src = (await codec.getNextFrame()).image;
  final side = src.width < src.height ? src.width : src.height;
  final from = ui.Rect.fromLTWH((src.width - side) / 2, (src.height - side) / 2, side.toDouble(), side.toDouble());
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawImageRect(
      src, from, ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()), ui.Paint()..filterQuality = ui.FilterQuality.high);
  final out = await rec.endRecording().toImage(size, size);
  final data = await out.toByteData(format: ui.ImageByteFormat.png);
  src.dispose();
  out.dispose();
  return data!.buffer.asUint8List();
}

/// Photo de produit (Axis Store) : carrée, nette et légère (JPEG, moins de 512 Ko).
Future<Uint8List> squareJpeg(Uint8List bytes, {int size = 720}) async {
  final png = await squareThumbnail(bytes, size: size);
  return compute(_pngToJpeg, png);
}

Uint8List _pngToJpeg(Uint8List png) {
  final im = img.decodePng(png)!;
  var q = 85;
  var out = Uint8List.fromList(img.encodeJpg(im, quality: q));
  while (out.length > 480 * 1024 && q > 40) {
    q -= 15;
    out = Uint8List.fromList(img.encodeJpg(im, quality: q));
  }
  return out;
}

/// Photo prête à l'envoi : allégée, avec ses dimensions et une mini-vignette floue.
class PreparedImage {
  final Uint8List bytes;
  final String name;

  /// Largeur et hauteur de la photo (sert au format de la bulle avant que la photo arrive).
  final int? width;
  final int? height;

  /// Vignette JPEG minuscule (moins de 1 Ko), en base64. Elle voyage DANS le message chiffré,
  /// donc le destinataire voit tout de suite un aperçu flou, sans rien télécharger.
  final String? thumb;
  const PreparedImage(this.bytes, this.name, {this.width, this.height, this.thumb});
}

const _maxSide = 1600; // comme les messageries courantes : net sur un téléphone, ~200-400 Ko
const _thumbSide = 32;

/// Réduit et recompresse une photo avant l'envoi (dans un isolate, l'écran reste fluide).
/// Si la photo ne peut pas être lue (ex. HEIC), elle part telle quelle.
Future<PreparedImage> prepareImageForSending(Uint8List bytes, String name) async {
  try {
    final r = await compute(_prepareJob, <Object>[bytes, name]);
    return PreparedImage(r[0] as Uint8List, r[1] as String, width: r[2] as int, height: r[3] as int, thumb: r[4] as String);
  } catch (_) {
    return PreparedImage(bytes, name);
  }
}

List<Object> _prepareJob(List<Object> a) {
  final bytes = a[0] as Uint8List;
  final name = a[1] as String;
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('image illisible');
  final src = img.bakeOrientation(decoded); // photo de téléphone : on applique la rotation EXIF
  final w = src.width, h = src.height;

  Uint8List out = bytes;
  String outName = name;
  // Les GIF gardent leur animation ; les autres sont réduits et recompressés en JPEG.
  if (ext != 'gif') {
    final big = w > _maxSide || h > _maxSide;
    final resized = big
        ? (w >= h
            ? img.copyResize(src, width: _maxSide, interpolation: img.Interpolation.average)
            : img.copyResize(src, height: _maxSide, interpolation: img.Interpolation.average))
        : src;
    final hasAlpha = resized.hasAlpha && ext == 'png';
    final jpg = hasAlpha ? null : Uint8List.fromList(img.encodeJpg(resized, quality: 80));
    // Image déjà petite : on garde la plus légère des deux versions (sans perdre la transparence).
    if (jpg != null && (big || jpg.length < bytes.length)) {
      out = jpg;
      outName = '${name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name}.jpg';
    }
  }
  final small = w >= h ? img.copyResize(src, width: _thumbSide) : img.copyResize(src, height: _thumbSide);
  final thumb = base64.encode(img.encodeJpg(small, quality: 60));
  return [out, outName, w, h, thumb];
}
