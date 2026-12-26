import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class StorageVolume {
  const StorageVolume({
    required this.path,
    required this.name,
    required this.total,
    required this.free,
    required this.removable,
    this.usb = false,
    this.mounted = true,
    this.readOnly = false,
    this.state = 'mounted',
    this.uuid,
  });

  final String path;
  final String name;
  final int total;
  final int free;
  final bool removable;

  /// A USB / OTG drive (as opposed to an SD card).
  final bool usb;

  /// False when Android knows the drive but could not mount it.
  final bool mounted;
  final bool readOnly;

  /// Android's state string: mounted, unmountable, checking, unmounted ...
  final String state;
  final String? uuid;

  int get used => (total - free).clamp(0, total);
  double get usedFraction => total == 0 ? 0 : used / total;

  bool get unmountable => state == 'unmountable';
  bool get checking => state == 'checking';

  /// 16 hex digits is how Android shows an NTFS volume serial; exFAT/FAT
  /// show as XXXX-XXXX.
  bool get looksNtfs => uuid != null && RegExp(r'^[0-9A-Fa-f]{16}$').hasMatch(uuid!);
}

/// Storage volumes and media-scanner access via a small platform channel.
class StorageService {
  StorageService._();

  static const _channel = MethodChannel('ssd_manager/storage');
  static const _events = EventChannel('ssd_manager/storage_events');

  /// Emits whenever a drive is attached, mounted, ejected or removed.
  static Stream<dynamic> get changes => Platform.isAndroid ? _events.receiveBroadcastStream() : const Stream.empty();

  /// All volumes Android knows about, including drives it could not mount.
  static Future<List<StorageVolume>> volumes() async {
    if (Platform.isAndroid) {
      try {
        final list = await _channel.invokeListMethod<Map<dynamic, dynamic>>('getVolumes');
        if (list != null && list.isNotEmpty) {
          return [
            for (final m in list)
              StorageVolume(
                path: m['path'] as String? ?? '',
                name: m['name'] as String? ?? 'Storage',
                total: (m['total'] as num? ?? 0).toInt(),
                free: (m['free'] as num? ?? 0).toInt(),
                removable: m['removable'] as bool? ?? false,
                usb: m['usb'] as bool? ?? false,
                mounted: m['mounted'] as bool? ?? true,
                readOnly: m['readOnly'] as bool? ?? false,
                state: m['state'] as String? ?? 'mounted',
                uuid: m['uuid'] as String?,
              ),
          ];
        }
      } on PlatformException {
        // fall through
      } on MissingPluginException {
        // fall through
      }
      return const [
        StorageVolume(path: '/storage/emulated/0', name: 'Internal storage', total: 0, free: 0, removable: false),
      ];
    }
    // Desktop / other: use the user's home folder so the app is still usable.
    final home =
        Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        (await getApplicationDocumentsDirectory()).path;
    return [StorageVolume(path: home, name: 'Home', total: 0, free: 0, removable: false)];
  }

  /// Tells Android's media store about new/changed/deleted files so they
  /// show up in galleries and music apps.
  static Future<void> scan(List<String> paths) async {
    if (!Platform.isAndroid || paths.isEmpty) return;
    try {
      await _channel.invokeMethod('scanFiles', {'paths': paths});
    } catch (_) {}
  }
}
