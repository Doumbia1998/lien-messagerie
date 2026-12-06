import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Un message lu dans un export WhatsApp (« Exporter la discussion »).
class WaMessage {
  final DateTime time;
  final String sender;
  String text;
  final String? attachment; // nom du fichier joint (dans le .zip)
  final bool mediaOmitted; // export « sans médias »
  final bool system; // événement WhatsApp (messages éphémères, code de sécurité…), pas un vrai message
  WaMessage(this.time, this.sender, this.text, {this.attachment, this.mediaOmitted = false, this.system = false});
}

class WaExport {
  final List<WaMessage> messages;
  final Map<String, Uint8List> files; // fichiers joints du .zip, par nom
  String? chatFileName; // nom du .txt de la discussion (contient souvent le nom du contact)
  WaExport(this.messages, this.files, [this.chatFileName]);

  /// Participants, du plus bavard au moins bavard.
  List<String> get senders {
    final count = <String, int>{};
    for (final m in messages.where((m) => !m.system && m.sender.isNotEmpty)) {
      count[m.sender] = (count[m.sender] ?? 0) + 1;
    }
    return count.keys.toList()..sort((a, b) => count[b]!.compareTo(count[a]!));
  }
}

/// Lit un export WhatsApp : fichier .zip (avec ou sans médias) ou .txt.
WaExport parseWhatsAppExport(String fileName, Uint8List bytes) {
  final files = <String, Uint8List>{};
  String? text, chatName;
  if (fileName.toLowerCase().endsWith('.zip') || (bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4b)) {
    final zip = ZipDecoder().decodeBytes(bytes);
    ArchiveFile? chat;
    for (final f in zip.files) {
      if (!f.isFile) continue;
      final name = f.name.split('/').last;
      if (name.toLowerCase().endsWith('.txt') && (chat == null || name == '_chat.txt')) {
        chat = f;
      } else {
        files[name] = f.content;
      }
    }
    if (chat == null) throw const FormatException('Aucun fichier de discussion (.txt) dans cette archive');
    text = utf8.decode(chat.content, allowMalformed: true);
    chatName = chat.name.split('/').last;
  } else {
    text = utf8.decode(bytes, allowMalformed: true);
  }
  final messages = parseWhatsAppText(text);
  if (messages.isEmpty) throw const FormatException('Ce fichier ne ressemble pas à un export de discussion WhatsApp');
  return WaExport(messages, files, chatName ?? fileName);
}

/// Export partagé en plusieurs fichiers (Android : le .txt et chaque média séparément).
WaExport parseWhatsAppFiles(List<(String, Uint8List)> shared) {
  if (shared.length == 1) return parseWhatsAppExport(shared.first.$1, shared.first.$2);
  final zip = shared.where((f) => f.$1.toLowerCase().endsWith('.zip')).firstOrNull;
  if (zip != null) return parseWhatsAppExport(zip.$1, zip.$2);
  final txt = shared.where((f) => f.$1.toLowerCase().endsWith('.txt')).firstOrNull;
  if (txt == null) throw const FormatException('Aucun fichier de discussion (.txt) dans ce partage');
  final ex = parseWhatsAppExport(txt.$1, txt.$2);
  for (final f in shared) {
    if (!identical(f, txt)) ex.files[f.$1] = f.$2;
  }
  return ex;
}

// [06/12/2026 14:30:15] Nom: texte   (iPhone)
// 06/12/2026 14:30 - Nom: texte      (Android, français)
// 12/6/26, 2:30 PM - Nom: texte      (Android, anglais)
final _header = RegExp(
  r'^[‎‏﻿]*\[?(\d{1,2})[./-](\d{1,2})[./-](\d{2,4}),?\s+(\d{1,2})[:.h](\d{2})(?:[:.](\d{2}))?\s*([AaPp]\.?\s?[Mm]\.?)?\]?\s*(?:[-–]\s*)?(.*)$',
);
final _attachAndroid = RegExp(r'^[‎]*(.+?\.\w{2,5}) \((?:fichier joint|file attached|archivo adjunto|arquivo anexado)\)', caseSensitive: false);
final _attachIos = RegExp(r'<(?:pièce jointe|attached|adjunto|anexo)\s*:\s*([^>]+)>', caseSensitive: false);
final _omitted = RegExp(r'^[‎]*<?(?:Médias? omis|Media omitted|image absente|vidéo absente|audio omis|<Media omitted>|Multimedia omitido)>?', caseSensitive: false);

// Événements WhatsApp écrits comme des messages dans l'export.
final _systemText = RegExp(
  r'messages éphémères|délai avant disparition|Modifier le délai|disappearing messages|message timer'
  r'|code de sécurité .*a changé|security code .*changed|a changé de numéro|changed (?:their|his|her) phone number'
  r'|^Ce message a été supprimé$|^This message was deleted$|^Vous avez supprimé ce message|^You deleted this message'
  r'|^Message supprimé$',
  caseSensitive: false,
);
/// Vrai si ce texte est un événement WhatsApp (pour corriger l'affichage d'anciens imports).
bool isWhatsAppSystemText(String t) => _systemText.hasMatch(t.replaceAll(RegExp('[\u200e\u200f\u202a-\u202e]'), '').trim());

// Avis de chiffrement de WhatsApp en tête d'export : inutile dans Axis Free.
final _e2eNotice = RegExp(r'chiffrés de bout en bout|end-to-end encrypted', caseSensitive: false);

List<WaMessage> parseWhatsAppText(String text) {
  final lines = const LineSplitter().convert(text);
  // Ordre jour/mois : si un premier nombre dépasse 12, c'est le jour ; si le second dépasse 12, c'est le mois en premier.
  var dayFirst = true;
  for (final l in lines) {
    final m = _header.firstMatch(l);
    if (m == null) continue;
    final a = int.parse(m[1]!), b = int.parse(m[2]!);
    if (a > 12) {
      dayFirst = true;
      break;
    }
    if (b > 12) {
      dayFirst = false;
      break;
    }
  }
  final out = <WaMessage>[];
  for (final l in lines) {
    final m = _header.firstMatch(l);
    if (m == null) {
      if (out.isNotEmpty && l.trim().isNotEmpty) out.last.text = '${out.last.text}\n$l'; // suite d'un message sur plusieurs lignes
      continue;
    }
    final a = int.parse(m[1]!), b = int.parse(m[2]!);
    var year = int.parse(m[3]!);
    if (year < 100) year += 2000;
    var hour = int.parse(m[4]!);
    final ampm = m[7]?.toLowerCase().replaceAll(RegExp(r'[^ap]'), '');
    if (ampm == 'p' && hour < 12) hour += 12;
    if (ampm == 'a' && hour == 12) hour = 0;
    final time = DateTime(year, dayFirst ? b : a, dayFirst ? a : b, hour, int.parse(m[5]!), int.tryParse(m[6] ?? '') ?? 0);
    final rest = m[8]!;
    final sep = rest.indexOf(': ');
    if (sep <= 0) {
      // Événement sans auteur (création du groupe, messages éphémères…).
      final t = rest.replaceAll(RegExp('[\u200e\u200f\u202a-\u202e]'), '').trim();
      if (t.isNotEmpty && !_e2eNotice.hasMatch(t)) out.add(WaMessage(time, '', t, system: true));
      continue;
    }
    final sender = rest.substring(0, sep).replaceAll(RegExp('[\u200e\u200f\u202a-\u202e]'), '').trim();
    var body = rest.substring(sep + 2);
    final plain = body.replaceAll(RegExp('[\u200e\u200f\u202a-\u202e]'), '').trim();
    if (_systemText.hasMatch(plain) && !_attachAndroid.hasMatch(body) && !_attachIos.hasMatch(body)) {
      out.add(WaMessage(time, sender, plain, system: true));
      continue;
    }
    String? attachment;
    final ai = _attachIos.firstMatch(body);
    final aa = _attachAndroid.firstMatch(body);
    if (ai != null) {
      attachment = ai[1]!.trim();
      body = body.replaceFirst(ai[0]!, '').trim();
    } else if (aa != null) {
      attachment = aa[1]!.trim();
      body = body.substring(aa.end).trim();
    }
    final omitted = attachment == null && _omitted.hasMatch(body);
    out.add(WaMessage(time, sender, omitted ? '' : body.replaceAll('‎', ''), attachment: attachment, mediaOmitted: omitted));
  }
  return out;
}

/// Nom du contact d'après le nom du fichier exporté (« Discussion WhatsApp avec Awa.txt »…).
String? whatsAppContactFromFileName(String fileName) {
  final base = fileName.split('/').last.replaceFirst(RegExp(r'\.(txt|zip)$', caseSensitive: false), '').trim();
  final m = RegExp(r'^(?:Discussion WhatsApp avec|WhatsApp Chat with|WhatsApp Chat -|Chat de WhatsApp con|Conversa do WhatsApp com)\s+(.+)$',
          caseSensitive: false)
      .firstMatch(base);
  final n = m?[1]?.replaceFirst(RegExp(r'\s*\(\d+\)$'), '').trim(); // « (1) » ajouté par le téléphone
  return (n == null || n.isEmpty) ? null : n;
}

/// Pour comparer des noms : minuscules, sans accents ni espaces superflus.
String normalizeName(String s) {
  const from = 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿ';
  const to = 'aaaaaaceeeeiiiinooooouuuuyy';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().runes.map(String.fromCharCode)) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString().replaceAll(RegExp('[\\u200e\\u200f\\u202a-\\u202e~]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// « Lequel c'est moi ? » deviné sans demander : dans une discussion à deux, celui qui n'est pas le contact.
/// Renvoie null en cas de doute.
String? guessMe(WaExport ex, String contact) {
  final c = normalizeName(contact);
  final s = ex.senders;
  final others = s.where((x) => normalizeName(x) != c).toList();
  if (others.length == s.length) return null; // le contact n'apparaît pas sous ce nom
  if (others.length == 1) return others.first;
  if (others.isEmpty) return ''; // seul le contact a écrit
  return null;
}

/// Durée d'un fichier audio (Ogg Opus de WhatsApp, ou m4a/mp4), en millisecondes ; null si inconnue.
int? audioDurationMs(Uint8List b) {
  bool at(int i, String tag) {
    if (i < 0 || i + tag.length > b.length) return false;
    for (var k = 0; k < tag.length; k++) {
      if (b[i + k] != tag.codeUnitAt(k)) return false;
    }
    return true;
  }

  int le(int i, int n) {
    var v = 0;
    for (var k = n - 1; k >= 0; k--) {
      v = v * 256 + b[i + k];
    }
    return v;
  }

  int be(int i, int n) {
    var v = 0;
    for (var k = 0; k < n; k++) {
      v = v * 256 + b[i + k];
    }
    return v;
  }

  try {
    if (at(0, 'OggS')) {
      var preSkip = 0;
      for (var i = 0; i < b.length - 12 && i < 512; i++) {
        if (at(i, 'OpusHead')) {
          preSkip = le(i + 10, 2);
          break;
        }
      }
      for (var i = b.length - 27; i >= 0; i--) {
        if (at(i, 'OggS')) {
          final granule = le(i + 6, 8);
          final ms = ((granule - preSkip) * 1000 / 48000).round();
          return ms > 0 ? ms : null;
        }
      }
      return null;
    }
    for (var i = 4; i < b.length - 32; i++) {
      if (at(i, 'mvhd')) {
        final v = b[i + 4];
        final p = i + 8 + (v == 1 ? 16 : 8);
        final scale = be(p, 4);
        final dur = v == 1 ? be(p + 4, 8) : be(p + 4, 4);
        return scale > 0 ? (dur * 1000 / scale).round() : null;
      }
    }
  } catch (_) {}
  return null;
}
