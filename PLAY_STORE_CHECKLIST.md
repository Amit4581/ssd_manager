# Google Play release checklist: SSD Manager

## Already done in the project

| Item | Where |
|---|---|
| App ID changed from `com.example.ssd_manager` (Play rejects `com.example`) to `com.ssdmanager.app` | `android/app/build.gradle.kts` (`applicationId`). Change it now if you want a different one. **It can never change after the first upload.** |
| Target SDK 36 (Android 16), current Play requirement | Flutter default (`flutter.targetSdkVersion`) |
| `REQUEST_INSTALL_PACKAGES` removed (restricted permission). Tapping an APK now offers "Open with another app" or "Share" | `AndroidManifest.xml`, `lib/widgets/file_actions.dart` |
| Native library aligned to 16 KB pages (Play requirement for Android 15+) | `android/app/src/main/cpp/CMakeLists.txt` |
| R8 keep rules for the JNI bridge (verified in the release APK) | `android/app/proguard-rules.pro` |
| Release signing reads `android/key.properties` | `android/app/build.gradle.kts` |
| Prominent "All files access" explanation before the system prompt | Welcome screen in `lib/main.dart` |
| In-app privacy policy, open-source licences, ntfs-3g GPL notice | Settings > About (`lib/screens/about_screen.dart`) |
| Adaptive launcher icon + 512×512 store icon | `android/app/src/main/res/`, `store_listing/play_icon_512.png` |

## You need to do these

### 1. Create the upload key (once, keep it safe forever)
```powershell
keytool -genkey -v -keystore $env:USERPROFILE\upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```
Then create `android/key.properties` (it is git-ignored, never share it):
```
storePassword=YOUR_STORE_PASSWORD
keyPassword=YOUR_KEY_PASSWORD
keyAlias=upload
storeFile=C:/Users/ravig/upload-keystore.jks
```
Build the bundle to upload:
```powershell
flutter build appbundle --release
```
Upload `build/app/outputs/bundle/release/app-release.aab`. Use Play App Signing (the default).

### 2. GPL obligation (because of ntfs-3g)
The app includes ntfs-3g (GPL v2+), so the whole app is distributed under the GPL:
- Publish the app's complete source code (e.g. a public GitHub repository), including `android/app/src/main/cpp/`.
- Done: `kSourceCodeUrl` points to https://github.com/Amit4581/ssd_manager, and the store description links to it.

### 3. Privacy policy URL
Play needs a public URL. Host the text from Settings > Privacy policy ("Copy policy text") on any public page (GitHub Pages, Google Sites). Add your contact email in `kContactEmail`.

### 4. Play Console declarations
- **All files access (MANAGE_EXTERNAL_STORAGE)**: choose the *File manager* use case. Explain that the core feature is browsing and managing all files on the device and on USB drives, and attach a short video showing it.
- **Data safety**: "No data collected" and "No data shared". Network folder (SMB) passwords stay on the device, encrypted. Files are never uploaded.
- **Ads**: No ads.
- **Content rating**: complete the questionnaire (utility app, everyone).
- **Target audience**: 18+ or 13+ (not children).
- **App access**: no login needed.

### 5. Store listing
- Name: SSD Manager (don't use other brands' names).
- Short description: e.g. "File manager that opens NTFS SSDs and USB drives, with Wi-Fi sharing."
- At least 2 phone screenshots, plus the 512 icon and a 1024×500 feature graphic.

### 6. Test before production
Use the *Internal testing* track first, install from Play on your phone, and check: file access prompt, opening the SSD, copying both ways, Share to PC.
