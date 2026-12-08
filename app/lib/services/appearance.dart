import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';

/// Style de l'appli : couleurs de la marque en dégradé, ou fonds gris neutres.
enum AppStyle { gradient, neutral }

/// Taille du texte des messages (Outils › Discussions).
enum ChatTextSize { small, medium, large }

/// Apparence choisie dans Outils › Général (mémorisée sur cet appareil).
class Appearance extends ChangeNotifier {
  Appearance._();
  static final Appearance instance = Appearance._();

  static const _modeKey = 'axis_theme_mode';
  static const _styleKey = 'axis_theme_style';
  static const _textKey = 'axis_chat_text_size';

  /// Clair, automatique (suit le téléphone) ou sombre.
  ThemeMode mode = ThemeMode.system;
  AppStyle style = AppStyle.gradient;
  ChatTextSize textSize = ChatTextSize.medium;

  /// Taille du texte des bulles de message, selon le choix.
  double get chatFontSize => switch (textSize) { ChatTextSize.small => 13.5, ChatTextSize.medium => 15, ChatTextSize.large => 18 };

  static String textSizeLabel(ChatTextSize t) => switch (t) { ChatTextSize.small => 'Petite', ChatTextSize.medium => 'Moyenne', ChatTextSize.large => 'Grande' };

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      mode = switch (prefs.getString(_modeKey)) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      style = prefs.getString(_styleKey) == 'neutral' ? AppStyle.neutral : AppStyle.gradient;
      textSize = ChatTextSize.values.where((t) => t.name == prefs.getString(_textKey)).firstOrNull ?? ChatTextSize.medium;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setMode(ThemeMode m) async {
    if (m == mode) return;
    mode = m;
    notifyListeners();
    try {
      (await SharedPreferences.getInstance()).setString(_modeKey, m.name);
    } catch (_) {}
  }

  Future<void> setStyle(AppStyle s) async {
    if (s == style) return;
    style = s;
    notifyListeners();
    try {
      (await SharedPreferences.getInstance()).setString(_styleKey, s.name);
    } catch (_) {}
  }

  Future<void> setTextSize(ChatTextSize t) async {
    if (t == textSize) return;
    textSize = t;
    notifyListeners();
    try {
      (await SharedPreferences.getInstance()).setString(_textKey, t.name);
    } catch (_) {}
  }

  /// Thème de l'appli pour une luminosité donnée, selon le style choisi.
  ThemeData theme(Brightness b) {
    var cs = ColorScheme.fromSeed(seedColor: brandSeed, brightness: b, dynamicSchemeVariant: DynamicSchemeVariant.fidelity);
    if (style == AppStyle.neutral) {
      // Garde les couleurs de la marque pour les boutons, mais des fonds gris sans teinte.
      final n = ColorScheme.fromSeed(seedColor: brandSeed, brightness: b, dynamicSchemeVariant: DynamicSchemeVariant.monochrome);
      cs = cs.copyWith(
        surface: n.surface,
        onSurface: n.onSurface,
        onSurfaceVariant: n.onSurfaceVariant,
        surfaceDim: n.surfaceDim,
        surfaceBright: n.surfaceBright,
        surfaceContainerLowest: n.surfaceContainerLowest,
        surfaceContainerLow: n.surfaceContainerLow,
        surfaceContainer: n.surfaceContainer,
        surfaceContainerHigh: n.surfaceContainerHigh,
        surfaceContainerHighest: n.surfaceContainerHighest,
        outline: n.outline,
        outlineVariant: n.outlineVariant,
        secondaryContainer: n.secondaryContainer,
        onSecondaryContainer: n.onSecondaryContainer,
      );
    }
    return ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    );
  }

  /// Dégradé de la barre du haut de l'écran principal (style Gradient seulement).
  Gradient? headerGradient(Brightness b) {
    if (style != AppStyle.gradient) return null;
    return b == Brightness.dark
        ? const LinearGradient(colors: [Color(0xFF064A6E), Color(0xFF8A3A1E)], begin: Alignment.topLeft, end: Alignment.bottomRight)
        : const LinearGradient(colors: [brandSeed, brandAccent], begin: Alignment.topLeft, end: Alignment.bottomRight);
  }
}
