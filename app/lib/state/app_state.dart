import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../crypto/e2ee.dart';
import '../services/api.dart';
import '../services/storage.dart';
import 'call_controller.dart';

class Member {
  final String id;
  final String username;
  final String role;
  Member(this.id, this.username, this.role);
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
        members: [for (final m in j['members']) Member(m['id'], m['username'], m['role'])],
      );

  bool get isGroup => type == 'group';
  String title(String myId) => isGroup ? (name ?? 'Groupe') : members.firstWhere((m) => m.id != myId, orElse: () => members.first).username;
  bool isAdmin(String userId) => members.any((m) => m.id == userId && m.role == 'admin');
}

class ChatMessage {
  final String id;
  final String convId;
  final String senderId;
  final String senderName;
  final int ts;
  final Map<String, dynamic> content;
  ChatMessage({required this.id, required this.convId, required this.senderId, required this.senderName, required this.ts, required this.content});

  Map<String, dynamic> toJson() => {'id': id, 'conv': convId, 'sender': senderId, 'senderName': senderName, 'ts': ts, 'content': content};
  factory ChatMessage.fromJson(Map<String, dynamic> j) =>
      ChatMessage(id: j['id'], convId: j['conv'], senderId: j['sender'], senderName: j['senderName'] ?? '', ts: j['ts'], content: Map<String, dynamic>.from(j['content']));

  String get type => content['type'] as String? ?? 'text';
  String get preview => switch (type) {
        'text' => content['text'] as String? ?? '',
        'image' => '📷 Photo',
        'video' => '🎬 Vidéo',
        'audio' => '🎤 Message vocal',
        'system' => content['text'] as String? ?? '',
        _ => '📎 ${content['name'] ?? 'Document'}',
      };
}

enum ConnectionStatus { offline, connecting, online }

/// État global de l'application : compte, conversations, messages, connexion temps réel.
class AppState extends ChangeNotifier {
  final store = LocalStore();
  Api? api;
  Identity? identity;
  String? myId;
  String? myUsername;
  bool ready = false;
  ConnectionStatus status = ConnectionStatus.offline;

  List<Conversation> conversations = [];
  final Map<String, List<ChatMessage>> messages = {};
  final Map<String, int> unread = {};
  final Map<String, PeerKeys> _peers = {};
  final Map<String, Uint8List> _fileCache = {};
  String? openConversation;

  late final CallController calls = CallController(send: _sendSignal, iceServers: _iceServers);

  StreamSubscription? _wsSub;
  dynamic _ws;
  Timer? _reconnect;
  int _backoff = 1;

  bool get hasAccount => identity != null && myId != null;

  // ---------- démarrage et compte ----------
  Future<void> init() async {
    final acc = await store.loadAccount();
    if (acc != null) {
      api = Api(acc['server']);
      identity = await Identity.fromJson(Map<String, dynamic>.from(acc['identity']));
      myId = acc['userId'];
      myUsername = acc['username'];
      unawaited(_connect());
    }
    ready = true;
    notifyListeners();
  }

  Future<void> register({required String server, required String invite, required String username}) async {
    final a = Api(server);
    final id = await Identity.generate();
    final r = await a.post('/api/register', {'invite': invite.trim(), 'username': username.trim(), ...await id.publicBundle()});
    api = a;
    identity = id;
    myId = r['id'];
    myUsername = r['username'];
    await store.saveAccount({'server': a.baseUrl, 'identity': id.toJson(), 'userId': myId, 'username': myUsername});
    await _connect();
    notifyListeners();
  }

  Future<void> logoutAndWipe() async {
    await calls.hangup();
    try {
      await api?.post('/api/auth/logout');
    } catch (_) {}
    await _disconnect();
    await store.wipe();
    api = null;
    identity = null;
    myId = null;
    myUsername = null;
    conversations = [];
    messages.clear();
    unread.clear();
    notifyListeners();
  }

  Future<void> _login() async {
    final c = await api!.post('/api/auth/challenge', {'username': myUsername});
    final sig = await identity!.signLogin(c['nonce']);
    final r = await api!.post('/api/auth/login', {'username': myUsername, 'nonce': c['nonce'], 'signature': sig});
    api!.token = r['token'];
  }

  // ---------- temps réel ----------
  Future<void> _connect() async {
    _reconnect?.cancel();
    status = ConnectionStatus.connecting;
    notifyListeners();
    try {
      await _login();
      await refreshConversations();
      for (final c in conversations) {
        await _loadHistory(c.id);
      }
      final ws = api!.openSocket();
      _ws = ws;
      _wsSub = ws.stream.listen(_onFrame, onDone: _scheduleReconnect, onError: (_) => _scheduleReconnect());
      status = ConnectionStatus.online;
      _backoff = 1;
    } catch (e) {
      debugPrint('Connexion impossible : $e');
      _scheduleReconnect();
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

  Future<void> _disconnect() async {
    _reconnect?.cancel();
    await _wsSub?.cancel();
    await _ws?.sink.close();
    _ws = null;
    status = ConnectionStatus.offline;
  }

  Future<void> _onFrame(dynamic raw) async {
    final frame = jsonDecode(raw as String) as Map<String, dynamic>;
    if (frame['type'] == 'signal') return _onSignal(frame['from'] as String, Map<String, dynamic>.from(frame['data']));
    if (frame['type'] == 'signal-offline') return calls.onPeerOffline(frame['to'] as String);
    if (frame['type'] != 'event') return;
    final payload = frame['payload'] as Map<String, dynamic>;
    try {
      if (payload['kind'] == 'message') {
        await _receive(Map<String, dynamic>.from(payload['envelope']), payload['serverTs'] as int);
      } else if (payload['kind'] == 'conv') {
        await refreshConversations();
      }
    } catch (e) {
      debugPrint('Événement ignoré : $e');
    }
    _ws?.sink.add(jsonEncode({'type': 'ack', 'ids': [frame['qid']]}));
  }

  // ---------- appels : signalisation chiffrée de bout en bout ----------
  Future<void> _sendSignal(String peerId, Map<String, dynamic> payload) async {
    final env = await encryptMessage(identity!, myId!, 'call', [await peer(peerId)], payload);
    _ws?.sink.add(jsonEncode({'type': 'signal', 'to': peerId, 'data': env}));
  }

  Future<void> _onSignal(String from, Map<String, dynamic> env) async {
    try {
      if (env['conv'] != 'call' || env['sender'] != from) return;
      final sender = await peer(from);
      final content = await decryptMessage(identity!, myId!, env, sender);
      await calls.onSignal(from, sender.username, content);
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
    return calls.startCall(peerId: other.id, peerName: other.username, video: video);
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
    if (!conversations.any((c) => c.id == convId)) await refreshConversations();
    await _append(ChatMessage(id: env['id'], convId: convId, senderId: sender.id, senderName: sender.username, ts: serverTs, content: content));
    if (openConversation != convId) unread[convId] = (unread[convId] ?? 0) + 1;
    notifyListeners();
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

  Future<void> addMember(String convId, String username) async {
    await api!.post('/api/conversations/$convId/members', {'username': username.trim()});
    await refreshConversations();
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

  // ---------- envoi ----------
  Future<void> _send(String convId, Map<String, dynamic> content) async {
    final c = Conversation.fromJson(await api!.get('/api/conversations/$convId'));
    final recipients = <PeerKeys>[];
    for (final m in c.members.where((m) => m.id != myId)) {
      recipients.add(await peer(m.id));
    }
    content['ts'] = DateTime.now().millisecondsSinceEpoch;
    final env = await encryptMessage(identity!, myId!, convId, recipients, content);
    final r = await api!.post('/api/messages', {'envelope': env});
    await _append(ChatMessage(id: env['id'], convId: convId, senderId: myId!, senderName: myUsername!, ts: r['serverTs'], content: content));
    await refreshConversations();
  }

  Future<void> sendText(String convId, String text) => _send(convId, {'type': 'text', 'text': text});

  Future<void> sendFile(String convId, String name, Uint8List bytes) async {
    final enc = await encryptFile(bytes);
    final blobId = await api!.uploadBlob(enc.blob);
    final ext = name.split('.').last.toLowerCase();
    final type = const {'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic'}.contains(ext)
        ? 'image'
        : const {'mp4', 'mov', 'webm', 'mkv'}.contains(ext)
            ? 'video'
            : const {'m4a', 'aac', 'mp3', 'ogg', 'opus', 'wav'}.contains(ext)
                ? 'audio'
                : 'file';
    _fileCache[blobId] = bytes;
    await _send(convId, {'type': type, 'name': name, 'size': bytes.length, 'blob': blobId, 'key': enc.key, 'nonce': enc.nonce});
  }

  Future<Uint8List> fetchAttachment(Map<String, dynamic> content) async {
    final id = content['blob'] as String;
    final cached = _fileCache[id];
    if (cached != null) return cached;
    final data = await decryptFile(await api!.downloadBlob(id), content['key'], content['nonce']);
    _fileCache[id] = data;
    return data;
  }

  Future<String> safetyNumberWith(String userId) async {
    final p = await peer(userId);
    final mine = (await identity!.publicBundle())['identityKey']!;
    return safetyNumber(mine, p.identityKey);
  }
}
