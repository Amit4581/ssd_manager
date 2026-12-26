import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/strings.dart';
import '../models/file_item.dart';
import '../services/file_service.dart';
import '../services/storage_service.dart';
import '../services/usb_drive_service.dart';

/// Items cut/copied and waiting to be pasted.
class FileClipboard {
  const FileClipboard(this.paths, {required this.move});
  final List<String> paths;
  final bool move;
}

/// Global app state: settings, favourites, recents, clipboard, volumes,
/// category cache and which tab / folder is showing.
class AppState extends ChangeNotifier with WidgetsBindingObserver {
  late SharedPreferences _prefs;

  // settings
  bool showHidden = false;
  bool gridView = false;
  bool foldersFirst = true;
  bool useTrash = true;
  bool confirmDelete = true;
  SortBy sortBy = SortBy.name;
  bool sortAscending = true;

  List<String> favorites = [];
  List<String> recents = [];
  List<StorageVolume> volumes = [];
  FileClipboard? clipboard;

  // navigation between tabs
  int tabIndex = 0;
  String? browserPath;

  /// Folder the Files tab is showing right now (not a navigation request).
  String? currentFolder;

  /// Bumped after any change to the file system so open views refresh.
  int fsVersion = 0;

  Map<FileKind, List<FileItem>>? categories;
  bool scanning = false;

  List<String> get volumeRoots => volumes.map((v) => v.path).toList();
  String get primaryRoot => volumes.isNotEmpty ? volumes.first.path : '/storage/emulated/0';

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    showHidden = _prefs.getBool('showHidden') ?? false;
    usbTotal = _prefs.getInt('usbTotal');
    usbFree = _prefs.getInt('usbFree');
    gridView = _prefs.getBool('gridView') ?? false;
    foldersFirst = _prefs.getBool('foldersFirst') ?? true;
    useTrash = _prefs.getBool('useTrash') ?? true;
    confirmDelete = _prefs.getBool('confirmDelete') ?? true;
    sortBy = SortBy.values[(_prefs.getInt('sortBy') ?? 0).clamp(0, SortBy.values.length - 1)];
    sortAscending = _prefs.getBool('sortAscending') ?? true;
    recents = _prefs.getStringList('recents') ?? [];
    await refreshVolumes();
    _listenForDrives();
    WidgetsBinding.instance.addObserver(this);
    final stored = _prefs.getStringList('favorites');
    favorites = stored ?? _defaultFavorites();
    notifyListeners();
  }

  List<String> _defaultFavorites() {
    const names = ['Download', 'DCIM', 'Pictures', 'Documents', 'Music', 'Movies'];
    return [
      for (final n in names)
        if (Directory(p.join(primaryRoot, n)).existsSync()) p.join(primaryRoot, n),
    ];
  }

  /// Drives Android detected but could not mount (e.g. NTFS USB SSDs).
  List<StorageVolume> unavailableVolumes = [];

  /// USB storage devices seen by the USB host stack, mounted or not.
  List<Map<String, Object?>> usbDevices = [];

  /// True when a USB drive is attached that Android can't mount (NTFS),
  /// which the app opens with its own driver.
  bool get hasDirectUsbDrive =>
      unavailableVolumes.any((v) => v.unmountable) || (usbDevices.isNotEmpty && !volumes.any((v) => v.usb));

  /// Friendly name for that drive, e.g. "NVMESSD".
  String get directUsbName {
    for (final v in unavailableVolumes) {
      if (v.unmountable) return v.name;
    }
    return lastUsbLabel ?? (usbDevices.isNotEmpty ? usbDevices.first['product'] as String? : null) ?? 'USB drive';
  }

  /// Label of the drive the last time it was opened.
  String? lastUsbLabel;

  /// Size and free space of the USB drive, from the last time it was opened.
  int? usbTotal;
  int? usbFree;

  void setUsbSpace(int total, int? free) {
    if (total <= 0) return;
    usbTotal = total;
    usbFree = free;
    _prefs.setInt('usbTotal', total);
    if (free != null) _prefs.setInt('usbFree', free);
    notifyListeners();
  }

  String get language => Lang.code;

  void setLanguage(String code) {
    Lang.code = code;
    _prefs.setString('language', code);
    notifyListeners();
  }

  StreamSubscription<dynamic>? _storageSub;
  Timer? _volumeDebounce;

  Future<void> refreshVolumes() async {
    final all = await StorageService.volumes();
    final before = volumes.map((v) => v.path).toSet();
    volumes = all.where((v) => v.mounted && v.path.isNotEmpty).toList();
    unavailableVolumes = all.where((v) => !v.mounted).toList();
    usbDevices = await UsbDriveService.devices();
    // A drive appeared or disappeared: categories need a rescan.
    if (before.isNotEmpty && !_samePaths(before, volumes.map((v) => v.path).toSet())) {
      categories = null;
      fsVersion++;
    }
    notifyListeners();
  }

  static bool _samePaths(Set<String> a, Set<String> b) => a.length == b.length && a.containsAll(b);

  void _listenForDrives() {
    _storageSub ??= StorageService.changes.listen((_) {
      // Mount events arrive in bursts (checking → mounted); settle first.
      _volumeDebounce?.cancel();
      _volumeDebounce = Timer(const Duration(milliseconds: 700), refreshVolumes);
    }, onError: (_) {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refreshVolumes();
  }

  @override
  void dispose() {
    _storageSub?.cancel();
    _volumeDebounce?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // ---------------------------------------------------------------- settings

  void setShowHidden(bool v) {
    showHidden = v;
    _prefs.setBool('showHidden', v);
    _bump();
  }

  void setGridView(bool v) {
    gridView = v;
    _prefs.setBool('gridView', v);
    notifyListeners();
  }

  void setFoldersFirst(bool v) {
    foldersFirst = v;
    _prefs.setBool('foldersFirst', v);
    notifyListeners();
  }

  void setUseTrash(bool v) {
    useTrash = v;
    _prefs.setBool('useTrash', v);
    notifyListeners();
  }

  void setConfirmDelete(bool v) {
    confirmDelete = v;
    _prefs.setBool('confirmDelete', v);
    notifyListeners();
  }

  void setSort(SortBy by, bool ascending) {
    sortBy = by;
    sortAscending = ascending;
    _prefs.setInt('sortBy', by.index);
    _prefs.setBool('sortAscending', ascending);
    notifyListeners();
  }

  // ---------------------------------------------------------------- favourites / recents

  bool isFavorite(String path) => favorites.contains(path);

  void toggleFavorite(String path) {
    if (favorites.contains(path)) {
      favorites.remove(path);
    } else {
      favorites.add(path);
    }
    _prefs.setStringList('favorites', favorites);
    notifyListeners();
  }

  void addRecent(String path) {
    recents.remove(path);
    recents.insert(0, path);
    if (recents.length > 40) recents = recents.sublist(0, 40);
    _prefs.setStringList('recents', recents);
    notifyListeners();
  }

  void clearRecents() {
    recents = [];
    _prefs.setStringList('recents', recents);
    notifyListeners();
  }

  // ---------------------------------------------------------------- clipboard

  void setClipboard(List<String> paths, {required bool move}) {
    clipboard = FileClipboard(List.of(paths), move: move);
    notifyListeners();
  }

  void clearClipboard() {
    clipboard = null;
    notifyListeners();
  }

  // ---------------------------------------------------------------- navigation

  /// Incremented on every [openInBrowser] so repeated requests for the
  /// same folder still navigate.
  int browserRequest = 0;

  void openInBrowser(String path) {
    browserPath = path;
    browserRequest++;
    tabIndex = 1;
    notifyListeners();
  }

  void setTab(int i) {
    tabIndex = i;
    notifyListeners();
  }

  // ---------------------------------------------------------------- file-system change

  /// Call after any create/rename/delete/paste so views refresh and the
  /// category cache is rebuilt lazily.
  void fileSystemChanged({List<String> scanPaths = const []}) {
    categories = null;
    StorageService.scan(scanPaths);
    _bump();
    refreshVolumes();
  }

  void _bump() {
    fsVersion++;
    notifyListeners();
  }

  Future<void> scanCategories({bool force = false}) async {
    if (scanning || (categories != null && !force)) return;
    scanning = true;
    notifyListeners();
    try {
      categories = await FileService.scanCategories(volumeRoots);
    } finally {
      scanning = false;
      notifyListeners();
    }
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Access without subscribing to rebuilds.
  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
