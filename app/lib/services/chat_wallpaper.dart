import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Fond des discussions : dessins Axis Free (par défaut), couleur unie, photo de l'utilisateur, ou aucun.
enum WallpaperKind { axis, color, photo, none }

/// Une couleur unie proposée, avec sa version pour le mode sombre.
class WallpaperColor {
  final String name;
  final Color light;
  final Color dark;
  const WallpaperColor(this.name, this.light, this.dark);
}

/// Fond choisi dans Outils › Discussions › Fond d'écran (mémorisé sur cet appareil).
class ChatWallpaper extends ChangeNotifier {
  ChatWallpaper._();
  static final ChatWallpaper instance = ChatWallpaper._();

  static const _kindKey = 'axis_wallpaper_kind';
  static const _colorKey = 'axis_wallpaper_color';
  static const _photoKey = 'axis_wallpaper_photo';

  /// Fond des dessins Axis Free (sous le motif répété).
  static const axisLight = Color(0xFFE7F1F2);
  static const axisDark = Color(0xFF0C171C);

  static const colors = [
    WallpaperColor('Turquoise', Color(0xFFD5EEF3), Color(0xFF0E2A32)),
    WallpaperColor('Ciel', Color(0xFFD9E8FB), Color(0xFF10233D)),
    WallpaperColor('Menthe', Color(0xFFD7F0E1), Color(0xFF0F2B1F)),
    WallpaperColor('Sable', Color(0xFFF1E9DA), Color(0xFF2B241A)),
    WallpaperColor('Pêche', Color(0xFFFBE1D5), Color(0xFF33201A)),
    WallpaperColor('Rose', Color(0xFFF7DDE8), Color(0xFF331A27)),
    WallpaperColor('Lavande', Color(0xFFE5DEF7), Color(0xFF221B36)),
    WallpaperColor('Gris', Color(0xFFE6E8EA), Color(0xFF1B1F22)),
  ];

  WallpaperKind kind = WallpaperKind.axis;
  int colorIndex = 0;
  Uint8List? photo;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      kind = WallpaperKind.values.where((k) => k.name == prefs.getString(_kindKey)).firstOrNull ?? WallpaperKind.axis;
      colorIndex = (prefs.getInt(_colorKey) ?? 0).clamp(0, colors.length - 1);
      final p = prefs.getString(_photoKey);
      photo = p == null ? null : base64Decode(p);
      if (kind == WallpaperKind.photo && photo == null) kind = WallpaperKind.axis;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _saveKind(WallpaperKind k) async {
    kind = k;
    notifyListeners();
    try {
      (await SharedPreferences.getInstance()).setString(_kindKey, k.name);
    } catch (_) {}
  }

  Future<void> setAxis() => _saveKind(WallpaperKind.axis);
  Future<void> setNone() => _saveKind(WallpaperKind.none);

  /// Reprend la photo déjà choisie.
  Future<void> usePhoto() async {
    if (photo != null) await _saveKind(WallpaperKind.photo);
  }

  Future<void> setColor(int i) async {
    colorIndex = i.clamp(0, colors.length - 1);
    try {
      (await SharedPreferences.getInstance()).setInt(_colorKey, colorIndex);
    } catch (_) {}
    await _saveKind(WallpaperKind.color);
  }

  /// Garde une copie réduite de la photo (JPEG, 1280 px max) pour qu'elle reste légère.
  /// Renvoie false si le fichier n'est pas une image lisible.
  Future<bool> setPhoto(Uint8List bytes) async {
    final small = await compute(shrinkPhoto, bytes);
    if (small == null) return false;
    photo = small;
    try {
      (await SharedPreferences.getInstance()).setString(_photoKey, base64Encode(small));
    } catch (_) {}
    await _saveKind(WallpaperKind.photo);
    return true;
  }

  static Uint8List? shrinkPhoto(Uint8List bytes) {
    const maxSide = 1280;
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;
    final im = img.bakeOrientation(decoded);
    final big = im.width > im.height ? im.width : im.height;
    final out = big > maxSide
        ? (im.width >= im.height ? img.copyResize(im, width: maxSide) : img.copyResize(im, height: maxSide))
        : im;
    return Uint8List.fromList(img.encodeJpg(out, quality: 80));
  }

  String get label => switch (kind) {
        WallpaperKind.axis => 'Axis Free',
        WallpaperKind.color => 'Couleur : ${colors[colorIndex].name}',
        WallpaperKind.photo => 'Ma photo',
        WallpaperKind.none => 'Aucun',
      };

  /// Décoration du fond pour la luminosité donnée, ou null pour le fond normal de l'appli.
  BoxDecoration? decoration(Brightness b) {
    final dark = b == Brightness.dark;
    switch (kind) {
      case WallpaperKind.axis:
        return BoxDecoration(
          color: dark ? axisDark : axisLight,
          image: DecorationImage(
            image: AssetImage(dark ? 'assets/wallpapers/doodle-dark.png' : 'assets/wallpapers/doodle-light.png'),
            repeat: ImageRepeat.repeat,
            alignment: Alignment.topLeft,
            scale: 2,
          ),
        );
      case WallpaperKind.color:
        final c = colors[colorIndex];
        return BoxDecoration(color: dark ? c.dark : c.light);
      case WallpaperKind.photo:
        final p = photo;
        if (p == null) return null;
        return BoxDecoration(
          color: Colors.black,
          image: DecorationImage(
            image: MemoryImage(p),
            fit: BoxFit.cover,
            // En mode sombre, la photo est un peu assombrie pour que les messages restent lisibles.
            colorFilter: dark ? const ColorFilter.mode(Color(0x59000000), BlendMode.srcOver) : null,
          ),
        );
      case WallpaperKind.none:
        return null;
    }
  }
}

/// Met le fond de discussion choisi derrière [child].
class ChatWallpaperView extends StatelessWidget {
  final Widget child;
  const ChatWallpaperView({super.key, required this.child});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: ChatWallpaper.instance,
        builder: (context, _) {
          final d = ChatWallpaper.instance.decoration(Theme.of(context).brightness);
          return d == null ? child : DecoratedBox(decoration: d, child: child);
        },
      );
}
