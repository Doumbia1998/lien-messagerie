import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../services/chat_wallpaper.dart';
import 'scope.dart' show showError;

/// Outils › Discussions › Fond d'écran : Axis Free, couleur unie, sa propre photo, ou aucun.
class WallpaperScreen extends StatelessWidget {
  const WallpaperScreen({super.key});

  Future<void> _pickPhoto(BuildContext context) async {
    final picked = await FilePicker.pickFiles(type: FileType.image);
    if (picked.isEmpty) return;
    var ok = false;
    try {
      ok = await ChatWallpaper.instance.setPhoto(await picked.first.readAsBytes());
    } catch (_) {}
    if (!ok && context.mounted) showError(context, 'Cette image ne peut pas être utilisée. Choisis une autre photo.');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final w = ChatWallpaper.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('Fond d\'écran')),
      body: ListenableBuilder(
        listenable: w,
        builder: (context, _) => ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          // Aperçu du fond choisi avec deux messages.
          Padding(
            padding: const EdgeInsets.all(16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(
                height: 200,
                child: ChatWallpaperView(
                  child: Container(
                    color: w.kind == WallpaperKind.none ? cs.surface : null,
                    padding: const EdgeInsets.all(14),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      _bubble(context, 'Salut ! Tu as reçu la facture ?', mine: false),
                      const SizedBox(height: 8),
                      _bubble(context, 'Oui merci, je la règle ce soir 👍', mine: true),
                    ]),
                  ),
                ),
              ),
            ),
          ),
          _section(context, 'Axis Free'),
          _choice(
            context,
            selected: w.kind == WallpaperKind.axis,
            leading: _swatch(
              DecoratedBox(
                decoration: BoxDecoration(
                  color: dark ? ChatWallpaper.axisDark : ChatWallpaper.axisLight,
                  image: DecorationImage(
                    image: AssetImage(dark ? 'assets/wallpapers/doodle-dark.png' : 'assets/wallpapers/doodle-light.png'),
                    repeat: ImageRepeat.repeat,
                    scale: 3,
                  ),
                ),
              ),
            ),
            title: 'Dessins Axis Free',
            subtitle: 'Le fond par défaut, avec le logo',
            onTap: w.setAxis,
          ),
          _section(context, 'Ma photo'),
          _choice(
            context,
            selected: w.kind == WallpaperKind.photo,
            leading: _swatch(w.photo != null
                ? Image.memory(w.photo!, fit: BoxFit.cover)
                : ColoredBox(color: cs.surfaceContainerHighest, child: Icon(Icons.photo_library_outlined, color: cs.onSurfaceVariant))),
            title: w.photo != null ? 'Changer de photo' : 'Choisir une photo',
            subtitle: 'Depuis ta galerie',
            onTap: () => _pickPhoto(context),
          ),
          if (w.photo != null && w.kind != WallpaperKind.photo)
            Padding(
              padding: const EdgeInsets.only(left: 72),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton(onPressed: w.usePhoto, child: const Text('Remettre ma photo')),
              ),
            ),
          _section(context, 'Couleurs unies'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(spacing: 12, runSpacing: 12, children: [
              for (var i = 0; i < ChatWallpaper.colors.length; i++)
                Tooltip(
                  message: ChatWallpaper.colors[i].name,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => w.setColor(i),
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: dark ? ChatWallpaper.colors[i].dark : ChatWallpaper.colors[i].light,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: w.kind == WallpaperKind.color && w.colorIndex == i ? cs.primary : cs.outlineVariant,
                          width: w.kind == WallpaperKind.color && w.colorIndex == i ? 3 : 1,
                        ),
                      ),
                      child: w.kind == WallpaperKind.color && w.colorIndex == i ? Icon(Icons.check, color: cs.primary) : null,
                    ),
                  ),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          _section(context, 'Autre'),
          _choice(
            context,
            selected: w.kind == WallpaperKind.none,
            leading: _swatch(ColoredBox(color: cs.surface)),
            title: 'Aucun fond',
            subtitle: 'Le fond simple de l\'appli',
            onTap: w.setNone,
          ),
        ]),
      ),
    );
  }

  Widget _section(BuildContext context, String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text(t, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );

  Widget _swatch(Widget child) => ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(width: 44, height: 44, child: child),
      );

  Widget _choice(BuildContext context,
          {required bool selected, required Widget leading, required String title, required String subtitle, required VoidCallback onTap}) =>
      ListTile(
        leading: leading,
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: selected ? Icon(Icons.check_circle, color: Theme.of(context).colorScheme.primary) : null,
        onTap: onTap,
      );

  Widget _bubble(BuildContext context, String text, {required bool mine}) {
    final cs = Theme.of(context).colorScheme;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: BoxDecoration(
          color: mine ? cs.primary : cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(text, style: TextStyle(color: mine ? cs.onPrimary : cs.onSurface)),
      ),
    );
  }
}
