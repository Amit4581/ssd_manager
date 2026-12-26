# Creates the Play Store upload key for SSD Manager (run once) and writes
# android/key.properties so `flutter build appbundle --release` signs with it.
# Your password is typed only into this window. key.properties is git-ignored.

$ErrorActionPreference = 'Stop'
$keystore = Join-Path $env:USERPROFILE 'upload-keystore.jks'
$props = Join-Path $PSScriptRoot 'key.properties'

$keytool = 'C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe'
if (-not (Test-Path $keytool)) { $keytool = 'keytool' }

if (Test-Path $keystore) {
    Write-Host "Using the existing key: $keystore"
} else {
    Write-Host "Creating the upload key: $keystore"
    Write-Host "Choose a password (6+ characters) and answer the name questions (e.g. Ravi, ClassDarpan, IN)."
    & $keytool -genkeypair -v -keystore $keystore -storetype JKS -keyalg RSA -keysize 2048 -validity 10000 -alias upload
    if ($LASTEXITCODE -ne 0) { throw 'keytool failed, no key was created.' }
}

$secure = Read-Host 'Type the same keystore password again to save it in key.properties' -AsSecureString
$plain = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))
$path = $keystore -replace '\\', '/'
@"
storePassword=$plain
keyPassword=$plain
keyAlias=upload
storeFile=$path
"@ | Set-Content -Path $props -Encoding ascii

& $keytool -list -keystore $keystore -alias upload -storepass $plain | Out-Null
if ($LASTEXITCODE -ne 0) {
    Remove-Item $props
    throw 'That password does not open the key. key.properties was not saved. Run the script again.'
}
# Certificate (public part only) for Play Console's "Request upload key reset".
$pem = Join-Path ([Environment]::GetFolderPath('Desktop')) 'upload_certificate.pem'
& $keytool -export -rfc -keystore $keystore -alias upload -storepass $plain -file $pem | Out-Null
Write-Host ''
Write-Host "Certificate for Play Console saved: $pem"
Write-Host 'Done. key.properties is saved.'
Write-Host "BACK UP $keystore and your password (e.g. Google Drive + a password manager)."
Write-Host 'Now build:  flutter build appbundle --release'

