import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Langues proposées (codes ISO, noms en français). Toutes sont traduisibles hors ligne
/// par Google ML Kit sur Android. Le bambara n'y est pas : aucun traducteur hors ligne ne le gère.
const translationLanguages = <String, String>{
  'fr': 'Français',
  'en': 'Anglais',
  'ar': 'Arabe',
  'es': 'Espagnol',
  'pt': 'Portugais',
  'de': 'Allemand',
  'it': 'Italien',
  'nl': 'Néerlandais',
  'sw': 'Swahili',
  'tr': 'Turc',
  'ru': 'Russe',
  'zh': 'Chinois',
  'ja': 'Japonais',
  'hi': 'Hindi',
};

String languageName(String? code) => translationLanguages[code?.split('-').first] ?? (code ?? '?');

/// « de l'anglais », « du français », « de l'arabe »…
String fromLanguage(String? code) {
  final n = languageName(code).toLowerCase();
  return RegExp(r'^[aeiouyhé]').hasMatch(n) ? "de l'$n" : 'du $n';
}

/// Texte d'un message qu'on peut traduire, ou null.
String? translatableText(Map<String, dynamic> content) {
  final type = content['type'] as String? ?? 'text';
  if (type == 'deleted' || type == 'system') return null;
  final t = (type == 'text' ? content['text'] : content['caption']) as String?;
  return (t == null || t.trim().isEmpty) ? null : t.trim();
}

class TranslationEntry {
  final String? text;
  final String? source;
  final String? error;
  final bool auto;
  const TranslationEntry({this.text, this.source, this.error, this.auto = false});
  bool get loading => text == null && error == null;
}

/// Traduction des messages sur le téléphone (Google ML Kit, Android) : le texte ne quitte jamais
/// l'appareil, le chiffrement de bout en bout n'est pas affaibli et c'est gratuit.
/// Chaque langue demande un petit téléchargement (~30 Mo) la première fois.
/// Les traductions restent en mémoire, sur l'appareil.
class Translations extends ChangeNotifier {
  static const _channel = MethodChannel('axis/translate');

  /// La traduction n'existe que dans l'appli Android (pas sur iPhone, navigateur ni ordinateur).
  static bool get available => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  String target = 'fr';
  Set<String> autoConvs = {};
  final _entries = <String, TranslationEntry>{};

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final sys = PlatformDispatcher.instance.locale.languageCode;
    final saved = prefs.getString('axis_tr_lang');
    target = translationLanguages.containsKey(saved) ? saved! : (translationLanguages.containsKey(sys) ? sys : 'fr');
    autoConvs = (prefs.getStringList('axis_tr_auto') ?? const []).toSet();
    notifyListeners();
  }

  Future<void> setTarget(String lang) async {
    if (lang == target) return;
    target = lang;
    _entries.clear(); // les traductions déjà faites visaient l'ancienne langue
    (await SharedPreferences.getInstance()).setString('axis_tr_lang', lang);
    notifyListeners();
  }

  bool isAuto(String convId) => available && autoConvs.contains(convId);

  Future<void> setAuto(String convId, bool v) async {
    v ? autoConvs.add(convId) : autoConvs.remove(convId);
    if (!v) _entries.removeWhere((_, e) => e.auto);
    (await SharedPreferences.getInstance()).setStringList('axis_tr_auto', autoConvs.toList());
    notifyListeners();
  }

  TranslationEntry? entry(String msgId) => _entries[msgId];

  void hide(String msgId) {
    if (_entries.remove(msgId) != null) notifyListeners();
  }

  /// Traduit [text] vers la langue choisie, sur le téléphone.
  Future<void> translate(String msgId, String text, {bool auto = false}) async {
    final lang = target;
    _entries[msgId] = TranslationEntry(auto: auto);
    notifyListeners();
    TranslationEntry result;
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>('translate', {'text': text, 'target': lang});
      result = r == null
          ? TranslationEntry(error: 'Langue du message non reconnue ou non gérée hors ligne', auto: auto)
          : TranslationEntry(text: r['text'] as String?, source: r['source'] as String?, auto: auto);
    } on MissingPluginException {
      result = TranslationEntry(error: 'Traduction disponible seulement dans l’appli Android', auto: auto);
    } on PlatformException catch (e) {
      result = TranslationEntry(
          error: 'Traduction impossible${e.message == null ? '' : ' : ${e.message}'}. '
              'La première fois, il faut Internet pour télécharger la langue.',
          auto: auto);
    }
    if (lang != target) return; // la langue a changé entre-temps
    _entries[msgId] = result;
    notifyListeners();
  }
}
