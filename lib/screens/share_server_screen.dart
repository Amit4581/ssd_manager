import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/share_server.dart';
import '../services/smb_service.dart' show describeSmbError;
import '../state/app_state.dart';
import '../theme/clay_theme.dart';
import '../widgets/clay.dart';
import '../widgets/dialogs.dart';
import '../l10n/strings.dart';

/// Turns the phone into a small web server so a computer on the same
/// Wi-Fi can open its files in a browser.
class ShareServerScreen extends StatefulWidget {
  const ShareServerScreen({super.key});

  @override
  State<ShareServerScreen> createState() => _ShareServerScreenState();
}

class _ShareServerScreenState extends State<ShareServerScreen> {
  final _server = ShareServer.instance;
  bool _starting = false;
  String? _error;

  Future<void> _start() async {
    final state = AppScope.read(context);
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      _server.onFilesChanged = (paths) => state.fileSystemChanged(scanPaths: paths);
      await _server.start([for (final v in state.volumes) (name: v.name, path: v.path)]);
    } catch (e) {
      _error = describeSmbError(e);
    }
    if (mounted) setState(() => _starting = false);
  }

  Future<void> _stop() async {
    await _server.stop();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ValueListenableBuilder<bool>(
          valueListenable: _server.running,
          builder: (context, running, _) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
              children: [
                Row(
                  children: [
                    ClayIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: tr('Back'),
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(tr('Share to computer'), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                if (running) _runningCard(context) else _idleCard(),
                const SizedBox(height: 22),
                _Step(n: 1, text: tr('Join the same Wi-Fi')),
                _Step(n: 2, text: tr('Open the address on your PC')),
                _Step(n: 3, text: tr('Enter the PIN')),
                const SizedBox(height: 10),
                Text(
                  tr('Keep the app open. Stop sharing when done.'),
                  style: TextStyle(color: ClayColors.textMuted, fontSize: 12.5, height: 1.4),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _idleCard() {
    return ClayContainer(
      radius: 26,
      padding: const EdgeInsets.all(22),
      child: Column(
        children: [
          const ClayIconBadge(icon: Icons.wifi_tethering_rounded, color: ClayColors.teal, size: 76),
          const SizedBox(height: 14),
          Text(tr('Not sharing'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(tr('Your files are only on this phone.'), style: TextStyle(color: ClayColors.textSecondary)),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: ClayColors.danger, fontSize: 13.5),
            ),
          ],
          const SizedBox(height: 18),
          ClayPrimaryButton(
            label: _starting ? tr('Starting…') : tr('Start sharing'),
            icon: Icons.play_arrow_rounded,
            expand: true,
            onTap: _starting ? null : _start,
          ),
        ],
      ),
    );
  }

  Widget _runningCard(BuildContext context) {
    final url = _server.url ?? '';
    return ClayContainer(
      radius: 26,
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: const BoxDecoration(color: ClayColors.success, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Text(
                tr('Sharing is on'),
                style: TextStyle(fontWeight: FontWeight.w700, color: ClayColors.success),
              ),
              const Spacer(),
              ValueListenableBuilder<int>(
                valueListenable: _server.requests,
                builder: (_, n, _) =>
                    Text(tr('$n requests'), style: const TextStyle(color: ClayColors.textMuted, fontSize: 12.5)),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Text(tr('Open in your computer\'s browser'), style: TextStyle(color: ClayColors.textSecondary, fontSize: 13)),
          const SizedBox(height: 6),
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              Clipboard.setData(ClipboardData(text: url));
              showToast(context, tr('Address copied'));
            },
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(color: ClayColors.primarySoft, borderRadius: BorderRadius.circular(14)),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      url,
                      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: ClayColors.primary),
                    ),
                  ),
                  const Icon(Icons.copy_rounded, size: 18, color: ClayColors.primary),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(tr('PIN'), style: TextStyle(color: ClayColors.textSecondary, fontSize: 13)),
          const SizedBox(height: 4),
          Text(_server.pin, style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: 10)),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _server.allowUploads,
            onChanged: (v) => setState(() => _server.allowUploads = v),
            title: Text(tr('Allow uploads and new folders')),
            subtitle: Text(tr('Turn off to make it download-only')),
          ),
          const SizedBox(height: 6),
          ClayPrimaryButton(
            label: tr('Stop sharing'),
            icon: Icons.stop_rounded,
            color: ClayColors.danger,
            expand: true,
            onTap: _stop,
          ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.n, required this.text});
  final int n;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: ClayColors.primarySoft, borderRadius: BorderRadius.circular(9)),
            child: Text(
              '$n',
              style: const TextStyle(color: ClayColors.primary, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 14.5, height: 1.4))),
        ],
      ),
    );
  }
}
