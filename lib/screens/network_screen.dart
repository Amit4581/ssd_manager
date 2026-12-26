import 'package:material_ui/material_ui.dart';

import '../services/smb_service.dart';
import '../theme/clay_theme.dart';
import '../widgets/clay.dart';
import '../widgets/dialogs.dart';
import 'share_server_screen.dart';
import 'smb_browser_screen.dart';
import '../l10n/strings.dart';

/// The Network tab: share this phone with a computer, saved network
/// folders, and computers found on the Wi-Fi.
class NetworkScreen extends StatefulWidget {
  const NetworkScreen({super.key});

  @override
  State<NetworkScreen> createState() => _NetworkScreenState();
}

class _NetworkScreenState extends State<NetworkScreen> {
  List<SmbConnection> _saved = [];
  final List<FoundHost> _found = [];
  bool _scanning = false;
  bool _scanned = false;
  bool _cancelScan = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _cancelScan = true;
    super.dispose();
  }

  Future<void> _load() async {
    final list = await SmbStore.load();
    if (mounted) setState(() => _saved = list);
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _cancelScan = false;
      _found.clear();
    });
    await LanScanner.scan(
      cancelled: () => _cancelScan || !mounted,
      onFound: (h) {
        if (mounted) setState(() => _found.add(h));
      },
    );
    if (mounted) {
      setState(() {
        _scanning = false;
        _scanned = true;
      });
    }
  }

  Future<void> _edit({SmbConnection? existing, String? host, String? name}) async {
    final saved = await showConnectionDialog(context, existing: existing, host: host, name: name);
    if (saved != null) await _load();
  }

  Future<void> _open(SmbConnection c) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => SmbBrowserScreen(connection: c)));
  }

  void _menu(SmbConnection c) {
    showClaySheet<void>(
      context,
      builder: (ctx) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClaySheetAction(
              icon: Icons.folder_open_rounded,
              label: tr('Open'),
              onTap: () {
                Navigator.pop(ctx);
                _open(c);
              },
            ),
            ClaySheetAction(
              icon: Icons.edit_rounded,
              label: tr('Edit connection'),
              color: ClayColors.blue,
              onTap: () {
                Navigator.pop(ctx);
                _edit(existing: c);
              },
            ),
            ClaySheetAction(
              icon: Icons.delete_outline_rounded,
              label: tr('Remove'),
              subtitle: tr('Files stay on the computer'),
              color: ClayColors.danger,
              onTap: () async {
                Navigator.pop(ctx);
                await SmbStore.remove(c.id);
                await _load();
              },
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final savedHosts = _saved.map((c) => c.host).toSet();
    final newFound = _found.where((h) => !savedHosts.contains(h.ip)).toList();
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 130),
            children: [
              Text(tr('Network'), style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: -0.6)),
              const SizedBox(height: 2),
              Text(tr('PCs, NAS and Wi-Fi sharing'), style: TextStyle(color: ClayColors.textSecondary, fontSize: 14.5)),
              const SizedBox(height: 18),
              _ShareCard(
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ShareServerScreen())),
              ),
              _Label(
                tr('Network folders'),
                trailing: TextButton.icon(
                  onPressed: () => _edit(),
                  icon: const Icon(Icons.add_rounded, size: 20),
                  label: Text(tr('Add')),
                ),
              ),
              if (_saved.isEmpty)
                _Hint(icon: Icons.dns_outlined, text: tr('Add a PC, Mac or NAS by its address'))
              else
                ClayContainer(
                  radius: 22,
                  depth: 0.6,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    children: [
                      for (var i = 0; i < _saved.length; i++) ...[
                        if (i > 0) const Divider(height: 1, indent: 72, color: ClayColors.line),
                        _Row(
                          icon: Icons.dns_rounded,
                          color: ClayColors.blue,
                          title: _saved[i].label,
                          subtitle: _saved[i].guest
                              ? '${_saved[i].address} · guest'
                              : '${_saved[i].address} · ${_saved[i].user}',
                          onTap: () => _open(_saved[i]),
                          onMore: () => _menu(_saved[i]),
                        ),
                      ],
                    ],
                  ),
                ),
              _Label(
                tr('On this Wi-Fi'),
                trailing: _scanning
                    ? TextButton(onPressed: () => setState(() => _cancelScan = true), child: Text(tr('Stop')))
                    : TextButton.icon(
                        onPressed: _scan,
                        icon: const Icon(Icons.radar_rounded, size: 20),
                        label: Text(_scanned ? tr('Scan again') : tr('Scan')),
                      ),
              ),
              if (_scanning)
                const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator(minHeight: 3)),
              if (newFound.isEmpty)
                _Hint(
                  icon: Icons.wifi_find_rounded,
                  text: _scanning
                      ? tr('Scanning…')
                      : _scanned
                      ? tr('No computers found on this Wi-Fi')
                      : tr('Find computers on your Wi-Fi'),
                )
              else
                ClayContainer(
                  radius: 22,
                  depth: 0.6,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    children: [
                      for (var i = 0; i < newFound.length; i++) ...[
                        if (i > 0) const Divider(height: 1, indent: 72, color: ClayColors.line),
                        _Row(
                          icon: Icons.computer_rounded,
                          color: ClayColors.teal,
                          title: newFound[i].name ?? newFound[i].ip,
                          subtitle: newFound[i].name == null ? 'Tap to connect' : '${newFound[i].ip} · tap to connect',
                          onTap: () => _edit(host: newFound[i].ip, name: newFound[i].name),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShareCard extends StatelessWidget {
  const _ShareCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ClayButton(
      onTap: onTap,
      radius: 24,
      depth: 0.7,
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          GradientBadge(icon: Icons.wifi_tethering_rounded, color: ClayColors.teal, size: 52),
          SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('Share to computer'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                SizedBox(height: 3),
                Text(
                  tr('Open phone files in a browser'),
                  style: TextStyle(color: ClayColors.textSecondary, fontSize: 13),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: ClayColors.textMuted),
        ],
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text, {this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 22, 0, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: ClayColors.line, width: 1.2),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: ClayColors.textMuted),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: const TextStyle(color: ClayColors.textSecondary, fontSize: 13.5, height: 1.35)),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.onMore,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      onLongPress: onMore,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
        child: Row(
          children: [
            GradientBadge(icon: icon, color: color, size: 44),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: ClayColors.textMuted, fontSize: 12.5),
                  ),
                ],
              ),
            ),
            if (onMore != null)
              IconButton(
                onPressed: onMore,
                tooltip: tr('More options'),
                icon: const Icon(Icons.more_vert_rounded, color: ClayColors.textMuted),
              )
            else
              const Padding(
                padding: EdgeInsets.all(12),
                child: Icon(Icons.chevron_right_rounded, color: ClayColors.textMuted),
              ),
          ],
        ),
      ),
    );
  }
}

/// Add / edit form. Returns the saved connection, or null if dismissed.
Future<SmbConnection?> showConnectionDialog(
  BuildContext context, {
  SmbConnection? existing,
  String? host,
  String? name,
}) {
  return showDialog<SmbConnection>(
    context: context,
    builder: (_) => _ConnectionDialog(existing: existing, host: host, name: name),
  );
}

class _ConnectionDialog extends StatefulWidget {
  const _ConnectionDialog({this.existing, this.host, this.name});
  final SmbConnection? existing;
  final String? host;
  final String? name;

  @override
  State<_ConnectionDialog> createState() => _ConnectionDialogState();
}

class _ConnectionDialogState extends State<_ConnectionDialog> {
  late final _label = TextEditingController(text: widget.existing?.label ?? widget.name ?? '');
  late final _host = TextEditingController(text: widget.existing?.host ?? widget.host ?? '');
  late final _share = TextEditingController(text: widget.existing?.share ?? '');
  late final _user = TextEditingController(text: widget.existing?.user ?? '');
  late final _domain = TextEditingController(text: widget.existing?.domain ?? '');
  final _password = TextEditingController();
  late bool _guest = widget.existing?.guest ?? false;
  bool _showPw = false;
  bool _testing = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_label, _host, _share, _user, _domain, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  String _cleanHost(String h) {
    var s = h.trim().replaceAll('\\', '/');
    s = s.replaceFirst(RegExp(r'^smb://', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'^/+'), '');
    return s;
  }

  Future<void> _save() async {
    var host = _cleanHost(_host.text);
    var share = _share.text.trim().replaceAll(RegExp(r'^[\\/]+|[\\/]+$'), '');
    // Accept "\\pc\share" pasted into the address box.
    if (host.contains('/')) {
      final parts = host.split('/');
      host = parts.first;
      if (share.isEmpty && parts.length > 1) share = parts[1];
    }
    if (host.isEmpty) {
      setState(() => _error = 'Enter the computer\'s address');
      return;
    }
    if (!_guest && _user.text.trim().isEmpty) {
      setState(() => _error = 'Enter a user name, or turn on "Guest"');
      return;
    }
    final c = SmbConnection(
      id: widget.existing?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      label: _label.text.trim().isEmpty ? host : _label.text.trim(),
      host: host,
      share: share,
      user: _guest ? '' : _user.text.trim(),
      domain: _guest ? '' : _domain.text.trim(),
    );
    setState(() {
      _testing = true;
      _error = null;
    });
    final keepOldPw = widget.existing != null && _password.text.isEmpty && !_guest;
    final oldPw = keepOldPw ? await SmbStore.password(c.id) : null;
    final pw = _guest ? '' : (keepOldPw ? (oldPw ?? '') : _password.text);
    final session = SmbSession(c, pw.isEmpty ? null : pw);
    try {
      if (share.isEmpty) {
        await session.listShares();
      } else {
        await session.list(share, '');
      }
      await SmbStore.save(c, password: pw);
      if (mounted) Navigator.pop(context, c);
    } catch (e) {
      if (mounted) {
        setState(() {
          _testing = false;
          _error = describeSmbError(e);
        });
      }
    } finally {
      await session.close();
    }
  }

  Widget _field(
    TextEditingController c,
    String label, {
    String? hint,
    bool obscure = false,
    Widget? suffix,
    TextInputType? type,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c,
        obscureText: obscure,
        keyboardType: type,
        autocorrect: false,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          suffixIcon: suffix,
          filled: true,
          fillColor: ClayColors.background,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ClayDialog(
      title: widget.existing == null ? tr('Add network folder') : tr('Edit network folder'),
      icon: Icons.dns_rounded,
      iconColor: ClayColors.blue,
      actions: [
        TextButton(onPressed: _testing ? null : () => Navigator.pop(context), child: Text(tr('Cancel'))),
        ClayPrimaryButton(label: _testing ? tr('Connecting…') : tr('Connect'), onTap: _testing ? null : _save),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _field(_host, 'Address', hint: tr('192.168.1.20 or MY-PC'), type: TextInputType.url),
            _field(_share, 'Shared folder (optional)', hint: tr('Leave empty to pick from a list')),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _guest,
              onChanged: (v) => setState(() => _guest = v),
              title: Text(tr('Guest (no password)')),
            ),
            if (!_guest) ...[
              _field(_user, 'User name'),
              _field(
                _password,
                widget.existing == null ? 'Password' : 'Password (leave empty to keep)',
                obscure: !_showPw,
                suffix: IconButton(
                  tooltip: _showPw ? tr('Hide password') : tr('Show password'),
                  icon: Icon(_showPw ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                  onPressed: () => setState(() => _showPw = !_showPw),
                ),
              ),
              _field(_domain, 'Domain (optional)', hint: tr('Usually empty')),
            ],
            _field(_label, 'Name shown in the app (optional)'),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline_rounded, color: ClayColors.danger, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(_error!, style: const TextStyle(color: ClayColors.danger, fontSize: 13)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
