import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/clay_theme.dart';
import '../widgets/clay.dart';
import '../widgets/dialogs.dart';
import '../l10n/strings.dart';

/// Where the app's complete source code is published. ntfs-3g is GPL, so the
/// app must offer its source. Set this to your public repository before
/// releasing (for example a GitHub URL).
const kSourceCodeUrl = 'https://github.com/Amit4581/ssd_manager';

/// Publisher and developer shown in Settings, the licence page and the privacy policy.
const kCompanyName = 'ClassDarpan';
const kDeveloperName = 'Ravi';

/// Contact address shown in the privacy policy. Set before releasing.
const kContactEmail = '';

const _ntfs3gNotice = '''
SSD Manager reads and writes NTFS drives with ntfs-3g (libntfs-3g) version 2022.10.3.

Copyright (C) 2000-2022 the ntfs-3g contributors (Anton Altaparmakov, Richard Russon, Szabolcs Szakacsits, Jean-Pierre Andre and others).

This program is free software; you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation; either version 2 of the License, or (at your option) any later version.

This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for more details.

Because SSD Manager includes ntfs-3g, SSD Manager as a whole is distributed under the GNU General Public License, version 2 or later. You can get the complete corresponding source code of SSD Manager, including ntfs-3g and the changes made to build it for Android, from the address shown in Settings > Open-source licences.

The full licence text is at https://www.gnu.org/licenses/old-licenses/gpl-2.0.html
''';

/// Adds licences that Flutter can't discover by itself (native code).
void registerExtraLicenses() {
  LicenseRegistry.addLicense(() async* {
    yield const LicenseEntryWithLineBreaks(['ntfs-3g', 'SSD Manager'], _ntfs3gNotice);
  });
}

void showOpenSourceLicences(BuildContext context) {
  showLicensePage(
    context: context,
    applicationName: 'SSD Manager',
    applicationVersion: '1.0.1',
    applicationLegalese: '© 2026 $kCompanyName · Developed by $kDeveloperName\n'
        '${kSourceCodeUrl.isEmpty ? 'Free software under the GNU GPL v2 or later.' : 'Free software under the GNU GPL v2 or later.\nSource code: $kSourceCodeUrl'}',
  );
}

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    Widget section(String title, String body) => Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 6),
          Text(body, style: const TextStyle(color: ClayColors.textSecondary, height: 1.5)),
        ],
      ),
    );

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  ClayIconButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: tr('Back'),
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 12),
                  Text(tr('Privacy policy'), style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 40),
                children: [
                  section(
                    'In short',
                    'SSD Manager works only on your device. It does not collect, store on a server, sell or share any personal data. It has no ads, no analytics and no account.',
                  ),
                  section(
                    'Files and storage',
                    'The app asks for "All files access" because it is a file manager: it needs it to list, open, copy, move, rename, compress and delete the files you choose, on the phone and on USB drives. Files are never uploaded by the app.',
                  ),
                  section(
                    'USB drives',
                    'When you open a USB drive, Android asks your permission. The app then reads and writes the drive directly over USB, only when you ask it to.',
                  ),
                  section(
                    'Network features',
                    'Network folders (SMB) connect only to computers you add. Their passwords are kept on this device in Android\'s encrypted storage and are sent only to that computer.\n\n'
                        '"Share to computer" starts a small web server on your Wi-Fi only while you keep it on. It is protected by a PIN shown on your phone, and it stops when you turn it off.\n\n'
                        'Scanning your Wi-Fi looks for computers on your own local network only.',
                  ),
                  section(
                    'Data kept on the device',
                    'Settings, favourites, recent files and saved network folders are stored on your phone. Clearing the app\'s data or uninstalling it removes them.',
                  ),
                  section(
                    'Who we are',
                    'SSD Manager is published by $kCompanyName and developed by $kDeveloperName.',
                  ),
                  section('Children', 'The app is not directed at children and collects no data from anyone.'),
                  section(
                    'Changes',
                    'If this policy changes, the new version will be shown in the app and on the store listing.',
                  ),
                  if (kContactEmail.isNotEmpty) section('Contact', kContactEmail),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () {
                      Clipboard.setData(const ClipboardData(text: _plainPolicy));
                      showToast(context, tr('Privacy policy copied'));
                    },
                    icon: const Icon(Icons.copy_rounded),
                    label: Text(tr('Copy policy text')),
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

const _plainPolicy = '''SSD Manager privacy policy
SSD Manager works only on your device. It does not collect, store on a server, sell or share any personal data. It has no ads, no analytics and no account.
Files: "All files access" is used only to manage the files you choose, on the phone and on USB drives. Files are never uploaded by the app.
Network: SMB passwords stay on the device in encrypted storage and go only to the computer you added. The Wi-Fi share server runs only while you keep it on and is protected by a PIN.
Data kept on the device: settings, favourites, recent files and saved network folders. Uninstalling removes them.
Who we are: SSD Manager is published by $kCompanyName and developed by $kDeveloperName.''';
