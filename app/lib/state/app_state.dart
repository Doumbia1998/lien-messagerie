import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random, max;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState;
import 'package:archive/archive.dart' show GZipEncoder, GZipDecoder;
import 'package:cryptography/cryptography.dart' show Sha256;
import 'package:shared_preferences/shared_preferences.dart';

import '../crypto/e2ee.dart';
import '../config.dart';
import '../services/api.dart';
import '../services/cotisation_text.dart';
import '../services/notifier.dart';
import '../services/phone.dart';
import '../services/push.dart';
import '../services/web_push.dart';
import '../services/ringer.dart';
import '../services/image_utils.dart';
import '../services/media_cache.dart';
import '../services/storage.dart';
import '../services/translator.dart';
import 'call_controller.dart';
import 'group_call.dart';
import '../services/voice.dart';
import '../services/whatsapp_import.dart';

class Member {
  final String id;
  final String username;
  final String role;
  final int? avatarVer;
  final String? business; // nom de l'entreprise si compte Business vérifié
  final String? displayName; // nom choisi (modifiable), sinon le nom d'utilisateur
  Member(this.id, this.username, this.role, [this.avatarVer, this.business, this.displayName]);
  String get name => displayName ?? username;
  bool get verified => business != null;
}

class Conversation {
  final String id;
  final String type; // direct | group
  final String? name;
  final List<Member> members;
  final String? inviteCode;
  Conversation({required this.id, required this.type, this.name, required this.members, this.inviteCode});

  factory Conversation.fromJson(Map<String, dynamic> j) => Conversation(
        id: j['id'],
        type: j['type'],
        name: j['name'],
        inviteCode: j['inviteCode'],
        members: [
          for (final m in j['members']) Member(m['id'], m['username'], m['role'], m['avatarVer'] as int?, m['business'] as String?, m['displayName'] as String?)
        ],
      );

  bool get isGroup => type == 'group';
  String title(String myId) {
    if (isGroup) return name ?? 'Groupe';
    final o = members.firstWhere((m) => m.id != myId, orElse: () => members.first);
    return o.business ?? o.name;
  }

  bool isAdmin(String userId) => members.any((m) => m.id == userId && m.role == 'admin');

  /// Pour une discussion 1:1 : l'autre personne.
  Member? other(String myId) => isGroup ? null : members.where((m) => m.id != myId).firstOrNull;
}

class ChatMessage {
  final String id;
  final String convId;
  final String senderId;
  final String senderName;
  final int ts;
  final Map<String, dynamic> content;
  ChatMessage(
      {required this.id, required this.convId, required this.senderId, required this.senderName, required this.ts, required this.content});

  Map<String, dynamic> toJson() => {'id': id, 'conv': convId, 'sender': senderId, 'senderName': senderName, 'ts': ts, 'content': content};
  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
      id: j['id'],
      convId: j['conv'],
      senderId: j['sender'],
      senderName: j['senderName'] ?? '',
      ts: j['ts'],
      content: Map<String, dynamic>.from(j['content']));

  String get type => content['type'] as String? ?? 'text';
  bool get isDeleted => type == 'deleted';
  bool get isAttachment => content['blob'] != null;
  String get preview => switch (type) {
        'text' => content['text'] as String? ?? '',
        'image' => '📷 Photo',
        'video' => '🎬 Vidéo',
        'audio' => content['voice'] == true ? '🎤 Message vocal' : '🎵 ${content['name'] ?? 'Audio'}',
        'system' => content['text'] as String? ?? '',
        'deleted' => '🚫 Ce message a été supprimé',
        _ => '📎 ${content['name'] ?? 'Document'}',
      };
}

/// Statut (texte, photo ou vidéo) visible 24 h par les contacts. Contenu déchiffré sur l'appareil.
class StatusItem {
  final String id;
  final String ownerId;
  final int createdAt;
  final int expiresAt;
  bool seen;
  int views;
  int reactions; // pour mes stories : nombre de réactions
  int comments; // pour mes stories : nombre de commentaires
  String? myReaction; // pour les stories des autres : ma réaction (❤️, 👍…)
  int likes; // pour tout le monde : nombre de « j'aime » (réactions)
  int saves; // nombre d'enregistrements
  int shares; // nombre de partages
  bool saved; // je l'ai enregistrée
  final Map<String, dynamic> content;
  StatusItem(
      {required this.id,
      required this.ownerId,
      required this.createdAt,
      required this.expiresAt,
      required this.seen,
      required this.views,
      this.reactions = 0,
      this.comments = 0,
      this.myReaction,
      this.likes = 0,
      this.saves = 0,
      this.shares = 0,
      this.saved = false,
      required this.content});

  String get type => content['type'] as String? ?? 'text';
  bool get isMedia => content['blob'] != null;
  String get preview => switch (type) {
        'image' => '📷 ${(content['caption'] as String?)?.isNotEmpty == true ? content['caption'] : 'Photo'}',
        'video' => '🎬 ${(content['caption'] as String?)?.isNotEmpty == true ? content['caption'] : 'Vidéo'}',
        _ => content['text'] as String? ?? '',
      };
}

enum ConnectionStatus { offline, connecting, online }

/// Ce qu'un contact est en train de faire dans une discussion.
enum PeerActivity { typing, recording }

/// État global de l'application : compte, conversations, messages, connexion temps réel.
class AppState extends ChangeNotifier {
  final store = LocalStore();
  Api? api;
  /// Traduction des messages (sur le téléphone Android).
  late final Translations translations = Translations();
  Identity? identity;
  String? myId;
  String? myUsername;
  bool ready = false;
  ConnectionStatus status = ConnectionStatus.offline;

  List<Conversation> conversations = [];
  final Map<String, List<ChatMessage>> messages = {};
  final Map<String, int> unread = {};
  final Map<String, PeerKeys> _peers = {};
  final MediaCache _media = MediaCache();
  final Map<String, Future<Uint8List>> _downloads = {}; // un seul téléchargement par pièce jointe
  String? openConversation;

  late final CallController calls = CallController(send: _sendSignal, iceServers: _iceServers)
    ..onFinished = _onCallFinished
    ..onConnectionLost = _onCallConnectionLost
    ..onInviteReceived = _confirmRinging
    ..addListener(_onCallChange);

  /// Appels de groupe (audio ou vidéo), reliés directement entre participants.
  late final GroupCallController groupCalls = GroupCallController(
    send: _sendSignal,
    iceServers: _iceServers,
    myId: () => myId ?? '',
    membersOf: (convId) {
      final c = conversations.where((c) => c.id == convId && c.isGroup).firstOrNull;
      return c == null ? null : [for (final m in c.members.where((m) => m.id != myId)) (id: m.id, name: m.name)];
    },
  )
    ..onFinished = _onCallFinished
    ..onInviteReceived = _confirmRinging
    ..addListener(_onCallChange);

  /// Phase de l'appel en cours, à deux ou en groupe.
  CallPhase get callPhase => groupCalls.active ? groupCalls.phase : calls.phase;

  final notifier = Notifier();
  final ringer = Ringer();
  bool inForeground = true;
  bool backgroundService = true; // Android : rester connecté en arrière-plan
  AppLifecycleListener? _lifecycle;
  CallPhase _lastPhase = CallPhase.idle;

  /// Ouvre une discussion depuis une notification (branché par l'interface).
  void Function(String convId)? onOpenConversation;
  void Function()? onOpenOwner; // notification « demande d'achat » touchée : ouvre l'Espace propriétaire

  /// Onglet affiché en bas de l'écran d'accueil : 0 discussions, 1 story, 2 appels, 3 outils.
  final tab = ValueNotifier<int>(0);

  List<CallLogEntry> callLog = [];

  // Photos de profil : version connue par utilisateur, et images déjà téléchargées.
  final Map<String, int?> avatarVers = {};
  final Map<String, (int, Uint8List)> _avatarCache = {};
  final Set<String> _avatarLoading = {};

  StreamSubscription? _wsSub;
  dynamic _ws;
  Timer? _reconnect;
  int _backoff = 1;
  /// Dernière trame reçue du serveur : sert à repérer une connexion morte sans couper une connexion lente.
  DateTime _lastFrame = DateTime.now();
  Timer? _keepAlive;

  bool get hasAccount => identity != null && myId != null;
  bool hasBackup = true; // mis à jour après connexion (/api/me)
  bool hasPhone = false;
  String? myDisplayName; // nom affiché choisi (null : nom d'utilisateur)
  String get myName => myDisplayName ?? myUsername ?? '';

  /// Change mon nom affiché (vide : revenir au nom d'utilisateur). Mes contacts le voient aussitôt.
  Future<void> setMyName(String name) async {
    final r = await api!.putJson('/api/me/name', {'name': name});
    myDisplayName = r['displayName'] as String?;
    notifyListeners();
  }
  String? ownerSecret; // espace propriétaire déverrouillé sur cet appareil

  // ---------- démarrage et compte ----------
  Future<void> init() async {
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    notifier.onTap = _onNotificationTap;
    await notifier.init();
    final prefs = await SharedPreferences.getInstance();
    backgroundService = prefs.getBool('axis_bg_service') ?? true;
    await translations.load();
    callLog = [
      for (final j in jsonDecode(prefs.getString('axis_calls') ?? '[]') as List) CallLogEntry.fromJson(Map<String, dynamic>.from(j))
    ];
    ownerSecret = await store.loadOwnerSecret();
    myPhone = prefs.getString('axis_my_phone');
    final acc = await store.loadAccount();
    if (acc != null) {
      api = Api(acc['server']);
      identity = await Identity.fromJson(Map<String, dynamic>.from(acc['identity']));
      myId = acc['userId'];
      myUsername = acc['username'];
      unawaited(_connect());
      unawaited(_afterLogin());
    }
    ready = true;
    notifyListeners();
  }

  /// Mon numéro (format international), gardé sur cet appareil : pré-remplit les demandes de paiement.
  String? myPhone;

  Future<void> _savePhone(String? e164) async {
    myPhone = e164;
    final prefs = await SharedPreferences.getInstance();
    if (e164 == null) {
      await prefs.remove('axis_my_phone');
    } else {
      await prefs.setString('axis_my_phone', e164);
    }
  }

  /// Nom d'utilisateur créé tout seul à partir du nom (ex. « Awa Traoré » → awa.traore.4821).
  static String autoUsername(String name) {
    const accents = {'à': 'a', 'â': 'a', 'ä': 'a', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'î': 'i', 'ï': 'i', 'ô': 'o', 'ö': 'o', 'ù': 'u', 'û': 'u', 'ü': 'u', 'ç': 'c', 'ÿ': 'y'};
    var base = name.toLowerCase().split('').map((c) => accents[c] ?? c).join();
    base = base.replaceAll(RegExp(r'[^a-z0-9]+'), '.').replaceAll(RegExp(r'^\.+|\.+$'), '');
    if (base.length > 20) base = base.substring(0, 20).replaceAll(RegExp(r'\.+$'), '');
    if (base.length < 2) base = 'axis';
    final n = 1000 + Random.secure().nextInt(9000);
    return '$base.$n';
  }

  /// Création de compte. Avec les inscriptions libres : seulement le nom, le numéro et le mot de passe
  /// (le nom d'utilisateur est créé tout seul si [username] est vide).
  Future<void> register(
      {required String server,
      String invite = '',
      String username = '',
      String name = '',
      required String password,
      String? phone}) async {
    final a = Api(server);
    final id = await Identity.generate();
    final e164 = phone == null || phone.trim().isEmpty ? null : normalizePhone(phone);
    if (phone != null && phone.trim().isNotEmpty && e164 == null) throw ApiException(400, 'Numéro de téléphone invalide');
    final bundle = await id.publicBundle();
    final hash = e164 == null ? null : await phoneHash(e164);
    final auto = username.trim().isEmpty;
    Map<String, dynamic>? r;
    for (var attempt = 0; r == null; attempt++) {
      try {
        r = Map<String, dynamic>.from(await a.post('/api/register', {
          'invite': invite.trim(),
          'username': auto ? autoUsername(name) : username.trim(),
          if (hash != null) 'phoneHash': hash,
          ...bundle,
        }));
      } on ApiException catch (e) {
        // Nom créé tout seul déjà pris (rare) : on en tire un autre.
        if (auto && e.status == 409 && e.message.contains('nom') && attempt < 4) continue;
        if (e.status == 409 && e.message.contains('numéro')) {
          throw ApiException(409, 'Ce numéro a déjà un compte. Touche « J’ai déjà un compte » pour te connecter avec ton mot de passe.');
        }
        rethrow;
      }
    }
    api = a;
    identity = id;
    myId = r['id'];
    myUsername = r['username'];
    await store.prepareFor(myId!);
    await store.saveAccount({'server': a.baseUrl, 'identity': id.toJson(), 'userId': myId, 'username': myUsername});
    await _savePhone(e164);
    await _connect();
    try {
      await setBackupPassword(password);
    } catch (e) {
      debugPrint('Sauvegarde non envoyée : $e');
    }
    if (name.trim().isNotEmpty) {
      try {
        await setMyName(name.trim());
      } catch (e) {
        debugPrint('Nom affiché non enregistré : $e');
      }
    }
    unawaited(_afterLogin());
    notifyListeners();
  }

  /// Reconnexion à un compte existant sur un nouvel appareil (ou après déconnexion),
  /// grâce à la sauvegarde des clés chiffrée par mot de passe.
  /// [username] : le nom d'utilisateur ou le numéro de téléphone.
  Future<void> restore({required String server, required String username, required String password}) async {
    final a = Api(server);
    final login = username.trim();
    final e164 = looksLikePhone(login) ? normalizePhone(login) : null;
    final who = e164 != null ? {'phoneHash': await phoneHash(e164)} : {'username': login};
    final params = Map<String, dynamic>.from(await a.post('/api/backup/params', who));
    final (key, auth) = await backupKeysFor(password, params);
    final backup = Map<String, dynamic>.from(await a.post('/api/backup/fetch', {...who, 'auth': auth}));
    final Identity id;
    try {
      id = await openKeyBackup(key, backup);
    } catch (_) {
      throw ApiException(401, 'Mot de passe incorrect');
    }
    api = a;
    identity = id;
    myId = backup['userId'];
    myUsername = backup['username'];
    if (e164 != null) await _savePhone(e164);
    await store.prepareFor(myId!);
    await store.saveAccount({'server': a.baseUrl, 'identity': id.toJson(), 'userId': myId, 'username': myUsername});
    final prefs = await SharedPreferences.getInstance();
    callLog = [
      for (final j in jsonDecode(prefs.getString('axis_calls') ?? '[]') as List) CallLogEntry.fromJson(Map<String, dynamic>.from(j))
    ];
    await _connect();
    unawaited(_afterLogin());
    notifyListeners();
    // Nouvel appareil : on récupère aussitôt la sauvegarde des discussions, s'il y en a une.
    unawaited(restoreHistory().then((n) => restoredOnLogin = n).catchError((e) {
      debugPrint('Restauration des discussions : $e');
      return 0;
    }));
  }

  // ---------- sauvegarde chiffrée des discussions (sur le serveur) ----------
  int? restoredOnLogin; // messages récupérés automatiquement à la reconnexion
  bool backingUp = false;

  Future<Map<String, dynamic>> historyBackupInfo() async => Map<String, dynamic>.from(await api!.get('/api/me/history/info'));

  /// Sauvegarde toutes les discussions de cet appareil (messages et références des fichiers, déjà chiffrés sur le serveur).
  Future<int> backupHistory() async {
    if (backingUp) return 0;
    backingUp = true;
    notifyListeners();
    try {
      final convs = <String, dynamic>{};
      var count = 0;
      for (final id in await store.historyIds()) {
        final list = messages[id]?.map((m) => m.toJson()).toList() ?? await store.loadHistory(id);
        if (list.isEmpty) continue;
        convs[id] = list;
        count += list.length;
      }
      final data = utf8.encode(jsonEncode({
        'v': 1,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
        'convs': convs,
        'calls': [for (final c in callLog) c.toJson()],
      }));
      final sealed = await sealHistory(identity!, myId!, GZipEncoder().encode(data));
      try {
        await api!.putBytes('/api/me/history', sealed, 'application/octet-stream');
      } on ApiException catch (e) {
        if (e.status == 402) storageFull = true;
        rethrow;
      }
      storageFull = false;
      (await SharedPreferences.getInstance()).setInt('axis_last_backup', DateTime.now().millisecondsSinceEpoch);
      return count;
    } finally {
      backingUp = false;
      notifyListeners();
    }
  }

  /// Récupère la sauvegarde et la fusionne avec les discussions présentes. Renvoie le nombre de messages ajoutés.
  Future<int> restoreHistory() async {
    final info = await historyBackupInfo();
    if (info['exists'] != true) return 0;
    final blob = await api!.getBytes('/api/me/history');
    final j = jsonDecode(utf8.decode(GZipDecoder().decodeBytes(await openHistory(identity!, myId!, blob)))) as Map<String, dynamic>;
    var added = 0;
    for (final e in (j['convs'] as Map<String, dynamic>).entries) {
      await _loadHistory(e.key);
      final list = messages[e.key]!;
      final known = list.map((m) => m.id).toSet();
      for (final raw in e.value as List) {
        final m = ChatMessage.fromJson(Map<String, dynamic>.from(raw));
        if (known.add(m.id)) {
          list.add(m);
          added++;
        }
      }
      list.sort((a, b) => a.ts.compareTo(b.ts));
      await store.saveHistory(e.key, list.map((x) => x.toJson()).toList());
    }
    if (callLog.isEmpty && j['calls'] is List) {
      callLog = [for (final c in j['calls'] as List) CallLogEntry.fromJson(Map<String, dynamic>.from(c))];
      (await SharedPreferences.getInstance()).setString('axis_calls', jsonEncode([for (final c in callLog) c.toJson()]));
    }
    await refreshConversations();
    return added;
  }

  bool autoBackup = true;

  /// Sauvegarde automatique : au plus une fois par jour, quand l'appli est ouverte.
  Future<void> _maybeAutoBackup() async {
    final prefs = await SharedPreferences.getInstance();
    autoBackup = prefs.getBool('axis_auto_backup') ?? true;
    if (!autoBackup || identity == null || api == null) return;
    final last = prefs.getInt('axis_last_backup') ?? 0;
    if (DateTime.now().millisecondsSinceEpoch - last < 24 * 3600 * 1000) return;
    try {
      await backupHistory();
    } catch (e) {
      debugPrint('Sauvegarde automatique : $e');
    }
  }

  Future<void> setAutoBackup(bool v) async {
    autoBackup = v;
    (await SharedPreferences.getInstance()).setBool('axis_auto_backup', v);
    notifyListeners();
  }

  // ---------- import d'une discussion WhatsApp exportée ----------
  /// Ajoute les messages d'un export WhatsApp à une discussion, sur cet appareil (rien n'est envoyé aux autres).
  /// Les photos, vocaux et vidéos sont chiffrés puis déposés sur le serveur, comme des pièces jointes.
  Future<int> importWhatsApp(String convId, WaExport ex, String meName, {void Function(int done, int total)? progress}) async {
    final c = conv(convId)!;
    final other = c.other(myId!);
    await _loadHistory(convId);
    final list = messages[convId]!;
    final known = list.map((m) => m.id).toSet();
    var added = 0, done = 0;
    try {
      for (final w in ex.messages) {
        progress?.call(done++, ex.messages.length);
        final mine = w.sender == meName;
        final senderId = mine ? myId! : (other?.id ?? 'wa:${w.sender}');
        final senderName = mine ? myName : (other != null ? other.name : w.sender);
        final digest = await Sha256().hash(utf8.encode('$convId|${w.time.millisecondsSinceEpoch}|${w.sender}|${w.text}|${w.attachment}'));
        final id = 'wa-${digest.bytes.take(12).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
        if (w.system) {
          // Événement WhatsApp : ligne grise au centre (corrige aussi un import précédent).
          final sys = <String, dynamic>{'type': 'system', 'text': w.text, 'imported': 'whatsapp'};
          final i = list.indexWhere((m) => m.id == id);
          if (i >= 0) {
            if (list[i].type != 'system') list[i] = ChatMessage(id: id, convId: convId, senderId: list[i].senderId, senderName: list[i].senderName, ts: list[i].ts, content: sys);
            continue;
          }
          list.add(ChatMessage(id: id, convId: convId, senderId: senderId, senderName: senderName, ts: w.time.millisecondsSinceEpoch, content: sys));
          known.add(id);
          added++;
          continue;
        }
        if (known.contains(id)) continue;
        Map<String, dynamic> content;
        final file = w.attachment == null ? null : ex.files[w.attachment];
        if (file != null) {
          final enc = await encryptFile(file);
          final blobId = await api!.uploadBlob(enc.blob, imported: true);
          final ext = w.attachment!.split('.').last.toLowerCase();
          final type = const {'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic'}.contains(ext)
              ? 'image'
              : const {'mp4', 'mov', '3gp', 'webm', 'mkv'}.contains(ext)
                  ? 'video'
                  : const {'opus', 'ogg', 'm4a', 'aac', 'mp3', 'amr', 'wav'}.contains(ext)
                      ? 'audio'
                      : 'file';
          unawaited(_media.put(blobId, file));
          content = {
            'type': type,
            'name': w.attachment,
            'size': file.length,
            'blob': blobId,
            'key': enc.key,
            'nonce': enc.nonce,
            if (type == 'audio' && (ext == 'opus' || w.attachment!.startsWith('PTT') || w.attachment!.contains('AUDIO'))) 'voice': true,
            if (ext == 'opus') 'mime': 'audio/ogg',
            if (type == 'audio' && audioDurationMs(file) != null) 'duration': audioDurationMs(file),
            if (w.text.trim().isNotEmpty) 'caption': w.text.trim(),
          };
        } else if (w.attachment != null || w.mediaOmitted) {
          content = {'type': 'text', 'text': '📎 ${w.attachment ?? 'Média'} (non inclus dans l’export)${w.text.isNotEmpty ? '\n${w.text}' : ''}'};
        } else {
          content = {'type': 'text', 'text': w.text};
        }
        content['imported'] = 'whatsapp';
        list.add(ChatMessage(id: id, convId: convId, senderId: senderId, senderName: senderName, ts: w.time.millisecondsSinceEpoch, content: content));
        known.add(id);
        added++;
      }
    } finally {
      // Import interrompu (espace plein, réseau) : ce qui est déjà importé est gardé ; relancer l'import complète le reste.
      list.sort((a, b) => a.ts.compareTo(b.ts));
      await store.saveHistory(convId, list.map((x) => x.toJson()).toList());
      await refreshConversations();
    }
    return added;
  }

  // ---------- espace de stockage (1 Go gratuit, offres au-delà) ----------
  /// Augmente quand le propriétaire change l'espace de l'utilisateur : l'écran se recharge.
  int storageVersion = 0;

  /// Vrai quand la dernière sauvegarde automatique a été refusée faute de place.
  bool storageFull = false;

  Future<Map<String, dynamic>> storageInfo() async {
    final s = Map<String, dynamic>.from(await api!.get('/api/me/storage'));
    _applyStorage(s);
    return s;
  }

  /// Niveau de remplissage : ok, warn (80 %), critical (95 %), full (envoi bloqué).
  String storageLevel = 'ok';
  double storageRatio = 0;

  void _applyStorage(Map<String, dynamic> s) {
    final used = (s['used'] as num?) ?? 0, quota = (s['quota'] as num?) ?? 1;
    final level = s['level'] as String? ?? 'ok';
    final ratio = quota > 0 ? (used / quota).toDouble() : 1.0;
    final changed = level != storageLevel || (ratio - storageRatio).abs() > 0.005;
    storageLevel = level;
    storageRatio = ratio;
    storageFull = level == 'full';
    if (changed) notifyListeners();
    unawaited(_storageAlert(level, ratio));
  }

  /// Alerte (notification) quand l'espace passe à 80 %, 95 % puis plein — une fois par palier.
  Future<void> _storageAlert(String level, double ratio) async {
    const rank = {'ok': 0, 'warn': 1, 'critical': 2, 'full': 3};
    final prefs = await SharedPreferences.getInstance();
    final key = 'axis_storage_alert_${myId ?? ''}';
    final last = prefs.getInt(key) ?? 0;
    final now = rank[level] ?? 0;
    if (now == last) return;
    await prefs.setInt(key, now); // redescendu (offre achetée) : les alertes repartent de zéro
    if (now < last) return;
    final pct = (ratio * 100).clamp(0, 100).round();
    await notifier.showStorageAlert(
        title: now == 3 ? 'Espace de stockage plein' : 'Espace de stockage presque plein ($pct %)',
        body: now == 3
            ? 'Tu ne peux plus envoyer de messages, photos, vidéos ni vocaux. Tes discussions restent lisibles. Touche pour choisir une offre.'
            : 'Choisis une offre avant d’être bloqué. Touche pour voir les offres.');
  }

  /// Rafraîchit le niveau (après un envoi de fichier, à la connexion…), sans jamais lever d'erreur.
  Future<void> refreshStorageStatus() async {
    if (api?.token == null) return;
    try {
      await storageInfo();
    } catch (_) {}
  }

  /// Notification « espace plein » touchée : ouvre l'écran des offres.
  void Function()? onOpenStorage;

  /// Demande d'achat : le propriétaire reçoit aussitôt une notification avec sonnerie.
  /// [year] : un an payé d'avance, avec la remise de l'offre.
  Future<Map<String, dynamic>> requestStoragePlan(String planId,
          {String? payerName, String? payerPhone, String? reference, bool year = false}) async =>
      Map<String, dynamic>.from(await api!.post('/api/me/storage/request', {
        'plan': planId,
        'period': year ? 'year' : 'month',
        if (payerName != null && payerName.trim().isNotEmpty) 'payerName': payerName.trim(),
        if (payerPhone != null && payerPhone.trim().isNotEmpty) 'payerPhone': payerPhone.trim(),
        if (reference != null && reference.trim().isNotEmpty) 'reference': reference.trim(),
      }));

  /// Augmente à chaque nouvelle demande d'achat reçue par le propriétaire : l'Espace propriétaire se recharge.
  int ownerVersion = 0;

  // ---------- Lives (diffusion en direct, serveur LiveKit) ----------
  /// Lives en cours de mes contacts (onglet Story).
  List<Map<String, dynamic>> lives = [];

  /// Lives activés sur le serveur (LiveKit installé par le propriétaire).
  bool livesEnabled = false;

  /// Augmente quand l'offre Live change (paiement validé ou refusé) : les écrans se rechargent.
  int liveVersion = 0;

  /// Axis Store : augmente quand une boutique, un produit ou une commande change (écrans rechargés).
  int storeVersion = 0;

  /// Dernier refus d'un spectateur faute de place, pour le diffuseur (« limite atteinte »).
  final liveFull = ValueNotifier<Map<String, dynamic>?>(null);

  Future<void> refreshLives() async {
    if (api?.token == null) return;
    try {
      final r = await api!.get('/api/lives');
      lives = [for (final l in r['lives'] as List) Map<String, dynamic>.from(l)];
      livesEnabled = r['enabled'] == true;
      notifyListeners();
    } catch (_) {} // serveur pas encore à jour
  }

  /// [isPublic] : visible par tous les utilisateurs (réservé à l'offre Live), sinon par les contacts.
  Future<Map<String, dynamic>> startLive(String title, {bool isPublic = false}) async =>
      Map<String, dynamic>.from(await api!.post('/api/lives', {'title': title, if (isPublic) 'public': true}));
  Future<Map<String, dynamic>> joinLive(String id) async => Map<String, dynamic>.from(await api!.post('/api/lives/$id/join'));
  Future<Map<String, dynamic>> pingLive(String id, {int hearts = 0}) async =>
      Map<String, dynamic>.from(await api!.post('/api/lives/$id/ping', {if (hearts > 0) 'hearts': hearts}));
  Future<void> leaveLive(String id) async {
    try {
      await api!.post('/api/lives/$id/leave');
    } catch (_) {}
  }

  Future<Map<String, dynamic>> endLive(String id) async {
    final r = Map<String, dynamic>.from(await api!.delete('/api/lives/$id'));
    unawaited(refreshLives());
    return r;
  }

  // ----- invités d'un Live : monter en direct avec le diffuseur (écran partagé) -----
  /// Événements « invités » (demande, invitation, accord, refus, arrivée, départ) pour l'écran du Live ouvert.
  final liveStage = StreamController<Map<String, dynamic>>.broadcast();
  Future<void> requestLiveStage(String id) async => api!.post('/api/lives/$id/stage/request');
  Future<void> inviteToLive(String id, String userId) async => api!.post('/api/lives/$id/stage/invite', {'userId': userId});
  Future<void> acceptLiveRequest(String id, String userId) async => api!.post('/api/lives/$id/stage/accept', {'userId': userId});
  /// Diffuseur : refuser la demande de [userId]. Spectateur (sans [userId]) : refuser l'invitation.
  Future<void> declineLiveStage(String id, [String? userId]) async =>
      api!.post('/api/lives/$id/stage/decline', {if (userId != null) 'userId': userId});
  /// Monter en direct (invitation reçue ou demande acceptée) : jeton LiveKit caméra + micro.
  Future<Map<String, dynamic>> joinLiveStage(String id) async => Map<String, dynamic>.from(await api!.post('/api/lives/$id/stage/join'));
  /// Quitter l'écran (invité), ou retirer [userId] (diffuseur).
  Future<void> leaveLiveStage(String id, [String? userId]) async =>
      api!.post('/api/lives/$id/stage/leave', {if (userId != null) 'userId': userId});
  Future<Map<String, dynamic>> liveStageInfo(String id) async => Map<String, dynamic>.from(await api!.get('/api/lives/$id/stage'));

  Future<Map<String, dynamic>> liveOffer() async => Map<String, dynamic>.from(await api!.get('/api/me/live-offer'));

  /// Demande de l'offre Live (plus de spectateurs) : même parcours que le stockage.
  Future<Map<String, dynamic>> requestLiveOffer({String? payerName, String? payerPhone, String? reference, bool year = false}) async =>
      Map<String, dynamic>.from(await api!.post('/api/me/live-offer/request', {
        'period': year ? 'year' : 'month',
        if (payerName != null && payerName.trim().isNotEmpty) 'payerName': payerName.trim(),
        if (payerPhone != null && payerPhone.trim().isNotEmpty) 'payerPhone': payerPhone.trim(),
        if (reference != null && reference.trim().isNotEmpty) 'reference': reference.trim(),
      }));

  Future<void> cancelLiveOffer() async => api!.delete('/api/me/live-offer/request');

  // ----- salles de classe et conférences louées (Live réservé aux participants inscrits) -----
  /// Augmente quand une de mes salles change (validée, refusée, nouvel inscrit) : les écrans se rechargent.
  int classroomVersion = 0;
  Future<Map<String, dynamic>> classrooms() async => Map<String, dynamic>.from(await api!.get('/api/classrooms'));
  /// Fiche d'une salle ; le formateur a la présence de la séance [session] (début), sinon de la séance en cours ou de la dernière.
  Future<Map<String, dynamic>> classroom(String id, {int? session}) async =>
      Map<String, dynamic>.from(await api!.get('/api/classrooms/$id${session != null ? '?session=$session' : ''}'));
  Future<Map<String, dynamic>> requestClassroom(Map<String, dynamic> body) async =>
      Map<String, dynamic>.from(await api!.post('/api/classrooms', body));
  Future<void> cancelClassroom(String id) async => api!.delete('/api/classrooms/$id');
  Future<Map<String, dynamic>> joinClassroom(String code) async =>
      Map<String, dynamic>.from(await api!.post('/api/classrooms/join', {'code': code}));
  Future<void> leaveClassroom(String id) async => api!.post('/api/classrooms/$id/leave');
  /// Formateur : ouvrir la salle (même réponse que le démarrage d'un Live).
  Future<Map<String, dynamic>> startClassroom(String id) async => Map<String, dynamic>.from(await api!.post('/api/classrooms/$id/start'));
  /// Formateur : changer les dates des séances (même nombre, même durée, mêmes places ; code et inscrits gardés).
  Future<Map<String, dynamic>> rescheduleClassroom(String id, List<int> sessions) async =>
      Map<String, dynamic>.from(await api!.putJson('/api/classrooms/$id/schedule', {'sessions': sessions}));
  // Documents du cours (PDF) : déposés par le formateur, lisibles à tout moment par les inscrits.
  Future<Map<String, dynamic>> classroomDocuments(String id) async =>
      Map<String, dynamic>.from(await api!.get('/api/classrooms/$id/documents'));
  Future<Map<String, dynamic>> addClassroomDocument(String id, String name, Uint8List pdf) async => Map<String, dynamic>.from(
      await api!.postBytes('/api/classrooms/$id/documents?name=${Uri.encodeQueryComponent(name)}', pdf, 'application/pdf'));
  Future<Uint8List> classroomDocument(String id, String docId) => api!.getBytes('/api/classrooms/$id/documents/$docId');
  Future<Map<String, dynamic>> updateClassroomDocument(String id, String docId, Map<String, dynamic> changes) async =>
      Map<String, dynamic>.from(await api!.putJson('/api/classrooms/$id/documents/$docId', changes));
  Future<void> deleteClassroomDocument(String id, String docId) async => api!.delete('/api/classrooms/$id/documents/$docId');
  Future<Map<String, dynamic>> newClassroomCode(String id) async => Map<String, dynamic>.from(await api!.post('/api/classrooms/$id/code'));
  Future<Map<String, dynamic>> removeClassroomMember(String id, String userId) async =>
      Map<String, dynamic>.from(await api!.delete('/api/classrooms/$id/members/$userId'));

  Future<void> _onClassroomEvent(Map<String, dynamic> p) async {
    classroomVersion++;
    notifyListeners();
    final title = p['title'] as String? ?? '';
    switch (p['action']) {
      case 'approved':
        await notifier.showLive(title: 'Salle de classe validée ✅', body: '« $title » : ton code d’accès est prêt, partage-le à tes participants.');
      case 'rejected':
        await notifier.showLive(title: 'Salle de classe refusée', body: '« $title » : ouvre Salles de classe pour voir le motif.');
      case 'cancelled':
        await notifier.showLive(title: 'Salle de classe annulée', body: '« $title » a été annulée par Axis Free.');
      case 'document':
        await notifier.showLive(title: 'Nouveau document 📄', body: '« $title » : ${p['name'] ?? 'un document'} est disponible dans la salle.');
      case 'rescheduled':
        final d = DateTime.fromMillisecondsSinceEpoch((p['startsAt'] as num).toInt());
        String two(int n) => n.toString().padLeft(2, '0');
        await notifier.showLive(
            title: 'Nouvel horaire 📅',
            body: '« $title » : ${(p['moved'] as num? ?? 1) > 1 ? 'des séances sont déplacées, dont une' : 'séance déplacée'} au ${two(d.day)}/${two(d.month)}/${d.year} à ${two(d.hour)}:${two(d.minute)}.');
    }
  }

  // ---------- cotisations du grin (baptêmes, mariages…) ----------
  /// Augmente à chaque changement : les écrans des cotisations se rechargent.
  int cotisationVersion = 0;
  /// Notification de cotisation touchée : ouvre la fiche.
  void Function(String id)? onOpenCotisation;
  Future<List<Map<String, dynamic>>> groupCotisations(String convId) async =>
      List<Map<String, dynamic>>.from((await api!.get('/api/conversations/$convId/cotisations') as List).map((e) => Map<String, dynamic>.from(e)));
  Future<List<Map<String, dynamic>>> myCotisations() async =>
      List<Map<String, dynamic>>.from((await api!.get('/api/cotisations') as List).map((e) => Map<String, dynamic>.from(e)));
  Future<Map<String, dynamic>> cotisation(String id) async => Map<String, dynamic>.from(await api!.get('/api/cotisations/$id'));
  Future<Map<String, dynamic>> createCotisation(String convId, Map<String, dynamic> body) async {
    final c = Map<String, dynamic>.from(await api!.post('/api/conversations/$convId/cotisations', body));
    cotisationVersion++;
    notifyListeners();
    return c;
  }
  Future<Map<String, dynamic>> updateCotisation(String id, Map<String, dynamic> changes) async =>
      Map<String, dynamic>.from(await api!.putJson('/api/cotisations/$id', changes));
  Future<Map<String, dynamic>> markCotisationPaid(String id, String userId, int amount) async =>
      Map<String, dynamic>.from(await api!.putJson('/api/cotisations/$id/payments/$userId', {'amount': amount}));
  Future<Map<String, dynamic>> unmarkCotisationPaid(String id, String userId) async =>
      Map<String, dynamic>.from(await api!.delete('/api/cotisations/$id/payments/$userId'));
  /// Relance ceux qui n'ont pas encore cotisé ; renvoie combien ont été prévenus.
  Future<int> remindCotisation(String id) async => ((await api!.post('/api/cotisations/$id/remind'))['reminded'] as num).toInt();
  Future<Map<String, dynamic>> closeCotisation(String id, {bool reopen = false}) async =>
      Map<String, dynamic>.from(await api!.post('/api/cotisations/$id/close', {'reopen': reopen}));
  Future<void> cancelCotisation(String id) async {
    await api!.delete('/api/cotisations/$id');
    cotisationVersion++;
    notifyListeners();
  }

  Future<void> _onCotisationEvent(Map<String, dynamic> p) async {
    cotisationVersion++;
    notifyListeners();
    final n = cotisationNotice(p);
    if (n != null) await notifier.showCotisation(id: p['id'] as String, title: n.title, body: n.body);
  }

  Future<void> _onLiveEvent(Map<String, dynamic> p) async {
    if (p['action'] == 'start' && p['classroomId'] != null) {
      await notifier.showLive(
          title: 'Ta salle de classe est ouverte 🎓',
          body: '${p['name'] ?? 'Le formateur'} a commencé « ${p['title'] ?? ''} » · touche pour entrer');
    } else if (p['action'] == 'start') {
      await notifier.showLive(
          title: '${p['name'] ?? 'Un contact'} est en direct${p['public'] == true ? ' 🌍' : ''}',
          body: (p['title'] as String?)?.isNotEmpty == true ? '${p['title']} · touche pour regarder' : 'Touche pour regarder le Live');
    }
    await refreshLives();
  }

  Future<void> _onOwnerAlert(Map<String, dynamic> p) async {
    ownerVersion++;
    notifyListeners();
    final gb = p['gb'] as num? ?? 0;
    final size = gb >= 1024 ? '${gb / 1024} To'.replaceAll('.0 ', ' ') : '${gb == gb.roundToDouble() ? gb.toInt() : gb} Go';
    final who = [p['name'], p['phone']].where((x) => x != null && '$x'.isNotEmpty).join(' · ');
    final what = p['product'] == 'live'
        ? 'Demande d’offre Live'
        : p['product'] == 'classroom'
            ? 'Demande de salle de classe : ${p['title'] ?? ''}'
            : 'Demande de stockage : $size';
    await notifier.showOwnerAlert(title: '$what${p['period'] == 'year' ? ' pour 1 an' : ''}', body: '$who\n${p['price'] ?? ''} · touche pour valider');
    // Appli ouverte : courte sonnerie (sauf pendant un appel).
    if (inForeground && callPhase == CallPhase.idle) {
      await ringer.ring();
      Future.delayed(const Duration(seconds: 6), () {
        if (callPhase == CallPhase.idle) ringer.stop();
      });
    }
  }

  /// Cet appareil reçoit (ou ne reçoit plus) les demandes d'achat du serveur.
  Future<void> _ownerAlerts(bool on, String secret) async {
    try {
      await api?.putJson('/api/me/owner-alerts', {'secret': secret, 'on': on});
    } catch (e) {
      debugPrint('Alertes du propriétaire : $e');
    }
  }

  Future<void> cancelStorageRequest() async => api!.delete('/api/me/storage/request');

  Future<void> setBackupPassword(String password) async {
    final b = await createKeyBackup(identity!, myId!, myUsername!, password);
    await api!.putJson('/api/me/backup', b);
    hasBackup = true;
    notifyListeners();
  }

  Future<void> setPhone(String raw) async {
    final e164 = normalizePhone(raw);
    if (e164 == null) throw ApiException(400, 'Numéro de téléphone invalide');
    await api!.putJson('/api/me/phone', {'phoneHash': await phoneHash(e164)});
    hasPhone = true;
    notifyListeners();
  }

  /// Utilisateurs d'Axis Free correspondant à ces numéros (comparaison par empreinte).
  Future<Map<String, Map<String, dynamic>>> lookupPhones(Iterable<String> e164s) async {
    final byHash = <String, String>{};
    for (final n in e164s.toSet()) {
      byHash[await phoneHash(n)] = n;
    }
    if (byHash.isEmpty) return {};
    final found = await api!.post('/api/users/lookup', {'hashes': byHash.keys.toList()}) as List;
    final out = <String, Map<String, dynamic>>{};
    for (final u in found.cast<Map<String, dynamic>>()) {
      out[byHash[u['hash']]!] = u;
      avatarVers[u['id']] = u['avatarVer'] as int?;
    }
    return out;
  }

  /// Démarre une discussion à partir d'un nom d'utilisateur ou d'un numéro de téléphone.
  Future<Conversation> startDirectByNameOrPhone(String input) async {
    if (looksLikePhone(input)) {
      final e164 = normalizePhone(input);
      if (e164 == null) throw ApiException(400, 'Numéro de téléphone invalide');
      final found = await lookupPhones([e164]);
      if (found.isEmpty) throw ApiException(404, 'Aucun compte Axis Free avec le numéro $e164');
      return startDirect(found.values.first['username'] as String);
    }
    return startDirect(input);
  }

  /// Crée une invitation personnelle et renvoie le message prêt à envoyer (SMS, WhatsApp…).
  Future<String> inviteMessage({String? note}) async {
    final r = await api!.post('/api/invites', {'note': note ?? ''});
    final code = r['code'] as String;
    final server = api!.baseUrl;
    return 'Salut ! Rejoins-moi sur Axis Free, la messagerie chiffrée que j’utilise.\n'
        '📱 Android : $androidApkUrl\n'
        '🍏 iPhone : ouvre $server/?invite=$code dans Safari, crée ton compte, puis Partager ⬆️ > « Sur l’écran d’accueil »\n'
        '💻 PC : $server/?invite=$code\n'
        '🔑 Code d’invitation : $code\n'
        'Mon nom sur Axis Free : $myUsername\n'
        'Copie ce message avant d’ouvrir l’appli : le code se colle tout seul.';
  }

  // ---------- espace propriétaire du serveur ----------
  Future<void> unlockOwner(String secret) async {
    await api!.owner('GET', '/api/admin/check', secret.trim());
    ownerSecret = secret.trim();
    await store.saveOwnerSecret(ownerSecret);
    unawaited(_ownerAlerts(true, ownerSecret!));
    notifyListeners();
  }

  Future<void> lockOwner() async {
    final s = ownerSecret;
    if (s != null) await _ownerAlerts(false, s);
    ownerSecret = null;
    await store.saveOwnerSecret(null);
    notifyListeners();
  }

  Future<dynamic> ownerCall(String method, String path, [Object? body]) => api!.owner(method, path, ownerSecret!, body);
  Future<Uint8List> ownerBytes(String path) => api!.ownerBytes(path, ownerSecret!);

  /// Supprime définitivement le compte sur le serveur, puis efface tout sur cet appareil.
  Future<void> deleteAccount() async {
    await api!.delete('/api/me');
    tab.value = 0;
    await logoutAndWipe(eraseHistory: true);
  }

  Future<void> logoutAndWipe({bool eraseHistory = false}) async {
    await calls.hangup();
    await groupCalls.hangup();
    try {
      await api?.post('/api/auth/logout');
    } catch (_) {}
    final id = identity;
    identity = null; // empêche toute reconnexion automatique pendant l'effacement
    await _disconnect();
    if (id == null) return;
    await notifier.setBackgroundService(false);
    if (eraseHistory) {
      await store.wipe();
      await _media.clear();
    } else {
      await store.signOut(myId!);
    }
    callLog = [];
    ownerSecret = null;
    avatarVers.clear();
    _avatarCache.clear();
    api = null;
    identity = null;
    myId = null;
    myUsername = null;
    conversations = [];
    messages.clear();
    unread.clear();
    statuses = [];
    favorites.clear();
    chatLists.clear();
    notifyListeners();
  }

  Future<void> _login() async {
    final c = await api!.post('/api/auth/challenge', {'username': myUsername});
    final sig = await identity!.signLogin(c['nonce']);
    final r = await api!.post('/api/auth/login', {'username': myUsername, 'nonce': c['nonce'], 'signature': sig});
    api!.token = r['token'];
  }

  // ---------- temps réel ----------
  bool _connecting = false;
  Future<void> _connect() async {
    _reconnect?.cancel();
    if (!hasAccount || api == null) return;
    // Une seule connexion à la fois : deux connexions ouvertes en même temps se volaient les appels.
    if (_connecting) return;
    _connecting = true;
    try {
      // Garde-fou : une connexion qui n'aboutit pas en 60 s est abandonnée puis relancée,
      // au lieu de laisser le point orange indéfiniment.
      await _connectOnce().timeout(const Duration(seconds: 60), onTimeout: () {
        debugPrint('Connexion trop longue : nouvelle tentative');
        _connGen++; // la tentative abandonnée ne doit plus rien ouvrir
        _scheduleReconnect();
      });
    } finally {
      _connecting = false;
    }
  }

  int _connGen = 0;
  Future<void> _connectOnce() async {
    final gen = ++_connGen;
    status = ConnectionStatus.connecting;
    notifyListeners();
    try {
      await _login();
      try {
        final me = await api!.get('/api/me');
        avatarVers[myId!] = me['avatarVer'] as int?;
        hasBackup = me['hasBackup'] == true;
        hasPhone = me['hasPhone'] == true;
        myDisplayName = me['displayName'] as String?;
      } catch (_) {}
      await refreshConversations();
      for (final c in conversations) {
        await _loadHistory(c.id);
      }
      unawaited(refreshStorageStatus());
      unawaited(refreshStatuses());
      unawaited(refreshLives());
      unawaited(loadAnnounceMutes());
      await loadChatFilters();
      await _wsSub?.cancel();
      final ws = api!.openSocket();
      // On attend que la connexion soit vraiment ouverte avant d'afficher « Connecté ».
      try {
        await ws.ready.timeout(const Duration(seconds: 20));
      } catch (_) {
        unawaited(ws.sink.close().catchError((_) => null));
        rethrow;
      }
      if (gen != _connGen) {
        unawaited(ws.sink.close().catchError((_) => null)); // tentative abandonnée entre-temps
        return;
      }
      _ws = ws;
      _lastFrame = DateTime.now();
      _wsSub = ws.stream.listen(_onFrame, onDone: () {
        if (_ws == ws) _scheduleReconnect();
      }, onError: (_) {
        if (_ws == ws) _scheduleReconnect();
      });
      _startKeepAlive();
      status = ConnectionStatus.online;
      _backoff = 1;
      for (final f in _pendingSignals) {
        ws.sink.add(f);
      }
      _pendingSignals.clear();
      unawaited(calls.resendInvite()); // appel sortant pas encore arrivé chez l'autre
      // À chaque connexion, on redonne au serveur le jeton de réveil de ce téléphone : s'il avait été perdu
      // (serveur réinstallé, jeton renouvelé par Google), le téléphone redevient joignable appli fermée.
      final pt = _pushToken;
      if (pt != null) unawaited(api!.putJson('/api/me/push', {'token': pt, 'platform': 'android'}).catchError((_) => null));
      if (kIsWeb) unawaited(_refreshWebPush());
    } catch (e) {
      debugPrint('Connexion impossible : $e');
      if (gen == _connGen) _scheduleReconnect();
    }
    notifyListeners();
  }

  void _scheduleReconnect() {
    if (!hasAccount) return;
    status = ConnectionStatus.offline;
    notifyListeners();
    _reconnect?.cancel();
    _reconnect = Timer(Duration(seconds: _backoff), _connect);
    _backoff = (_backoff * 2).clamp(1, 60);
  }

  /// Toutes les 25 s (appli ouverte) : petit signe de vie au serveur. Sans aucune nouvelle du serveur
  /// depuis 75 s, la connexion est morte (réseau changé, 4G perdue) : on la rouvre. On ne coupe jamais
  /// une connexion simplement lente, ce qui faisait passer le point à l'orange pour rien.
  void _startKeepAlive() {
    _keepAlive?.cancel();
    _keepAlive = Timer.periodic(const Duration(seconds: 25), (_) async {
      final ws = _ws;
      if (ws == null || status != ConnectionStatus.online || !inForeground) return;
      if (DateTime.now().difference(_lastFrame) > const Duration(seconds: 75)) {
        await _disconnect();
        _reconnectNow();
        return;
      }
      try {
        ws.sink.add(jsonEncode({'type': 'ping'}));
      } catch (_) {}
    });
  }

  Future<void> _disconnect() async {
    _keepAlive?.cancel();
    _reconnect?.cancel();
    await _wsSub?.cancel();
    await _ws?.sink.close();
    _ws = null;
    status = ConnectionStatus.offline;
  }

  Future<void> _onFrame(dynamic raw) async {
    _lastFrame = DateTime.now();
    final frame = jsonDecode(raw as String) as Map<String, dynamic>;
    if (frame['type'] == 'signal') return _onSignal(frame['from'] as String, Map<String, dynamic>.from(frame['data']));
    // L'appel reste en attente sur le serveur : on continue de sonner, on n'abandonne pas.
    if (frame['type'] == 'signal-offline') return calls.onPeerOffline(frame['to'] as String, frame['reason'] as String?);
    if (frame['type'] == 'signal-pushed') return calls.onPeerWaking(frame['to'] as String);
    if (frame['type'] == 'signal-ringing') return calls.onPeerRinging(frame['to'] as String);
    if (frame['type'] == 'pong') {
      _lastPong = DateTime.now();
      return;
    }
    if (frame['type'] == 'typing') return _onPeerActivity(frame['conv'] as String, frame['from'] as String, frame['state'] as String?);
    if (frame['type'] != 'event') return;
    final payload = frame['payload'] as Map<String, dynamic>;
    try {
      if (payload['kind'] == 'message') {
        await _receive(Map<String, dynamic>.from(payload['envelope']), payload['serverTs'] as int);
      } else if (payload['kind'] == 'missed-call') {
        await _onMissedCall(payload);
      } else if (payload['kind'] == 'conv') {
        await refreshConversations();
        await _addGroupEventLine(payload);
      } else if (payload['kind'] == 'status') {
        _scheduleStatusRefresh();
      } else if (payload['kind'] == 'storage-request') {
        await _onOwnerAlert(payload);
      } else if (payload['kind'] == 'store-alert') {
        // Axis Store : demande de boutique, produit à vérifier, signalement ou commande.
        ownerVersion++;
        storeVersion++;
        notifyListeners();
        await notifier.showOwnerAlert(title: '${payload['title'] ?? 'Axis Store'}', body: '${payload['body'] ?? ''}');
      } else if (payload['kind'] == 'scheduled') {
        // Un envoi programmé vient de partir : la liste et les stories se mettent à jour.
        scheduledVersion++;
        notifyListeners();
        _scheduleStatusRefresh();
      } else if (payload['kind'] == 'store') {
        storeVersion++;
        notifyListeners();
      } else if (payload['kind'] == 'live') {
        await _onLiveEvent(payload);
      } else if (payload['kind'] == 'live-stage') {
        liveStage.add(Map<String, dynamic>.from(payload));
      } else if (payload['kind'] == 'live-full') {
        liveFull.value = Map<String, dynamic>.from(payload);
      } else if (payload['kind'] == 'cotisation') {
        await _onCotisationEvent(Map<String, dynamic>.from(payload));
      } else if (payload['kind'] == 'classroom') {
        await _onClassroomEvent(Map<String, dynamic>.from(payload));
      } else if (payload['kind'] == 'live-offer') {
        liveVersion++;
        notifyListeners();
      } else if (payload['kind'] == 'storage') {
        storageVersion++;
        storageFull = false;
        notifyListeners();
        unawaited(refreshStorageStatus());
      } else if (payload['kind'] == 'follow') {
        // Nouvel abonné ou désabonnement : compteurs du profil à jour.
        followVersion++;
        notifyListeners();
      } else if (payload['kind'] == 'profile') {
        if (payload['business'] == true || payload['refresh'] == true) {
          final uid = payload['userId'] as String;
          _peers.remove(uid); // nom affiché à jour
          if (uid == myId) {
            final me = await api!.get('/api/me');
            myDisplayName = me['displayName'] as String?;
          }
          await refreshConversations(); // badge ✓, nom d'entreprise ou nom affiché modifié
        } else {
          avatarVers[payload['userId'] as String] = payload['avatarVer'] as int?;
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('Événement ignoré : $e');
    }
    _ws?.sink.add(jsonEncode({
      'type': 'ack',
      'ids': [frame['qid']]
    }));
  }

  // ---------- « écrit… » / « enregistre un vocal… » ----------
  /// Ce que font mes contacts en ce moment, par discussion puis par personne (écrit ou enregistre).
  final Map<String, Map<String, ({PeerActivity what, DateTime until})>> _activity = {};
  Timer? _activitySweep;
  /// Dernier état envoyé, par discussion : on ne le renvoie que s'il change ou toutes les 3 s.
  final Map<String, ({PeerActivity? what, DateTime at})> _myActivity = {};

  /// Je suis en train d'écrire / d'enregistrer un vocal dans [convId] (null : j'ai arrêté).
  /// Appelé souvent (à chaque lettre) : l'envoi au serveur est limité à un toutes les 3 s.
  void setMyActivity(String convId, PeerActivity? what) {
    final last = _myActivity[convId];
    final now = DateTime.now();
    if (last != null && last.what == what && (what == null || now.difference(last.at) < const Duration(seconds: 3))) return;
    if (last == null && what == null) return;
    _myActivity[convId] = (what: what, at: now);
    if (what == null) _myActivity.remove(convId);
    final ws = _ws;
    if (ws == null || status != ConnectionStatus.online) return;
    try {
      ws.sink.add(jsonEncode({'type': 'typing', 'conv': convId, 'state': what?.name ?? 'idle'}));
    } catch (_) {}
  }

  void _onPeerActivity(String convId, String from, String? state) {
    if (from == myId) return;
    final what = PeerActivity.values.where((a) => a.name == state).firstOrNull;
    final byUser = _activity.putIfAbsent(convId, () => {});
    if (what == null) {
      if (byUser.remove(from) == null) return;
      if (byUser.isEmpty) _activity.remove(convId);
    } else {
      // Sans nouvelle dans 6 s (réseau coupé, appli fermée), l'indication disparaît d'elle-même.
      byUser[from] = (what: what, until: DateTime.now().add(const Duration(seconds: 6)));
      _activitySweep ??= Timer.periodic(const Duration(seconds: 1), (_) => _sweepActivity());
    }
    notifyListeners();
  }

  void _sweepActivity() {
    final now = DateTime.now();
    var changed = false;
    _activity.removeWhere((_, byUser) {
      final before = byUser.length;
      byUser.removeWhere((_, a) => a.until.isBefore(now));
      if (byUser.length != before) changed = true;
      return byUser.isEmpty;
    });
    if (_activity.isEmpty) {
      _activitySweep?.cancel();
      _activitySweep = null;
    }
    if (changed) notifyListeners();
  }

  /// Un message est arrivé de [from] : il a fini d'écrire.
  void _clearPeerActivity(String convId, String from) {
    final byUser = _activity[convId];
    if (byUser == null || byUser.remove(from) == null) return;
    if (byUser.isEmpty) _activity.remove(convId);
  }

  /// Texte à montrer à la place du dernier message et sous le nom : « écrit… », « Awa enregistre un vocal… »,
  /// « Awa et Bob écrivent… ». null si personne n'écrit.
  String? activityLabel(Conversation c) {
    final byUser = _activity[c.id];
    if (byUser == null || byUser.isEmpty) return null;
    final now = DateTime.now();
    final live = byUser.entries.where((e) => e.value.until.isAfter(now)).toList();
    if (live.isEmpty) return null;
    final recording = live.where((e) => e.value.what == PeerActivity.recording).toList();
    // L'enregistrement d'un vocal passe avant l'écriture, comme sur WhatsApp.
    final who = recording.isNotEmpty ? recording : live;
    final rec = recording.isNotEmpty;
    if (!c.isGroup) return rec ? 'enregistre un vocal…' : 'écrit…';
    String nameOf(String id) {
      final m = c.members.where((m) => m.id == id).firstOrNull;
      return m == null ? 'Quelqu’un' : m.name.split(' ').first;
    }
    if (who.length == 1) return '${nameOf(who.first.key)} ${rec ? 'enregistre un vocal…' : 'écrit…'}';
    if (who.length == 2) {
      return '${nameOf(who[0].key)} et ${nameOf(who[1].key)} ${rec ? 'enregistrent un vocal…' : 'écrivent…'}';
    }
    return '${who.length} personnes ${rec ? 'enregistrent un vocal…' : 'écrivent…'}';
  }

  // ---------- appels : signalisation chiffrée de bout en bout ----------
  Future<void> _sendSignal(String peerId, Map<String, dynamic> payload) async {
    final env = await encryptMessage(identity!, myId!, 'call', [await peer(peerId)], payload);
    // « ring » (en clair, sans contenu) : le serveur peut réveiller le téléphone de l'autre si son appli est fermée.
    // « end » : l'appelant raccroche ; si l'autre n'avait pas encore reçu l'appel, le serveur lui signale un appel manqué.
    final kind = payload['kind'];
    final frame = jsonEncode({
      'type': 'signal',
      'to': peerId,
      'data': env,
      'ring': kind == 'invite' || kind == 'g-invite',
      if (kind == 'hangup' || kind == 'g-leave') 'end': true,
    });
    final ws = _ws;
    if (ws == null || status != ConnectionStatus.online) {
      // Pas connecté à cet instant : l'invitation sera renvoyée dès la reconnexion (voir _connect).
      if (kind != 'invite') _pendingSignals.add(frame);
      _reconnectNow();
      return;
    }
    ws.sink.add(frame);
    if (payload['kind'] == 'invite') {
      // Sans nouvelle du serveur après 5 s, notre propre connexion est peut-être morte : on la vérifie.
      Timer(const Duration(seconds: 5), () {
        if (calls.phase == CallPhase.outgoing && !calls.serverAnswered) _checkAlive();
      });
    }
  }

  final List<String> _pendingSignals = [];

  /// Réseau perdu en plein appel : la connexion au serveur, qui sert à rétablir l'appel, est sans doute morte aussi.
  void _onCallConnectionLost() {
    if (status == ConnectionStatus.online) {
      _checkAlive();
    } else if (status == ConnectionStatus.offline) {
      _reconnectNow();
    }
  }

  /// L'appli confirme au serveur (et à l'appelant) que l'appel est bien arrivé et sonne.
  void _confirmRinging(String fromId) {
    try {
      _ws?.sink.add(jsonEncode({'type': 'ringing', 'to': fromId}));
    } catch (_) {}
  }

  Future<void> _onSignal(String from, Map<String, dynamic> env) async {
    try {
      if (env['conv'] != 'call' || env['sender'] != from) return;
      final sender = await peer(from);
      final content = await decryptMessage(identity!, myId!, env, sender);
      if (GroupCallController.handles(content)) {
        await groupCalls.onSignal(from, sender.name, content, otherCallActive: calls.active);
      } else if (groupCalls.active && content['kind'] == 'invite') {
        // Déjà dans un appel de groupe : l'appelant entend « déjà en appel ».
        await _sendSignal(from, {'kind': 'reject', 'callId': content['callId'], 'reason': 'busy'});
      } else {
        await calls.onSignal(from, sender.name, content);
      }
    } catch (e) {
      debugPrint('Signal d’appel ignoré : $e');
    }
  }

  Future<List<Map<String, dynamic>>> _iceServers() async {
    try {
      final r = await api!.get('/api/turn');
      // Ignore toute entrée turn: sans identifiants (configuration serveur incomplète).
      return (r['iceServers'] as List).cast<Map<String, dynamic>>().where((s) {
        final urls = s['urls'] is List ? (s['urls'] as List).cast<String>() : [s['urls'] as String];
        final needsAuth = urls.any((u) => u.startsWith('turn'));
        return !needsAuth || (s['username'] != null && s['credential'] != null);
      }).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> startCall(Conversation c, {required bool video}) {
    final other = c.members.firstWhere((m) => m.id != myId);
    return calls.startCall(peerId: other.id, peerName: other.name, video: video);
  }

  /// Appel audio ou vidéo avec tous les membres d'un groupe.
  Future<void> startGroupCall(Conversation c, {required bool video}) {
    // Tout le monde reçoit l'appel ; au-delà de GroupCallController.maxParticipants, l'appel est annoncé complet.
    if (calls.active) throw StateError('Un appel est déjà en cours');
    return groupCalls.start(convId: c.id, groupName: c.title(myId!), video: video);
  }

  Future<PeerKeys> peer(String userId) async {
    final cached = _peers[userId];
    if (cached != null) return cached;
    final p = PeerKeys.fromJson(await api!.get('/api/users/id/$userId'));
    _peers[userId] = p;
    return p;
  }

  Future<void> _receive(Map<String, dynamic> env, int serverTs) async {
    final sender = await peer(env['sender']);
    final content = await decryptMessage(identity!, myId!, env, sender);
    final convId = env['conv'] as String;
    if (content['type'] == 'edit' || content['type'] == 'delete') {
      await _applyControl(convId, sender.id, content);
      return;
    }
    if (!conversations.any((c) => c.id == convId)) await refreshConversations();
    _clearPeerActivity(convId, sender.id);
    await _append(
        ChatMessage(id: env['id'], convId: convId, senderId: sender.id, senderName: sender.name, ts: serverTs, content: content));
    // Photo reçue : on la télécharge tout de suite, elle sera prête à l'ouverture de la discussion.
    if (content['type'] == 'image' && content['blob'] != null) unawaited(fetchAttachment(content).then((_) {}, onError: (_) {}));
    final visible = inForeground && openConversation == convId;
    if (!visible && sender.id != myId) unread[convId] = (unread[convId] ?? 0) + 1;
    notifyListeners();
    if (!visible && sender.id != myId && content['type'] != 'system') {
      final c = conv(convId);
      final title = c == null ? sender.name : (c.isGroup ? (c.name ?? 'Groupe') : c.title(myId!));
      final preview = messages[convId]!.last.preview;
      await notifier.showMessage(convId: convId, title: title, body: c?.isGroup == true ? '${sender.name} : $preview' : preview);
    }
  }

  Future<void> _loadHistory(String convId) async {
    if (messages.containsKey(convId)) return;
    messages[convId] = (await store.loadHistory(convId)).map(ChatMessage.fromJson).toList();
  }

  Future<void> _append(ChatMessage m) async {
    await _loadHistory(m.convId);
    final list = messages[m.convId]!;
    if (list.any((x) => x.id == m.id)) return;
    list.add(m);
    await store.saveHistory(m.convId, list.map((x) => x.toJson()).toList());
  }

  // ---------- conversations et groupes ----------
  Future<void> refreshConversations() async {
    final list = await api!.get('/api/conversations') as List;
    conversations = list.map((j) => Conversation.fromJson(j)).toList();
    for (final c in conversations) {
      for (final m in c.members) {
        avatarVers[m.id] = m.avatarVer;
      }
    }
    for (final c in conversations) {
      await _loadHistory(c.id);
    }
    conversations.sort((a, b) => lastTs(b).compareTo(lastTs(a)));
    notifyListeners();
  }

  int lastTs(Conversation c) => messages[c.id]?.isNotEmpty == true ? messages[c.id]!.last.ts : 0;

  Conversation? conv(String id) => conversations.where((c) => c.id == id).firstOrNull;

  void markRead(String convId) {
    openConversation = convId;
    unread.remove(convId);
    notifier.clearConversation(convId);
    notifyListeners();
  }

  Future<Conversation> startDirect(String username) async {
    final c = Conversation.fromJson(await api!.post('/api/conversations', {'type': 'direct', 'peer': username.trim()}));
    await refreshConversations();
    return c;
  }

  Future<Conversation> createGroup(String name, List<String> members) async {
    final c = Conversation.fromJson(await api!.post('/api/conversations', {'type': 'group', 'name': name.trim(), 'members': members}));
    await refreshConversations();
    return c;
  }

  Future<Conversation> joinGroup(String code) async {
    final c = Conversation.fromJson(await api!.post('/api/conversations/join', {'code': code.trim()}));
    await refreshConversations();
    return c;
  }

  Future<void> addMember(String convId, String username) => addMembers(convId, usernames: [username]);

  /// Ajoute des membres à un groupe : par identifiant (contacts choisis dans la liste) ou par nom
  /// d'utilisateur / nom affiché / numéro de téléphone tapé.
  Future<void> addMembers(String convId, {List<String> userIds = const [], List<String> usernames = const []}) async {
    final ids = [...userIds];
    final names = <String>[];
    for (final raw in usernames.map((s) => s.trim()).where((s) => s.isNotEmpty)) {
      if (looksLikePhone(raw)) {
        final e164 = normalizePhone(raw);
        if (e164 == null) throw ApiException(400, 'Numéro de téléphone invalide : $raw');
        final found = await lookupPhones([e164]);
        if (found.isEmpty) throw ApiException(404, 'Aucun compte Axis Free avec le numéro $e164');
        ids.add(found.values.first['id'] as String);
      } else {
        names.add(raw);
      }
    }
    await api!.post('/api/conversations/$convId/members', {'userIds': ids, 'usernames': names});
    await refreshConversations();
  }

  /// Ligne d'information dans un groupe, comme WhatsApp : « Awa a ajouté Moussa », « Issa a rejoint le groupe »…
  /// Créée sur l'appareil à partir de l'événement du serveur (une seule fois grâce à son identifiant).
  Future<void> _addGroupEventLine(Map<String, dynamic> p) async {
    final convId = p['convId'] as String?;
    final eid = p['eid'] as String?;
    final c = convId == null ? null : conv(convId);
    if (c == null || !c.isGroup || eid == null) return;
    final text = groupEventText(p, myId);
    if (text == null) return;
    final actor = p['actor'] as String? ?? '';
    await _append(ChatMessage(
        id: 'sys-$eid', convId: c.id, senderId: actor, senderName: '', ts: (p['ts'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
        content: {'type': 'system', 'text': text, 'event': p['action']}));
    conversations.sort((a, b) => lastTs(b).compareTo(lastTs(a)));
    notifyListeners();
  }

  Future<void> removeMember(String convId, String userId) async {
    await api!.delete('/api/conversations/$convId/members/$userId');
    await refreshConversations();
  }

  Future<void> leaveGroup(String convId) async {
    await api!.post('/api/conversations/$convId/leave');
    await refreshConversations();
  }

  Future<void> resetInvite(String convId) async {
    await api!.post('/api/conversations/$convId/invite/reset');
    await refreshConversations();
  }

  // ---------- modifier, supprimer, transférer ----------
  /// Applique une modification ou suppression reçue : seul l'auteur du message peut le faire.
  Future<void> _applyControl(String convId, String authorId, Map<String, dynamic> c) async {
    await _loadHistory(convId);
    final list = messages[convId]!;
    final i = list.indexWhere((m) => m.id == c['target']);
    if (i < 0 || list[i].senderId != authorId || list[i].isDeleted) return;
    final m = list[i];
    if (c['type'] == 'edit') {
      if (m.type != 'text') return;
      m.content['text'] = c['text'];
      m.content['edited'] = c['ts'] ?? DateTime.now().millisecondsSinceEpoch;
    } else {
      list[i] = ChatMessage(id: m.id, convId: m.convId, senderId: m.senderId, senderName: m.senderName, ts: m.ts, content: {
        'type': 'deleted',
        'deletedAt': c['ts'] ?? DateTime.now().millisecondsSinceEpoch,
      });
    }
    // Les citations de ce message suivent le changement.
    for (final x in list) {
      final r = x.content['reply'];
      if (r is Map && r['id'] == m.id) r['preview'] = list[i].preview;
    }
    await store.saveHistory(convId, list.map((x) => x.toJson()).toList());
    notifyListeners();
  }

  Future<void> editMessage(ChatMessage m, String text) async {
    if (m.senderId != myId || m.type != 'text' || text.trim().isEmpty) return;
    final c = <String, dynamic>{'type': 'edit', 'target': m.id, 'text': text.trim()};
    await _send(m.convId, c, record: false);
    await _applyControl(m.convId, myId!, c);
  }

  Future<void> deleteForEveryone(List<ChatMessage> list) async {
    for (final m in list.where((m) => m.senderId == myId && !m.isDeleted)) {
      final c = <String, dynamic>{'type': 'delete', 'target': m.id};
      await _send(m.convId, c, record: false);
      await _applyControl(m.convId, myId!, c);
    }
  }

  Future<void> deleteForMe(String convId, Set<String> ids) async {
    await _loadHistory(convId);
    messages[convId]!.removeWhere((m) => ids.contains(m.id));
    await store.saveHistory(convId, messages[convId]!.map((x) => x.toJson()).toList());
    notifyListeners();
  }

  /// Transfère des messages (texte ou pièces jointes, sans les renvoyer au serveur) vers des discussions.
  Future<void> forward(List<ChatMessage> list, List<String> convIds) async {
    for (final convId in convIds) {
      for (final m in list.where((m) => !m.isDeleted && m.type != 'system')) {
        final c = Map<String, dynamic>.from(m.content)
          ..remove('reply')
          ..remove('edited')
          ..remove('ts')
          ..['forwarded'] = true;
        await _send(convId, c);
      }
    }
  }

  /// Citation jointe à une réponse.
  Map<String, dynamic> replyRef(ChatMessage m) => {
        'id': m.id,
        'sender': m.senderId,
        'name': m.senderId == myId ? 'Vous' : m.senderName,
        'preview': m.preview,
        'kind': m.type,
      };

  // ---------- envoi ----------
  Future<void> _send(String convId, Map<String, dynamic> content, {bool record = true}) async {
    final c = Conversation.fromJson(await api!.get('/api/conversations/$convId'));
    final recipients = <PeerKeys>[];
    for (final m in c.members.where((m) => m.id != myId)) {
      recipients.add(await peer(m.id));
    }
    content['ts'] = DateTime.now().millisecondsSinceEpoch;
    final env = await encryptMessage(identity!, myId!, convId, recipients, content);
    final dynamic r;
    try {
      r = await api!.post('/api/messages', {'envelope': env, if (!record) 'silent': true});
    } on ApiException catch (e) {
      if (e.status == 402) unawaited(refreshStorageStatus());
      rethrow;
    }
    if (!record) return;
    await _append(
        ChatMessage(id: env['id'], convId: convId, senderId: myId!, senderName: myName, ts: r['serverTs'], content: content));
    await refreshConversations();
  }

  Future<void> sendText(String convId, String text, {ChatMessage? replyTo}) =>
      _send(convId, {'type': 'text', 'text': text, if (replyTo != null) 'reply': replyRef(replyTo)});

  /// Message vocal : envoyé chiffré comme une pièce jointe audio, avec sa durée.
  Future<void> sendVoice(String convId, VoiceClip clip, {ChatMessage? replyTo}) => sendFile(convId, clip.name, clip.bytes,
      extra: {'voice': true, 'duration': clip.durationMs, 'mime': clip.mime, if (replyTo != null) 'reply': replyRef(replyTo)});

  static const _imageExt = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic'};

  Future<void> sendFile(String convId, String name, Uint8List bytes, {Map<String, dynamic>? extra, ChatMessage? replyTo}) async {
    if (replyTo != null) extra = {...?extra, 'reply': replyRef(replyTo)};
    if (extra?['voice'] != true && _imageExt.contains(name.split('.').last.toLowerCase())) {
      // Photo allégée (≤ 1600 px) + mini-aperçu flou glissé dans le message chiffré.
      final p = await prepareImageForSending(bytes, name);
      bytes = p.bytes;
      name = p.name;
      extra = {...?extra, if (p.width != null) 'w': p.width, if (p.height != null) 'h': p.height, if (p.thumb != null) 'thumb': p.thumb};
    }
    final enc = await encryptFile(bytes);
    final blobId = await api!.uploadBlob(enc.blob);
    final ext = name.split('.').last.toLowerCase();
    final type = extra?['voice'] == true
        ? 'audio'
        : _imageExt.contains(ext)
            ? 'image'
            : const {'mp4', 'mov', 'webm', 'mkv'}.contains(ext)
                ? 'video'
                : const {'m4a', 'aac', 'mp3', 'ogg', 'opus', 'wav'}.contains(ext)
                    ? 'audio'
                    : 'file';
    unawaited(_media.put(blobId, bytes));
    await _send(convId, {'type': type, 'name': name, 'size': bytes.length, 'blob': blobId, 'key': enc.key, 'nonce': enc.nonce, ...?extra});
    unawaited(refreshStorageStatus()); // alerte dès que l'espace approche de la limite
  }

  /// Pièce jointe déjà en mémoire (affichage immédiat, sans attente).
  Uint8List? cachedAttachment(Map<String, dynamic> content) => _media.peek(content['blob'] as String);

  /// Mémoire, puis disque, puis téléchargement + déchiffrement (hors du fil principal).
  Future<Uint8List> fetchAttachment(Map<String, dynamic> content) {
    final id = content['blob'] as String;
    final hit = _media.peek(id);
    if (hit != null) return SynchronousFuture(hit);
    return _downloads[id] ??= () async {
      try {
        final disk = await _media.get(id);
        if (disk != null) return disk;
        final data = await decryptFile(await api!.downloadBlob(id), content['key'], content['nonce']);
        unawaited(_media.put(id, data));
        return data;
      } finally {
        _downloads.remove(id);
      }
    }();
  }

  Future<String> safetyNumberWith(String userId) async {
    final p = await peer(userId);
    final mine = (await identity!.publicBundle())['identityKey']!;
    return safetyNumber(mine, p.identityKey);
  }

  // ---------- cycle de vie et notifications ----------
  void _onLifecycle(AppLifecycleState st) {
    inForeground = st == AppLifecycleState.resumed;
    if (inForeground) unawaited(_maybeAutoBackup());
    if (inForeground && openConversation != null) {
      unread.remove(openConversation);
      notifier.clearConversation(openConversation!);
      notifyListeners();
    }
    if (inForeground && hasAccount && status == ConnectionStatus.offline) _reconnectNow();
    if (inForeground && hasAccount && status == ConnectionStatus.online) _checkAlive();
  }

  /// Au retour dans l'appli, la connexion peut être morte sans qu'on le sache (téléphone gelé, réseau changé) :
  /// on la teste et on la rouvre si le serveur ne répond pas, pour recevoir tout de suite appels et messages.
  DateTime? _lastPong;
  void _checkAlive() {
    final ws = _ws;
    if (ws == null) return;
    final sentAt = DateTime.now();
    try {
      ws.sink.add(jsonEncode({'type': 'ping'}));
    } catch (_) {}
    // 10 s : en 4G chargée, la réponse met parfois plusieurs secondes ; n'importe quelle trame reçue
    // depuis la question prouve aussi que la connexion vit.
    Timer(const Duration(seconds: 10), () async {
      if (_ws != ws || (_lastPong != null && !_lastPong!.isBefore(sentAt)) || !_lastFrame.isBefore(sentAt)) return;
      await _disconnect();
      _reconnectNow();
    });
  }

  void _onNotificationTap(String payload) {
    if (payload.startsWith('conv:')) {
      tab.value = 0;
      onOpenConversation?.call(payload.substring(5));
    } else if (payload == 'call') {
      // Appel réveillé par Firebase : l'invitation attend sur le serveur, on la récupère tout de suite.
      if (hasAccount && status == ConnectionStatus.online) _checkAlive();
      if (hasAccount && status == ConnectionStatus.offline) _reconnectNow();
    } else if (payload == 'calls') {
      tab.value = 2;
    } else if (payload == 'owner' && ownerSecret != null) {
      onOpenOwner?.call();
    } else if (payload == 'storage') {
      onOpenStorage?.call();
    } else if (payload.startsWith('cotisation:')) {
      onOpenCotisation?.call(payload.substring(11));
    } else if (payload == 'cotisations') {
      onOpenCotisation?.call('');
    } else if (payload == 'lives') {
      tab.value = 1; // onglet Story : Lives en cours
    }
  }

  Future<void> _afterLogin() async {
    unawaited(Future.delayed(const Duration(seconds: 20), _maybeAutoBackup));
    // Mobile : on demande l'autorisation au démarrage. Web : il faut un bouton (onglet Outils).
    if (!kIsWeb) await notifier.requestPermission();
    if (backgroundService) await notifier.setBackgroundService(true);
    // Propriétaire déjà déverrouillé (version précédente) : on abonne cet appareil aux demandes d'achat.
    final s = ownerSecret;
    if (s != null) {
      unawaited(Future(() async {
        for (var i = 0; i < 10 && api?.token == null; i++) {
          await Future.delayed(const Duration(seconds: 2));
        }
        await _ownerAlerts(true, s);
      }));
    }
    await _registerPush();
  }

  // ---------- notifications de la version web (iPhone sur l'écran d'accueil, navigateurs) ----------
  /// « ios-install », « unsupported », « default », « granted » ou « denied ».
  String get webPushStatus => webPushState();
  bool get webPushOnIphone => webPushIsIos();

  Future<String?> _webPushKey() async {
    try {
      return (await api!.get('/api/push/web-key'))['publicKey'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Bouton « Activer les notifications » (geste de l'utilisateur, obligatoire sur iPhone).
  /// Renvoie null si c'est fait, sinon la raison à afficher.
  Future<String?> enableWebPush() async {
    final st = webPushState();
    if (st == 'ios-install') {
      return 'Sur iPhone, ajoute d’abord Axis Free à l’écran d’accueil : dans Safari, touche Partager puis « Sur l’écran d’accueil ». '
          'Ouvre ensuite Axis Free depuis cette icône et reviens ici.';
    }
    if (st == 'unsupported') return 'Ce navigateur ne permet pas les notifications quand Axis Free est fermée.';
    final key = await _webPushKey();
    if (key == null) return 'Serveur injoignable : réessaie dans un instant.';
    final sub = await webPushSubscribe(key);
    if (sub == null) {
      return webPushState() == 'denied'
          ? 'Notifications refusées. Sur iPhone : Réglages > Notifications > Axis Free > Autoriser. Ailleurs : réglages du navigateur.'
          : 'Notifications non activées.';
    }
    try {
      await api!.putJson('/api/me/push', {'token': sub, 'platform': 'web'});
    } catch (e) {
      return 'Inscription impossible : $e';
    }
    notifyListeners();
    return null;
  }

  /// À chaque connexion : l'abonnement déjà autorisé est redonné au serveur (il peut changer).
  Future<void> _refreshWebPush() async {
    if (webPushState() != 'granted') return;
    final key = await _webPushKey();
    if (key == null) return;
    final sub = await webPushCurrent(key);
    if (sub == null) return;
    try {
      await api!.putJson('/api/me/push', {'token': sub, 'platform': 'web'});
    } catch (_) {}
  }

  StreamSubscription<String>? _tokenSub;
  StreamSubscription<String>? _wakeSub;
  String? _pushToken;
  Future<void> _registerPush() async {
    final token = await Push.init();
    // Réveil reçu alors que l'appli tourne encore (réduite) : le serveur ne nous voyait plus connectés
    // (Android avait gelé l'appli). On rouvre tout de suite une connexion fraîche pour recevoir l'appel.
    _wakeSub ??= Push.wakeUps.listen((_) {
      // Ne jamais couper une connexion qui marche : elle peut être en train de recevoir l'appel.
      if (!hasAccount) return;
      if (status == ConnectionStatus.online) {
        _checkAlive();
      } else if (status == ConnectionStatus.offline) {
        _reconnectNow();
      }
    });
    if (token == null) return;
    Future<void> send(String t) async {
      _pushToken = t;
      for (var i = 0; i < 5 && api?.token == null; i++) {
        await Future.delayed(const Duration(seconds: 2)); // attend la connexion
      }
      try {
        await api?.putJson('/api/me/push', {'token': t, 'platform': 'android'});
      } catch (e) {
        debugPrint('Jeton Firebase non enregistré : $e');
      }
    }

    await send(token);
    _tokenSub ??= Push.tokenRefresh.listen(send);
  }

  Future<void> setBackgroundService(bool on) async {
    backgroundService = on;
    (await SharedPreferences.getInstance()).setBool('axis_bg_service', on);
    await notifier.setBackgroundService(on && hasAccount);
    notifyListeners();
  }

  void _onCallChange() {
    final p = callPhase;
    if (p == _lastPhase) return;
    if (p == CallPhase.incoming) {
      ringer.ring();
    } else if (p == CallPhase.outgoing) {
      ringer.ringback(speaker: groupCalls.active || calls.video);
    } else {
      ringer.stop();
    }
    if (p == CallPhase.incoming && !inForeground) {
      if (groupCalls.active) {
        notifier.showIncomingCall(callerName: '${groupCalls.initiatorName} · ${groupCalls.groupName}', video: groupCalls.video);
      } else {
        notifier.showIncomingCall(callerName: calls.peerName, video: calls.video);
      }
    } else if (_lastPhase == CallPhase.incoming) {
      notifier.cancelCall();
    }
    _lastPhase = p;
  }

  void _onCallFinished(CallLogEntry e) {
    callLog.insert(0, e);
    if (callLog.length > 200) callLog = callLog.sublist(0, 200);
    SharedPreferences.getInstance().then((p) => p.setString('axis_calls', jsonEncode([for (final c in callLog) c.toJson()])));
    if (e.missed && !inForeground) notifier.showMissedCall(e.peerName);
    notifyListeners();
  }

  /// L'appelant a raccroché avant que l'appel n'arrive sur ce téléphone : « Appel manqué » quand même.
  Future<void> _onMissedCall(Map<String, dynamic> payload) async {
    final from = payload['from'] as String;
    if (calls.phase != CallPhase.idle && calls.peerId == from) return; // l'appel est en train de sonner ici
    if (groupCalls.active && groupCalls.initiatorId == from) return;
    final name = (await peer(from)).name;
    final ts = (payload['ts'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
    callLog.insert(0, CallLogEntry(peerId: from, peerName: name, video: false, incoming: true, missed: true, ts: ts, durationSec: 0, outcome: 'Appel manqué'));
    if (callLog.length > 200) callLog = callLog.sublist(0, 200);
    (await SharedPreferences.getInstance()).setString('axis_calls', jsonEncode([for (final c in callLog) c.toJson()]));
    await notifier.showMissedCall(name);
    notifyListeners();
  }

  Future<void> clearCallLog() async {
    callLog = [];
    (await SharedPreferences.getInstance()).remove('axis_calls');
    notifyListeners();
  }

  /// Discussion 1:1 existante (ou nouvelle) avec un utilisateur, pour rappeler depuis le journal.
  Future<Conversation> directWith(String userId, String username) async {
    final existing = conversations.where((c) => !c.isGroup && c.members.any((m) => m.id == userId)).firstOrNull;
    return existing ?? await startDirect(username);
  }

  // ---------- abonnements entre profils (Suivis, Abonnés, J'aime) ----------
  /// Augmente quand quelqu'un s'abonne ou se désabonne : les écrans de profil se rechargent.
  int followVersion = 0;

  /// Profil public d'une personne avec ses compteurs (following, followers, likes) et isFollowing / followsMe.
  Future<Map<String, dynamic>> profile(String userId) async {
    final p = Map<String, dynamic>.from(await api!.get('/api/profiles/$userId'));
    avatarVers[userId] = p['avatarVer'] as int?;
    return p;
  }

  /// S'abonner (on = true) ou se désabonner ; renvoie le profil à jour.
  Future<Map<String, dynamic>> setFollowing(String userId, bool on) async {
    final r = on ? await api!.putJson('/api/follows/$userId', {}) : await api!.delete('/api/follows/$userId');
    followVersion++;
    notifyListeners();
    return Map<String, dynamic>.from(r);
  }

  /// Retire quelqu'un de mes abonnés.
  Future<void> removeFollower(String userId) async {
    await api!.delete('/api/followers/$userId');
    followVersion++;
    notifyListeners();
  }

  /// Abonnés (followers = true) ou abonnements d'une personne, les plus récents d'abord.
  Future<List<Map<String, dynamic>>> followList(String userId, {required bool followers}) async {
    final rows = await api!.get('/api/profiles/$userId/${followers ? 'followers' : 'following'}') as List;
    final out = [for (final r in rows) Map<String, dynamic>.from(r as Map)];
    for (final u in out) {
      avatarVers[u['id'] as String] = u['avatarVer'] as int?;
    }
    return out;
  }

  // ---------- photos de profil ----------
  /// Image de profil connue pour cet utilisateur ; la télécharge en arrière-plan si besoin.
  Uint8List? avatar(String userId) {
    final ver = avatarVers[userId];
    if (ver == null) return null;
    final cached = _avatarCache[userId];
    if (cached != null && cached.$1 == ver) return cached.$2;
    if (!_avatarLoading.contains(userId) && api != null) {
      _avatarLoading.add(userId);
      api!
          .getBytes('/api/users/id/$userId/avatar')
          .then((bytes) {
            _avatarCache[userId] = (ver, bytes);
            notifyListeners();
          })
          .catchError((_) {})
          .whenComplete(() => _avatarLoading.remove(userId));
    }
    return cached?.$2;
  }

  Future<void> setMyAvatar(Uint8List png) async {
    final r = await api!.putBytes('/api/me/avatar', png, 'image/png');
    final ver = r['avatarVer'] as int;
    avatarVers[myId!] = ver;
    _avatarCache[myId!] = (ver, png);
    notifyListeners();
  }

  Future<void> removeMyAvatar() async {
    await api!.delete('/api/me/avatar');
    avatarVers[myId!] = null;
    _avatarCache.remove(myId!);
    notifyListeners();
  }

  // ---------- statuts (24 h, chiffrés de bout en bout) ----------
  List<StatusItem> statuses = [];
  Timer? _statusTimer;

  void _scheduleStatusRefresh() {
    _statusTimer?.cancel();
    _statusTimer = Timer(const Duration(milliseconds: 400), () => unawaited(refreshStatuses()));
  }

  /// Mes statuts en ligne, du plus ancien au plus récent.
  List<StatusItem> get myStatuses => statuses.where((s) => s.ownerId == myId).toList();

  /// Statuts des contacts, regroupés par personne (le plus récent d'abord).
  List<(String ownerId, List<StatusItem> items)> get contactStatuses {
    final by = <String, List<StatusItem>>{};
    for (final s in statuses.where((s) => s.ownerId != myId)) {
      by.putIfAbsent(s.ownerId, () => []).add(s);
    }
    final out = [for (final e in by.entries) (e.key, e.value..sort((a, b) => a.createdAt.compareTo(b.createdAt)))];
    out.sort((a, b) => b.$2.last.createdAt.compareTo(a.$2.last.createdAt));
    return out;
  }

  /// Nom d'un contact (d'après les discussions), pour l'onglet Story.
  String nameOf(String userId) {
    if (userId == myId) return 'Ma story';
    for (final c in conversations) {
      for (final m in c.members) {
        if (m.id == userId) return m.business ?? m.name;
      }
    }
    return _peers[userId]?.name ?? 'Contact';
  }

  Future<void> refreshStatuses() async {
    if (api == null || identity == null) return;
    try {
      final list = await api!.get('/api/statuses') as List;
      final out = <StatusItem>[];
      for (final raw in list) {
        final j = Map<String, dynamic>.from(raw);
        try {
          final env = Map<String, dynamic>.from(j['envelope']);
          final sender = await peer(j['owner'] as String);
          final content = await decryptMessage(identity!, myId!, env, sender);
          out.add(StatusItem(
              id: j['id'],
              ownerId: j['owner'],
              createdAt: j['createdAt'],
              expiresAt: j['expiresAt'],
              seen: j['seen'] == true,
              views: (j['views'] as int?) ?? 0,
              reactions: (j['reactions'] as int?) ?? 0,
              comments: (j['comments'] as int?) ?? 0,
              myReaction: j['myReaction'] as String?,
              likes: (j['likes'] as int?) ?? (j['reactions'] as int?) ?? 0,
              saves: (j['saves'] as int?) ?? 0,
              shares: (j['shares'] as int?) ?? 0,
              saved: j['saved'] == true,
              content: content));
        } catch (e) {
          debugPrint('Statut ignoré : $e');
        }
      }
      statuses = out;
      notifyListeners();
    } catch (e) {
      debugPrint('Statuts indisponibles : $e');
    }
  }

  /// Destinataires d'un statut : moi et les personnes avec qui j'ai une discussion privée.
  Future<List<PeerKeys>> _statusAudience() async {
    final ids = <String>{myId!};
    for (final c in conversations.where((c) => !c.isGroup)) {
      for (final m in c.members) {
        ids.add(m.id);
      }
    }
    final out = <PeerKeys>[];
    for (final id in ids) {
      out.add(await peer(id));
    }
    return out;
  }

  Future<void> _postStatus(Map<String, dynamic> content, {String? blobId}) async {
    content['ts'] = DateTime.now().millisecondsSinceEpoch;
    final env = await encryptMessage(identity!, myId!, 'status', await _statusAudience(), content);
    try {
      await api!.post('/api/statuses', {'envelope': env, if (blobId != null) 'blob': blobId});
    } on ApiException catch (e) {
      if (e.status == 402) unawaited(refreshStorageStatus());
      rethrow;
    }
    await refreshStatuses();
  }

  /// Statut texte sur fond coloré.
  Future<void> postTextStatus(String text, int background) => _postStatus({'type': 'text', 'text': text.trim(), 'bg': background});

  /// Statut photo ou vidéo, chiffré sur l'appareil avant l'envoi.
  Future<void> postMediaStatus(String name, Uint8List bytes, {String caption = ''}) async {
    final ext = name.split('.').last.toLowerCase();
    final type = const {'mp4', 'mov', 'webm', 'mkv', '3gp'}.contains(ext) ? 'video' : 'image';
    final enc = await encryptFile(bytes);
    final blobId = await api!.uploadBlob(enc.blob);
    unawaited(_media.put(blobId, bytes));
    await _postStatus({
      'type': type,
      'name': name,
      'size': bytes.length,
      'blob': blobId,
      'key': enc.key,
      'nonce': enc.nonce,
      if (caption.trim().isNotEmpty) 'caption': caption.trim(),
    }, blobId: blobId);
    unawaited(refreshStorageStatus());
  }

  Future<void> markStatusSeen(StatusItem s) async {
    if (s.seen || s.ownerId == myId) return;
    s.seen = true;
    notifyListeners();
    try {
      await api!.post('/api/statuses/${s.id}/view');
    } catch (_) {}
  }

  /// Qui a vu mon statut (le plus récent d'abord).
  Future<List<Map<String, dynamic>>> statusViewers(String id) async =>
      [for (final v in await api!.get('/api/statuses/$id/views') as List) Map<String, dynamic>.from(v)];

  Future<void> deleteStatus(String id) async {
    await api!.delete('/api/statuses/$id');
    statuses.removeWhere((s) => s.id == id);
    notifyListeners();
    unawaited(refreshStorageStatus());
  }

  /// Story enregistrée ou partagée ([kind] : save ou share), comptée une fois par personne.
  Future<void> recordStatusAction(StatusItem s, String kind) async {
    if (kind == 'save') {
      if (s.saved) return;
      s.saved = true;
      s.saves++;
    } else {
      s.shares++;
    }
    notifyListeners();
    try {
      await api!.post('/api/statuses/${s.id}/actions', {'kind': kind});
    } catch (_) {}
  }

  /// Réagir à une story (❤️, 👍…) ; null pour retirer sa réaction.
  Future<void> reactToStatus(StatusItem s, String? emoji) async {
    final before = s.myReaction;
    final beforeLikes = s.likes;
    if (before == null && emoji != null) s.likes++;
    if (before != null && emoji == null) s.likes = max(0, s.likes - 1);
    s.myReaction = emoji;
    s.seen = true;
    notifyListeners();
    try {
      await api!.putJson('/api/statuses/${s.id}/reaction', {'emoji': emoji ?? ''});
    } catch (e) {
      s.myReaction = before;
      s.likes = beforeLikes;
      notifyListeners();
      rethrow;
    }
  }

  /// Commentaire chiffré pour l'auteur de la story (le serveur ne peut pas le lire).
  Future<void> commentOnStatus(StatusItem s, String text) async {
    final recipients = [await peer(s.ownerId), if (s.ownerId != myId) await peer(myId!)];
    final env = await encryptMessage(identity!, myId!, 'story-comment:${s.id}', recipients,
        {'type': 'text', 'text': text.trim(), 'ts': DateTime.now().millisecondsSinceEpoch});
    await api!.post('/api/statuses/${s.id}/comments', {'envelope': env});
  }

  /// Commentaires d'une story, déchiffrés : tous pour l'auteur, les miens pour les autres.
  Future<List<({String authorId, String name, String text, int at})>> statusComments(String id) async {
    final out = <({String authorId, String name, String text, int at})>[];
    for (final raw in await api!.get('/api/statuses/$id/comments') as List) {
      final j = Map<String, dynamic>.from(raw);
      try {
        final sender = await peer(j['author'] as String);
        final c = await decryptMessage(identity!, myId!, Map<String, dynamic>.from(j['envelope']), sender);
        out.add((authorId: sender.id, name: sender.id == myId ? 'Moi' : sender.name, text: c['text'] as String? ?? '', at: j['at'] as int));
      } catch (e) {
        debugPrint('Commentaire ignoré : $e');
      }
    }
    return out;
  }

  // ---------- publication programmée : messages et annonces envoyés automatiquement ----------
  // Tout est chiffré ici, au moment où l'on programme : le serveur garde les enveloppes chiffrées
  // et les libère à l'heure prévue, même si ce téléphone est éteint. Il ne peut rien lire.
  int scheduledVersion = 0;
  final Set<String> announceMutes = {}; // commerçants dont j'ai coupé les annonces

  Future<void> loadAnnounceMutes() async {
    try {
      final list = await api!.get('/api/announce/mutes') as List;
      announceMutes
        ..clear()
        ..addAll(list.cast<String>());
      notifyListeners();
    } catch (_) {}
  }

  /// Couper (ou réactiver) les annonces d'un commerçant : on ne les reçoit plus en message privé.
  Future<void> setAnnounceMute(String merchantId, bool muted) async {
    await api!.putJson('/api/announce/mutes/$merchantId', {'muted': muted});
    muted ? announceMutes.add(merchantId) : announceMutes.remove(merchantId);
    notifyListeners();
  }

  /// Aperçu chiffré pour moi seul (affiché dans la liste des envois programmés).
  Future<Map<String, dynamic>> _scheduleNote(Map<String, dynamic> note) async =>
      encryptMessage(identity!, myId!, 'scheduled', [await peer(myId!)], {...note, 'ts': DateTime.now().millisecondsSinceEpoch});

  Future<Map<String, dynamic>> _schedule(Map<String, dynamic> body) async {
    try {
      final r = Map<String, dynamic>.from(await api!.postLong('/api/scheduled', body));
      scheduledVersion++;
      notifyListeners();
      return r;
    } on ApiException catch (e) {
      if (e.status == 402) unawaited(refreshStorageStatus());
      rethrow;
    }
  }

  /// Message texte programmé dans une discussion (contact ou groupe).
  Future<void> scheduleText(String convId, String text, DateTime at) async {
    final c = Conversation.fromJson(await api!.get('/api/conversations/$convId'));
    // Chiffré aussi pour moi : à l'heure prévue, le message apparaît dans ma discussion.
    final recipients = <PeerKeys>[for (final m in c.members) await peer(m.id)];
    final env = await encryptMessage(identity!, myId!, convId, recipients,
        {'type': 'text', 'text': text, 'ts': DateTime.now().millisecondsSinceEpoch});
    await _schedule({
      'kind': 'message',
      'sendAt': at.millisecondsSinceEpoch,
      'messages': [env],
      'note': await _scheduleNote({'kind': 'message', 'conv': convId, 'title': c.title(myId!), 'text': text}),
    });
  }

  /// Annonce d'un commerçant : à l'heure choisie, les photos sont publiées en Story (si [toStory])
  /// et envoyées en message privé à chaque contact de [convIds] (discussions privées).
  Future<void> scheduleAnnouncement({
    required List<({String name, Uint8List bytes})> photos,
    required String text,
    required String price,
    required DateTime at,
    required bool toStory,
    required List<String> convIds,
    void Function(String step)? progress,
  }) async {
    final caption = [text.trim(), if (price.trim().isNotEmpty) 'Prix : ${price.trim()}'].where((s) => s.isNotEmpty).join('\n');
    final blobs = <String>[];
    // Photos allégées puis chiffrées. La Story a ses propres copies : elles s'effacent après 24 h,
    // alors que celles envoyées en message restent dans les discussions.
    final prepared = <PreparedImage>[];
    for (final p in photos) {
      prepared.add(await prepareImageForSending(p.bytes, p.name));
    }
    Future<Map<String, dynamic>> upload(PreparedImage p) async {
      final enc = await encryptFile(p.bytes);
      final id = await api!.uploadBlob(enc.blob);
      blobs.add(id);
      unawaited(_media.put(id, p.bytes));
      return {'type': 'image', 'name': p.name, 'size': p.bytes.length, 'blob': id, 'key': enc.key, 'nonce': enc.nonce,
        if (p.width != null) 'w': p.width, if (p.height != null) 'h': p.height, if (p.thumb != null) 'thumb': p.thumb};
    }

    final statuses = <Map<String, dynamic>>[];
    if (toStory) {
      final audience = await _statusAudience();
      for (var i = 0; i < prepared.length; i++) {
        progress?.call('Story : photo ${i + 1} sur ${prepared.length}');
        final c = await upload(prepared[i]);
        c.remove('thumb');
        if (caption.isNotEmpty) c['caption'] = caption;
        c['ts'] = DateTime.now().millisecondsSinceEpoch;
        statuses.add({'envelope': await encryptMessage(identity!, myId!, 'status', audience, c), 'blob': c['blob']});
      }
    }
    final messages = <Map<String, dynamic>>[];
    if (convIds.isNotEmpty) {
      final sent = <Map<String, dynamic>>[];
      for (var i = 0; i < prepared.length; i++) {
        progress?.call('Message : photo ${i + 1} sur ${prepared.length}');
        sent.add(await upload(prepared[i]));
      }
      final me = await peer(myId!);
      var n = 0;
      for (final convId in convIds) {
        progress?.call('Chiffrement pour chaque contact (${++n} sur ${convIds.length})');
        final other = conv(convId)?.other(myId!);
        if (other == null) continue;
        final recipients = [me, await peer(other.id)];
        for (var i = 0; i < sent.length; i++) {
          final last = i == sent.length - 1;
          final content = {
            ...sent[i],
            'announce': true,
            if (last) 'announceEnd': true,
            if (last && caption.isNotEmpty) 'caption': caption,
            'ts': DateTime.now().millisecondsSinceEpoch,
          };
          messages.add(await encryptMessage(identity!, myId!, convId, recipients, content));
        }
      }
    }
    progress?.call('Envoi au serveur');
    await _schedule({
      'kind': 'announce',
      'sendAt': at.millisecondsSinceEpoch,
      'statuses': statuses,
      'messages': messages,
      'blobs': blobs,
      'note': await _scheduleNote({
        'kind': 'announce',
        'text': text.trim(),
        'price': price.trim(),
        'photos': photos.length,
        'story': toStory,
        'contacts': convIds.length,
      }),
    });
    unawaited(refreshStorageStatus());
  }

  /// Mes envois programmés, avec leur aperçu déchiffré.
  Future<List<Map<String, dynamic>>> scheduledList() async {
    final out = <Map<String, dynamic>>[];
    final me = await peer(myId!);
    for (final raw in await api!.get('/api/scheduled') as List) {
      final j = Map<String, dynamic>.from(raw);
      Map<String, dynamic> note = const {};
      if (j['note'] != null) {
        try {
          note = await decryptMessage(identity!, myId!, Map<String, dynamic>.from(j['note']), me);
        } catch (_) {}
      }
      out.add({...j, 'note': note});
    }
    return out;
  }

  Future<void> cancelScheduled(String id) async {
    await api!.delete('/api/scheduled/$id');
    scheduledVersion++;
    notifyListeners();
    unawaited(refreshStorageStatus());
  }

  /// Limites des annonces (anti-spam) pour le jour [at].
  Future<Map<String, dynamic>> announceLimits(DateTime at) async =>
      Map<String, dynamic>.from(await api!.get('/api/announce/limits?at=${at.millisecondsSinceEpoch}'));

  // ---------- filtres des discussions : favoris et listes personnalisées (gardés sur cet appareil) ----------
  final Set<String> favorites = {};
  final Map<String, List<String>> chatLists = {}; // nom de la liste -> discussions

  String get _filtersKey => 'axis_chat_filters_${myId ?? ''}';

  Future<void> loadChatFilters() async {
    final prefs = await SharedPreferences.getInstance();
    favorites.clear();
    chatLists.clear();
    try {
      final j = jsonDecode(prefs.getString(_filtersKey) ?? '{}') as Map<String, dynamic>;
      favorites.addAll((j['favorites'] as List? ?? const []).cast<String>());
      for (final e in (j['lists'] as Map? ?? const {}).entries) {
        chatLists[e.key as String] = (e.value as List).cast<String>();
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _saveChatFilters() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_filtersKey, jsonEncode({'favorites': favorites.toList(), 'lists': chatLists}));
    notifyListeners();
  }

  Future<void> toggleFavorite(String convId) async {
    if (!favorites.remove(convId)) favorites.add(convId);
    await _saveChatFilters();
  }

  Future<void> saveChatList(String name, List<String> convIds, {String? previousName}) async {
    if (previousName != null) chatLists.remove(previousName);
    chatLists[name.trim()] = convIds;
    await _saveChatFilters();
  }

  Future<void> deleteChatList(String name) async {
    chatLists.remove(name);
    await _saveChatFilters();
  }

  void _reconnectNow() {
    _backoff = 1;
    _reconnect?.cancel();
    unawaited(_connect());
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }
}

/// Texte de la ligne d'information d'un groupe (membre ajouté, arrivé, parti, retiré, groupe créé).
String? groupEventText(Map<String, dynamic> p, String? myId) {
  final actor = p['actor'] as String?;
  final targets = [for (final t in (p['targets'] as List? ?? const [])) t as String];
  final names = Map<String, dynamic>.from(p['names'] as Map? ?? const {});
  String name(String? id) => '${names[id] ?? 'Quelqu’un'}';
  String list(List<String> ids) {
    final n = ids.map(name).toList();
    if (n.length <= 1) return n.join();
    return '${n.sublist(0, n.length - 1).join(', ')} et ${n.last}';
  }

  final me = actor != null && actor == myId;
  final others = targets.where((t) => t != myId).toList();
  final mine = targets.contains(myId);
  switch (p['action']) {
    case 'created':
      final g = p['groupName'] == null ? 'le groupe' : 'le groupe « ${p['groupName']} »';
      if (me) return 'Vous avez créé $g';
      return mine ? '${name(actor)} a créé $g et vous a ajouté' : '${name(actor)} a créé $g';
    case 'member_added':
      if (me) return others.isEmpty ? null : 'Vous avez ajouté ${list(others)}';
      if (mine) return others.isEmpty ? '${name(actor)} vous a ajouté' : '${name(actor)} vous a ajouté, ainsi que ${list(others)}';
      return '${name(actor)} a ajouté ${list(others)}';
    case 'member_joined':
      return me ? 'Vous avez rejoint le groupe avec le code d’invitation' : '${name(actor)} a rejoint le groupe avec le code d’invitation';
    case 'member_left':
      return me ? null : '${name(actor)} a quitté le groupe';
    case 'member_removed':
      if (mine) return null; // le groupe disparaît de ma liste
      return me ? 'Vous avez retiré ${list(others)}' : '${name(actor)} a retiré ${list(others)}';
  }
  return null;
}
