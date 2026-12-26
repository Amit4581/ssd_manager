import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/about_screen.dart';
import 'screens/browser_screen.dart';
import 'screens/home_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/network_screen.dart';
import 'state/app_state.dart';
import 'theme/clay_theme.dart';
import 'widgets/clay.dart';
import 'widgets/radial_menu.dart';
import 'l10n/strings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Lang.code = (await SharedPreferences.getInstance()).getString('language') ?? 'en';
  registerExtraLicenses();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: ClayColors.background,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );
  runApp(const SsdManagerApp());
}

class SsdManagerApp extends StatefulWidget {
  const SsdManagerApp({super.key});

  @override
  State<SsdManagerApp> createState() => _SsdManagerAppState();
}

class _SsdManagerAppState extends State<SsdManagerApp> {
  final AppState _state = AppState();

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: _state,
      child: MaterialApp(
        title: 'SSD Manager',
        debugShowCheckedModeBanner: false,
        theme: buildClayTheme(),
        builder: (context, child) => PointerTracker.wrap(child ?? const SizedBox()),
        home: const PermissionGate(),
      ),
    );
  }
}

/// Asks for "All files access" (Android 11+) or classic storage permission
/// before showing the app.
class PermissionGate extends StatefulWidget {
  const PermissionGate({super.key});

  @override
  State<PermissionGate> createState() => _PermissionGateState();
}

class _PermissionGateState extends State<PermissionGate> with WidgetsBindingObserver {
  bool? _granted;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // User may come back from the system settings page.
    if (s == AppLifecycleState.resumed && _granted != true) _check();
  }

  Future<bool> _hasAccess() async {
    if (!Platform.isAndroid) return true;
    if (await Permission.manageExternalStorage.isGranted) return true;
    return Permission.storage.isGranted;
  }

  Future<void> _check() async {
    final ok = await _hasAccess();
    if (ok && !_loaded) {
      _loaded = true;
      if (!mounted) return;
      await AppScope.read(context).load();
    }
    if (mounted) setState(() => _granted = ok);
  }

  Future<void> _request() async {
    var status = await Permission.manageExternalStorage.request();
    if (!status.isGranted) {
      status = await Permission.storage.request();
    }
    if (status.isPermanentlyDenied) await openAppSettings();
    await _check();
  }

  @override
  Widget build(BuildContext context) {
    if (_granted == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_granted == true) return const AppShell();
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            children: [
              const Spacer(),
              ClayContainer(
                width: 150,
                height: 150,
                radius: 50,
                color: ClayColors.primary,
                child: const Icon(Icons.folder_special_rounded, size: 76, color: Colors.white),
              ),
              const SizedBox(height: 34),
              Text(
                tr('Welcome to SSD Manager'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 12),
              Text(
                tr(
                  'SSD Manager is a file manager. To browse, copy, move and organise your files and '
                  'USB drives, it needs access to all files on this device.\n\n'
                  'Your files stay on your device. Nothing is uploaded or collected.',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(color: ClayColors.textSecondary, fontSize: 15, height: 1.45),
              ),
              const Spacer(),
              ClayPrimaryButton(
                label: tr('Allow file access'),
                icon: Icons.lock_open_rounded,
                expand: true,
                onTap: _request,
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}

/// Tab shell with a floating clay navigation bar.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _browserKey = GlobalKey<BrowserScreenState>();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final tab = state.tabIndex;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (tab == 1 && (_browserKey.currentState?.handleBack() ?? false)) return;
        if (tab != 0) {
          state.setTab(0);
          return;
        }
        SystemNavigator.pop();
      },
      child: Scaffold(
        extendBody: true,
        body: GlowBackground(
          child: IndexedStack(
            index: tab,
            children: [
              const HomeScreen(),
              BrowserScreen(key: _browserKey),
              const NetworkScreen(),
              const SettingsScreen(),
            ],
          ),
        ),
        bottomNavigationBar: _ClayNavBar(index: tab, onTap: state.setTab),
      ),
    );
  }
}

class _ClayNavBar extends StatelessWidget {
  const _ClayNavBar({required this.index, required this.onTap});

  final int index;
  final ValueChanged<int> onTap;

  static const _items = [
    (Icons.home_outlined, Icons.home_rounded, 'Home'),
    (Icons.folder_outlined, Icons.folder_rounded, 'Files'),
    (Icons.lan_outlined, Icons.lan_rounded, 'Network'),
    (Icons.settings_outlined, Icons.settings_rounded, 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ClayContainer(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        radius: 26,
        depth: 0.8,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          children: [
            for (var i = 0; i < _items.length; i++)
              Expanded(
                child: Semantics(
                  selected: i == index,
                  button: true,
                  label: tr(_items[i].$3),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onTap(i),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 260),
                          // No overshoot: an overshooting curve pushes the shadow blur below zero.
                          curve: Curves.easeOutCubic,
                          width: i == index ? 62 : 48,
                          height: 34,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: i == index
                                  ? const [Color(0xFF8B6CF6), Color(0xFF5D3BD7)]
                                  : const [Color(0x008B6CF6), Color(0x005D3BD7)],
                            ),
                            borderRadius: BorderRadius.circular(17),
                            boxShadow: [
                              BoxShadow(
                                color: ClayColors.primary.withValues(alpha: i == index ? 0.35 : 0),
                                blurRadius: 12,
                                offset: const Offset(0, 5),
                              ),
                            ],
                          ),
                          child: Icon(
                            i == index ? _items[i].$2 : _items[i].$1,
                            color: i == index ? Colors.white : ClayColors.textSecondary,
                            size: 22,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          tr(_items[i].$3),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: i == index ? FontWeight.w700 : FontWeight.w500,
                            color: i == index ? ClayColors.primary : ClayColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
