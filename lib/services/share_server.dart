import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

import 'file_service.dart';
import 'smb_service.dart' show LanScanner;
import 'web_ui.dart';

/// A small web server that lets a computer on the same Wi-Fi browse,
/// download and upload this phone's files from a web browser.
///
/// Access needs a 4-digit PIN shown on the phone. Nothing can be deleted
/// from the browser.
class ShareServer {
  ShareServer._();
  static final ShareServer instance = ShareServer._();

  HttpServer? _server;
  final Set<String> _sessions = {};
  List<({String name, String path})> _roots = [];
  void Function(List<String> changed)? onFilesChanged;

  final ValueNotifier<bool> running = ValueNotifier(false);
  final ValueNotifier<int> requests = ValueNotifier(0);
  String pin = '';
  String? url;
  bool allowUploads = true;

  Future<void> start(List<({String name, String path})> roots, {int port = 8080}) async {
    if (_server != null) return;
    _roots = roots;
    final ip = await LanScanner.wifiAddress();
    if (ip == null) {
      throw const SocketException('Connect the phone to Wi-Fi first');
    }
    HttpServer? server;
    for (var p = port; p < port + 10 && server == null; p++) {
      try {
        server = await HttpServer.bind(InternetAddress.anyIPv4, p);
      } on SocketException {
        // Port busy: try the next one.
      }
    }
    if (server == null) throw const SocketException('No free port to share on');
    _server = server;
    pin = (Random.secure().nextInt(9000) + 1000).toString();
    _sessions.clear();
    url = 'http://$ip:${server.port}';
    running.value = true;
    server.listen(_handle, onError: (_) {});
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
    _sessions.clear();
    url = null;
    running.value = false;
  }

  // ---------------------------------------------------------------- helpers

  bool _authorised(HttpRequest r) {
    final c = r.cookies.where((c) => c.name == 'ssd').firstOrNull;
    return c != null && _sessions.contains(c.value);
  }

  /// Resolves a client path to a real path inside one of the shared roots,
  /// or null when it points elsewhere.
  String? _safe(String? path) {
    if (path == null || path.isEmpty) return null;
    final norm = p.normalize(path);
    for (final r in _roots) {
      if (norm == r.path || p.isWithin(r.path, norm)) return norm;
    }
    return null;
  }

  Future<void> _json(HttpRequest r, Object body, {int status = 200}) async {
    r.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..headers.set('Cache-Control', 'no-store')
      ..write(jsonEncode(body));
    await r.response.close();
  }

  Future<void> _error(HttpRequest r, int status, String message) => _json(r, {'error': message}, status: status);

  // ---------------------------------------------------------------- routing

  Future<void> _handle(HttpRequest r) async {
    requests.value++;
    try {
      final path = r.uri.path;
      if (path == '/' && r.method == 'GET') {
        r.response
          ..headers.contentType = ContentType.html
          ..headers.set('Cache-Control', 'no-store')
          ..write(shareWebPage);
        await r.response.close();
        return;
      }
      if (path == '/api/login' && r.method == 'POST') {
        final body = await utf8.decoder.bind(r).join();
        final given = (jsonDecode(body) as Map)['pin']?.toString() ?? '';
        if (given != pin) {
          await Future<void>.delayed(const Duration(milliseconds: 800));
          return await _error(r, 401, 'Wrong PIN');
        }
        final token = base64Url.encode(List.generate(24, (_) => Random.secure().nextInt(256)));
        _sessions.add(token);
        r.response.cookies.add(
          Cookie('ssd', token)
            ..httpOnly = true
            ..path = '/',
        );
        return await _json(r, {'ok': true});
      }
      if (!_authorised(r)) return await _error(r, 401, 'Enter the PIN shown on the phone');

      switch ((r.method, path)) {
        case ('GET', '/api/roots'):
          return await _json(r, {
            'roots': [
              for (final x in _roots) {'name': x.name, 'path': x.path},
            ],
            'uploads': allowUploads,
          });
        case ('GET', '/api/list'):
          return await _list(r);
        case ('GET', '/dl'):
          return await _download(r);
        case ('POST', '/api/upload'):
          return await _upload(r);
        case ('POST', '/api/mkdir'):
          return await _mkdir(r);
      }
      return await _error(r, 404, 'Not found');
    } catch (e) {
      try {
        await _error(r, 500, e.toString());
      } catch (_) {}
    }
  }

  Future<void> _list(HttpRequest r) async {
    final dir = _safe(r.uri.queryParameters['path']);
    if (dir == null || !Directory(dir).existsSync()) return _error(r, 404, 'Folder not found');
    final items = <Map<String, Object?>>[];
    await for (final e in Directory(dir).list(followLinks: false)) {
      final name = p.basename(e.path);
      if (name.startsWith('.')) continue;
      try {
        final st = e.statSync();
        items.add({
          'name': name,
          'path': e.path,
          'dir': st.type == FileSystemEntityType.directory,
          'size': st.size,
          'mtime': st.modified.millisecondsSinceEpoch,
        });
      } catch (_) {}
    }
    items.sort((a, b) {
      if (a['dir'] != b['dir']) return a['dir'] == true ? -1 : 1;
      return (a['name'] as String).toLowerCase().compareTo((b['name'] as String).toLowerCase());
    });
    return _json(r, {'path': dir, 'items': items});
  }

  Future<void> _download(HttpRequest r) async {
    final path = _safe(r.uri.queryParameters['path']);
    if (path == null || !File(path).existsSync()) return _error(r, 404, 'File not found');
    final file = File(path);
    final size = await file.length();
    final res = r.response;
    final inline = r.uri.queryParameters['view'] == '1';
    final name = p.basename(path);
    res.headers
      ..contentType = ContentType.parse(lookupMimeType(path) ?? 'application/octet-stream')
      ..set('Accept-Ranges', 'bytes')
      ..set(
        'Content-Disposition',
        '${inline ? 'inline' : 'attachment'}; filename*=UTF-8\'\'${Uri.encodeComponent(name)}',
      );
    var start = 0;
    var end = size - 1;
    final range = r.headers.value('range');
    final m = range == null ? null : RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
    if (m != null && size > 0) {
      if (m.group(1)!.isNotEmpty) start = int.parse(m.group(1)!);
      if (m.group(2)!.isNotEmpty) end = min(int.parse(m.group(2)!), size - 1);
      if (m.group(1)!.isEmpty && m.group(2)!.isNotEmpty) {
        start = max(0, size - int.parse(m.group(2)!));
        end = size - 1;
      }
      if (start > end) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set('Content-Range', 'bytes */$size');
        return res.close();
      }
      res.statusCode = HttpStatus.partialContent;
      res.headers.set('Content-Range', 'bytes $start-$end/$size');
    }
    res.contentLength = size == 0 ? 0 : end - start + 1;
    if (size > 0) await res.addStream(file.openRead(start, end + 1));
    await res.close();
  }

  Future<void> _upload(HttpRequest r) async {
    if (!allowUploads) return _error(r, 403, 'Uploads are turned off on the phone');
    final dir = _safe(r.uri.queryParameters['dir']);
    final rawName = r.headers.value('x-file-name');
    if (dir == null || rawName == null) return _error(r, 400, 'Bad upload');
    final name = p.basename(Uri.decodeComponent(rawName));
    final invalid = FileService.validateName(name);
    if (invalid.isNotEmpty) return _error(r, 400, invalid);
    final target = File(p.join(dir, name)).existsSync() ? FileService.uniquePath(dir, name) : p.join(dir, name);
    final part = File('$target.part');
    final sink = part.openWrite();
    try {
      await sink.addStream(r);
      await sink.close();
      await part.rename(target);
    } catch (e) {
      await sink.close();
      if (part.existsSync()) part.deleteSync();
      rethrow;
    }
    onFilesChanged?.call([target]);
    return _json(r, {'ok': true, 'name': p.basename(target)});
  }

  Future<void> _mkdir(HttpRequest r) async {
    if (!allowUploads) return _error(r, 403, 'Changes are turned off on the phone');
    final dir = _safe(r.uri.queryParameters['dir']);
    final name = r.uri.queryParameters['name']?.trim() ?? '';
    if (dir == null) return _error(r, 400, 'Bad folder');
    final invalid = FileService.validateName(name);
    if (invalid.isNotEmpty) return _error(r, 400, invalid);
    final d = Directory(p.join(dir, name));
    if (d.existsSync()) return _error(r, 409, 'A folder with that name already exists');
    await d.create();
    onFilesChanged?.call([d.path]);
    return _json(r, {'ok': true});
  }
}
