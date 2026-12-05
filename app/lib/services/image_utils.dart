import 'dart:typed_data';
import 'dart:ui' as ui;

/// Recadre une image au centre en carré et la réduit (photo de profil légère, PNG).
Future<Uint8List> squareThumbnail(Uint8List bytes, {int size = 320}) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final src = (await codec.getNextFrame()).image;
  final side = src.width < src.height ? src.width : src.height;
  final from = ui.Rect.fromLTWH((src.width - side) / 2, (src.height - side) / 2, side.toDouble(), side.toDouble());
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawImageRect(src, from, ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.high);
  final out = await rec.endRecording().toImage(size, size);
  final data = await out.toByteData(format: ui.ImageByteFormat.png);
  src.dispose();
  out.dispose();
  return data!.buffer.asUint8List();
}
