import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_smb2/dart_smb2.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'file_service.dart';

/// A saved network location (a Windows PC, NAS or Samba server).
class SmbConnection {
  SmbConnection({
    required this.id,
    required this.label,
    required this.host,
    this.share = '',
    this.user = '',
    this.domain = '',
  });

  final String id;
  final String label;
  final String host;

  /// Empty means "show the list of shares on the host first".
  final String share;
  final String user;
  final String domain;

  bool get guest => user.isEmpty;

  String get address => share.isEmpty ? '\\\\$host' : '\\\\$host\\$share';

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'host': host,
    'share': share,
    'user': user,
    'domain': domain,
  };

  factory SmbConnection.fromJson(Map<String, Object?> j) => SmbConnection(
    id: j['id'] as String,
    label: j['label'] as String? ?? '',
    host: j['host'] as String,
    share: j['share'] as String? ?? '',
    user: j['user'] as String? ?? '',
    domain: j['domain'] as String? ?? '',
  );

  SmbConnection copyWith({String? share}) =>
      SmbConnection(id: id, label: label, host: host, share: share ?? this.share, user: user, domain: domain);
}

/// One entry in a remote folder. [path] is relative to the share root and
/// uses forward slashes; '' is the root.
class RemoteEntry {
  RemoteEntry({
    required this.path,
    required this.isDir,
    required this.size,
    required this.modified,
    this.hidden = false,
  });

  final String path;
  final bool isDir;
  final int size;
  final DateTime modified;
  final bool hidden;

  String get name => p.posix.basename(path);
}

/// Saved connections. Passwords are kept in the platform keystore, never in
/// shared preferences.
class SmbStore {
  SmbStore._();

  static const _key = 'smb_connections';
  static const _secure = FlutterSecureStorage();

  static Future<List<SmbConnection>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return [];
    try {
      final list = jsonDecode(raw) as List;
      return [for (final e in list) SmbConnection.fromJson((e as Map).cast<String, Object?>())];
    } catch (_) {
      return [];
    }
  }

  static Future<void> _saveAll(List<SmbConnection> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode([for (final c in list) c.toJson()]));
  }

  static Future<void> save(SmbConnection c, {String? password}) async {
    final list = await load();
    final i = list.indexWhere((e) => e.id == c.id);
    if (i >= 0) {
      list[i] = c;
    } else {
      list.add(c);
    }
    await _saveAll(list);
    if (password != null) {
      if (password.isEmpty) {
        await _secure.delete(key: 'smb_pw_${c.id}');
      } else {
        await _secure.write(key: 'smb_pw_${c.id}', value: password);
      }
    }
  }

  static Future<void> remove(String id) async {
    final list = await load()
      ..removeWhere((e) => e.id == id);
    await _saveAll(list);
    await _secure.delete(key: 'smb_pw_$id');
  }

  static Future<String?> password(String id) => _secure.read(key: 'smb_pw_$id');
}

/// Turns library errors into a sentence a person can act on.
String describeSmbError(Object e) {
  if (e is Smb2Exception) {
    if (e.isAuthError) return 'Wrong user name or password';
    if (e.isCancelled) return 'Cancelled';
    switch (e.type) {
      case Smb2ErrorType.timeout:
        return 'The computer did not answer. Check it is on the same Wi-Fi.';
      case Smb2ErrorType.connection:
        return 'Could not reach the computer. Check the address and that file sharing is on.';
      case Smb2ErrorType.notFound:
        return 'That share or folder does not exist';
      case Smb2ErrorType.accessDenied:
        return 'Access denied by the computer';
      case Smb2ErrorType.alreadyExists:
        return 'An item with that name already exists';
      case Smb2ErrorType.diskFull:
        return "The computer's disk is full";
      case Smb2ErrorType.inUse:
        return 'The file is open in another program';
      default:
        break;
    }
    return e.message;
  }
  if (e is OperationCancelled) return 'Cancelled';
  if (e is SocketException) return 'Network error: ${e.message}';
  return e.toString();
}

/// A live session with one host. Holds at most one share pool open.
class SmbSession {
  SmbSession(this.connection, this._password);

  final SmbConnection connection;
  final String? _password;
  Smb2Pool? _pool;
  String? _poolShare;

  static Future<SmbSession> open(SmbConnection c) async {
    final pw = c.guest ? null : await SmbStore.password(c.id);
    return SmbSession(c, pw);
  }

  String? get _user => connection.guest ? null : connection.user;
  String? get _domain => connection.domain.isEmpty ? null : connection.domain;

  Future<List<String>> listShares() async {
    final shares = await Smb2Pool.listSharesOn(
      host: connection.host,
      user: _user,
      password: _password,
      domain: _domain,
    );
    return [
      for (final s in shares)
        if (s.isDisk && !s.isHidden) s.name,
    ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  Future<Smb2Pool> _poolFor(String share) async {
    if (_pool != null && _poolShare == share) return _pool!;
    await _pool?.disconnect();
    _pool = null;
    final pool = await Smb2Pool.connect(
      host: connection.host,
      share: share,
      user: _user,
      password: _password,
      domain: _domain,
      connectTimeout: const Duration(seconds: 12),
    );
    _pool = pool;
    _poolShare = share;
    return pool;
  }

  Future<List<RemoteEntry>> list(String share, String dir) async {
    final pool = await _poolFor(share);
    final entries = await pool.listDirectory(dir);
    return [
      for (final e in entries)
        if (e.name != '.' && e.name != '..')
          RemoteEntry(
            path: dir.isEmpty ? e.name : '$dir/${e.name}',
            isDir: e.isDirectory,
            size: e.isDirectory ? 0 : e.size,
            modified: e.stat.modified,
            hidden: e.stat.isHidden || e.name.startsWith('.'),
          ),
    ];
  }

  Future<void> mkdir(String share, String path) async => (await _poolFor(share)).mkdir(path);

  Future<void> rename(String share, String from, String to) async => (await _poolFor(share)).rename(from, to);

  Future<void> delete(String share, RemoteEntry e) async {
    final pool = await _poolFor(share);
    if (e.isDir) {
      await pool.rmdir(e.path, recursive: true);
    } else {
      await pool.deleteFile(e.path);
    }
  }

  Future<bool> exists(String share, String path) async => (await _poolFor(share)).exists(path);

  /// Copies [entries] from the share into the local folder [destDir].
  /// Returns the local paths written.
  Future<List<String>> download(String share, List<RemoteEntry> entries, String destDir, OpProgress progress) async {
    final pool = await _poolFor(share);
    final token = Smb2CancelToken();
    final timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (progress.cancelled && !token.isCancelled) token.cancel();
    });
    try {
      // Expand folders into a flat list of files first, so progress is honest.
      final files = <(String remote, String local, int size)>[];
      final dirs = <String>[];
      Future<void> walk(RemoteEntry e, String localParent) async {
        progress.check();
        final local = p.join(localParent, e.name);
        if (e.isDir) {
          dirs.add(local);
          progress.label.value = 'Looking in ${e.name}…';
          for (final c in await list(share, e.path)) {
            await walk(c, local);
          }
        } else {
          files.add((e.path, local, e.size));
        }
      }

      final roots = <String>[];
      for (final e in entries) {
        final target = File(p.join(destDir, e.name)).existsSync() || Directory(p.join(destDir, e.name)).existsSync()
            ? FileService.uniquePath(destDir, e.name)
            : p.join(destDir, e.name);
        roots.add(target);
        if (e.isDir) {
          dirs.add(target);
          progress.label.value = 'Looking in ${e.name}…';
          for (final c in await list(share, e.path)) {
            await walk(c, target);
          }
        } else {
          files.add((e.path, target, e.size));
        }
      }
      for (final d in dirs) {
        await Directory(d).create(recursive: true);
      }
      final total = files.fold<int>(0, (a, f) => a + f.$3);
      var done = 0;
      for (final f in files) {
        progress.check();
        progress.label.value = p.basename(f.$2);
        final base = done;
        await pool.downloadToFile(
          f.$1,
          f.$2,
          cancelToken: token,
          onProgress: (received, _) {
            if (total > 0) progress.fraction.value = (base + received) / total;
          },
        );
        done += f.$3;
      }
      return roots;
    } on Smb2Exception catch (e) {
      if (e.isCancelled) throw OperationCancelled();
      rethrow;
    } finally {
      timer.cancel();
    }
  }

  /// Copies local files/folders [paths] into the remote folder [destDir].
  Future<void> upload(String share, List<String> paths, String destDir, OpProgress progress) async {
    final pool = await _poolFor(share);
    final token = Smb2CancelToken();
    final timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (progress.cancelled && !token.isCancelled) token.cancel();
    });
    String join(String a, String b) => a.isEmpty ? b : '$a/$b';
    try {
      final files = <(String local, String remote, int size)>[];
      final dirs = <String>[];
      for (final path in paths) {
        final name = p.basename(path);
        final remoteRoot = join(destDir, name);
        if (FileSystemEntity.isDirectorySync(path)) {
          dirs.add(remoteRoot);
          for (final e in Directory(path).listSync(recursive: true, followLinks: false)) {
            final rel = p.relative(e.path, from: path).replaceAll('\\', '/');
            final remote = join(remoteRoot, rel);
            if (e is Directory) {
              dirs.add(remote);
            } else if (e is File) {
              files.add((e.path, remote, e.lengthSync()));
            }
          }
        } else {
          files.add((path, remoteRoot, File(path).lengthSync()));
        }
      }
      for (final d in dirs) {
        progress.check();
        if (!await pool.exists(d)) await pool.mkdir(d, recursive: true);
      }
      final total = files.fold<int>(0, (a, f) => a + f.$3);
      var done = 0;
      for (final f in files) {
        progress.check();
        progress.label.value = p.basename(f.$1);
        final base = done;
        await pool.uploadFile(
          f.$1,
          f.$2,
          cancelToken: token,
          onProgress: (sent, _) {
            if (total > 0) progress.fraction.value = (base + sent) / total;
          },
        );
        done += f.$3;
      }
    } on Smb2Exception catch (e) {
      if (e.isCancelled) throw OperationCancelled();
      rethrow;
    } finally {
      timer.cancel();
    }
  }

  Future<void> close() async {
    await _pool?.disconnect();
    _pool = null;
  }
}

/// A computer on the local network that answers on the SMB port.
typedef FoundHost = ({String ip, String? name});

/// Finds machines on this phone's Wi-Fi subnet that accept SMB (TCP 445).
class LanScanner {
  LanScanner._();

  static Future<String?> wifiAddress() async {
    final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
    // Prefer Wi-Fi style interfaces, then anything private.
    for (final pref in ['wlan', 'eth', 'ap', '']) {
      for (final i in ifaces) {
        if (!i.name.startsWith(pref)) continue;
        for (final a in i.addresses) {
          if (_isPrivate(a.address)) return a.address;
        }
      }
    }
    return null;
  }

  static bool _isPrivate(String ip) =>
      ip.startsWith('192.168.') || ip.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);

  /// Probes every address in the /24 around the phone. [onFound] fires as
  /// hosts answer; the future completes when the sweep is over.
  static Future<List<FoundHost>> scan({void Function(FoundHost host)? onFound, bool Function()? cancelled}) async {
    final me = await wifiAddress();
    if (me == null) return [];
    final prefix = me.substring(0, me.lastIndexOf('.') + 1);
    final found = <FoundHost>[];
    final ips = [for (var i = 1; i < 255; i++) '$prefix$i']..remove(me);

    Future<void> probe(String ip) async {
      if (cancelled?.call() ?? false) return;
      try {
        final s = await Socket.connect(ip, 445, timeout: const Duration(milliseconds: 700));
        s.destroy();
        String? name;
        try {
          final r = await InternetAddress(ip).reverse().timeout(const Duration(seconds: 1));
          if (r.host != ip) name = r.host;
        } catch (_) {}
        final h = (ip: ip, name: name);
        found.add(h);
        onFound?.call(h);
      } catch (_) {}
    }

    // 32 probes at a time keeps the sweep around 6 seconds.
    for (var i = 0; i < ips.length; i += 32) {
      if (cancelled?.call() ?? false) break;
      await Future.wait(ips.skip(i).take(32).map(probe));
    }
    return found;
  }
}
