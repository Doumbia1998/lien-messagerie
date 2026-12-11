import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

class ApiException implements Exception {
  final int status;
  final String message;
  ApiException(this.status, this.message);
  @override
  String toString() => message;
}

/// Accès HTTP + WebSocket au serveur auto-hébergé.
class Api {
  final String baseUrl;
  String? token;
  Api(String baseUrl) : baseUrl = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  Map<String, String> get _headers => {
        'content-type': 'application/json',
        if (token != null) 'authorization': 'Bearer $token',
      };

  Future<dynamic> _handle(http.Response r) async {
    final body = r.body.isEmpty ? null : jsonDecode(utf8.decode(r.bodyBytes));
    if (r.statusCode >= 400) {
      throw ApiException(r.statusCode, (body is Map ? body['error'] : null) ?? 'Erreur ${r.statusCode}');
    }
    return body;
  }

  /// Délai maximum d'une petite requête (texte) : sans lui, une requête bloquée en 4G (réseau coupé sans
  /// erreur) gelait la reconnexion, et le point de connexion restait orange.
  static const jsonTimeout = Duration(seconds: 25);

  Future<dynamic> get(String path) async =>
      _handle(await http.get(Uri.parse('$baseUrl$path'), headers: _headers).timeout(jsonTimeout));

  Future<dynamic> post(String path, [Object? body]) async =>
      _handle(await http.post(Uri.parse('$baseUrl$path'), headers: _headers, body: jsonEncode(body ?? {})).timeout(jsonTimeout));

  /// Gros envoi JSON (annonce programmée chiffrée pour beaucoup de contacts) : plus de temps en réseau lent.
  Future<dynamic> postLong(String path, Object body) async => _handle(await http
      .post(Uri.parse('$baseUrl$path'), headers: _headers, body: jsonEncode(body))
      .timeout(const Duration(minutes: 3)));

  Future<dynamic> putJson(String path, Object body) async =>
      _handle(await http.put(Uri.parse('$baseUrl$path'), headers: _headers, body: jsonEncode(body)).timeout(jsonTimeout));

  Future<dynamic> delete(String path) async => _handle(await http
      .delete(Uri.parse('$baseUrl$path'), headers: {if (token != null) 'authorization': 'Bearer $token'}).timeout(jsonTimeout));

  /// Requête du propriétaire du serveur, authentifiée par son secret (AXIS_ADMIN_TOKEN).
  Future<dynamic> owner(String method, String path, String secret, [Object? body]) async {
    final req = http.Request(method, Uri.parse('$baseUrl$path'))..headers['authorization'] = 'Bearer $secret';
    if (body != null) {
      req.headers['content-type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    return _handle(await http.Response.fromStream(await req.send()));
  }

  /// Fichier réservé au propriétaire (ex. photo d'un produit à vérifier).
  Future<Uint8List> ownerBytes(String path, String secret) async {
    final r = await http.get(Uri.parse('$baseUrl$path'), headers: {'authorization': 'Bearer $secret'});
    if (r.statusCode >= 400) throw ApiException(r.statusCode, 'Indisponible');
    return r.bodyBytes;
  }

  Future<Uint8List> getBytes(String path) async {
    final r = await http.get(Uri.parse('$baseUrl$path'), headers: {'authorization': 'Bearer $token'});
    if (r.statusCode >= 400) throw ApiException(r.statusCode, 'Indisponible');
    return r.bodyBytes;
  }

  /// Envoi d'un fichier (ex. PDF d'un cours) : plus de temps en réseau lent.
  Future<dynamic> postBytes(String path, Uint8List data, String contentType) async => _handle(await http
      .post(Uri.parse('$baseUrl$path'), headers: {'content-type': contentType, 'authorization': 'Bearer $token'}, body: data)
      .timeout(const Duration(minutes: 5)));

  Future<dynamic> putBytes(String path, Uint8List data, String contentType) async =>
      _handle(await http.put(Uri.parse('$baseUrl$path'), headers: {'content-type': contentType, 'authorization': 'Bearer $token'}, body: data));

  /// [imported] : média importé de WhatsApp, compté dans l'espace de stockage de l'utilisateur.
  Future<String> uploadBlob(Uint8List data, {bool imported = false}) async {
    final r = await http.post(Uri.parse('$baseUrl/api/blobs'),
        headers: {
          'content-type': 'application/octet-stream',
          'authorization': 'Bearer $token',
          if (imported) 'x-axis-purpose': 'import',
        },
        body: data);
    return (await _handle(r))['id'] as String;
  }

  Future<Uint8List> downloadBlob(String id) async {
    final r = await http.get(Uri.parse('$baseUrl/api/blobs/$id'), headers: {'authorization': 'Bearer $token'});
    if (r.statusCode >= 400) throw ApiException(r.statusCode, 'Fichier indisponible');
    return r.bodyBytes;
  }

  WebSocketChannel openSocket() {
    final ws = baseUrl.replaceFirst(RegExp(r'^http'), 'ws');
    return WebSocketChannel.connect(Uri.parse('$ws/api/ws?token=${Uri.encodeQueryComponent(token ?? '')}'));
  }
}
