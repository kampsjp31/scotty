#!/usr/bin/env bash
# Run only on a trusted, disposable macOS release runner. No signing material
# or IPA is placed in the repository, GitHub Releases, or uploaded artifacts.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo "macOS required" >&2; exit 1; }
for name in APPLE_TEAM_ID APPLE_BUNDLE_ID APPLE_BUILD_NUMBER IOS_DISTRIBUTION_P12_B64 IOS_DISTRIBUTION_P12_PASSWORD IOS_APPSTORE_PROFILE_B64 ASC_API_KEY_ID ASC_API_ISSUER_ID ASC_API_PRIVATE_KEY; do
  if [[ -z "${!name:-}" ]]; then echo "Missing required setting: $name" >&2; exit 1; fi
done
[[ "$APPLE_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || { echo "Invalid Apple Team ID" >&2; exit 1; }
[[ "$APPLE_BUNDLE_ID" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]] || { echo "Invalid explicit bundle ID" >&2; exit 1; }
[[ "$APPLE_BUILD_NUMBER" =~ ^[1-9][0-9]{0,3}$ ]] || { echo "Build number must be 1–9999" >&2; exit 1; }
[[ "$ASC_API_KEY_ID" =~ ^[A-Z0-9]{10}$ ]] || { echo "Invalid App Store Connect key ID" >&2; exit 1; }
[[ "$ASC_API_ISSUER_ID" =~ ^[a-fA-F0-9-]{36}$ ]] || { echo "Invalid App Store Connect issuer ID" >&2; exit 1; }

work="$(mktemp -d "${RUNNER_TEMP:-/tmp}/scotty-signing.XXXXXX")"
keychain="$work/scotty.keychain-db"
profile_path=''
legacy_profile_path=''
api_key_path=''
cleanup() {
  security delete-keychain "$keychain" >/dev/null 2>&1 || true
  [[ -z "$profile_path" ]] || rm -f "$profile_path"
  [[ -z "$legacy_profile_path" ]] || rm -f "$legacy_profile_path"
  [[ -z "$api_key_path" ]] || rm -f "$api_key_path"
  rm -rf "$work"
}
trap cleanup EXIT
printf '%s' "$IOS_DISTRIBUTION_P12_B64" | base64 -D > "$work/distribution.p12"
printf '%s' "$IOS_APPSTORE_PROFILE_B64" | base64 -D > "$work/appstore.mobileprovision"
security cms -D -i "$work/appstore.mobileprovision" > "$work/profile.plist"
# Validate profile before attempting to sign. Do not print its contents.
python3 - "$work" <<'PY'
import datetime, os, plistlib, pathlib, re, sys
root = pathlib.Path(sys.argv[1])
with (root / 'profile.plist').open('rb') as f:
    profile = plistlib.load(f)
team = os.environ['APPLE_TEAM_ID']
bundle = os.environ['APPLE_BUNDLE_ID']
entitlements = profile.get('Entitlements', {})
def require(ok, message):
    if not ok:
        raise SystemExit(message)
expiration = profile['ExpirationDate']
if expiration.tzinfo is None:
    expiration = expiration.replace(tzinfo=datetime.timezone.utc)
require(expiration > datetime.datetime.now(datetime.timezone.utc), 'Provisioning profile is expired.')
require(team in profile.get('TeamIdentifier', []), 'Profile belongs to another team.')
require(entitlements.get('application-identifier') == team + '.' + bundle, 'Profile does not match the explicit bundle ID.')
require(not entitlements.get('get-task-allow', False) and not profile.get('ProvisionedDevices') and not profile.get('ProvisionsAllDevices', False), 'Choose an App Store Connect distribution profile, not a development, ad hoc or enterprise profile.')
uuid = profile['UUID']
name = profile['Name']
require(re.fullmatch(r'[0-9A-Fa-f-]{36}', uuid), 'Invalid profile UUID.')
require(isinstance(name, str) and name.strip() and '\n' not in name and '\r' not in name, 'Invalid profile name.')
(root / 'profile-uuid').write_text(uuid)
(root / 'profile-name').write_text(name)
export = {
    'method': 'app-store-connect',
    'destination': 'export',
    'signingStyle': 'manual',
    'teamID': team,
    'signingCertificate': 'Apple Distribution',
    'provisioningProfiles': {bundle: name},
    'manageAppVersionAndBuildNumber': False,
    'uploadSymbols': True,
}
with (root / 'ExportOptions.plist').open('wb') as f:
    plistlib.dump(export, f)
print('App Store distribution profile validated.')
PY
export SCOTTY_PROFILE_NAME="$(cat "$work/profile-name")"
uuid="$(cat "$work/profile-uuid")"
# macOS Xcode 16+ profile path; older Xcode tools also consult the legacy folder.
profile_path="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles/$uuid.mobileprovision"
legacy_profile_path="$HOME/Library/MobileDevice/Provisioning Profiles/$uuid.mobileprovision"
mkdir -p "$(dirname "$profile_path")" "$(dirname "$legacy_profile_path")"
cp "$work/appstore.mobileprovision" "$profile_path"
cp "$work/appstore.mobileprovision" "$legacy_profile_path"
keychain_password="$(openssl rand -hex 32)"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$work/distribution.p12" -k "$keychain" -P "$IOS_DISTRIBUTION_P12_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security
security list-keychains -d user -s "$keychain" "$HOME/Library/Keychains/login.keychain-db"
security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" >/dev/null
security find-identity -v -p codesigning "$keychain" | grep -q 'Apple Distribution' || { echo "No valid Apple Distribution signing identity; check the certificate and its private key." >&2; exit 1; }
# Don't keep signing passwords or private key blobs in the environment of Xcode.
printf '%s\n' "$ASC_API_PRIVATE_KEY" > "$work/upload-key.p8"
unset IOS_DISTRIBUTION_P12_B64 IOS_DISTRIBUTION_P12_PASSWORD IOS_APPSTORE_PROFILE_B64 ASC_API_PRIVATE_KEY
# CocoaPods includes xcodeproj on hosted macOS runners.
ruby scripts/configure_ios_signing.rb
# Use the shared app version in pubspec.yaml and the unique Apple build number.
flutter build ipa --release --build-number="$APPLE_BUILD_NUMBER" --export-options-plist="$work/ExportOptions.plist"
shopt -s nullglob
ipas=(build/ios/ipa/*.ipa)
[[ "${#ipas[@]}" == 1 ]] || { echo "Expected exactly one signed IPA." >&2; exit 1; }
# Verify a real signed iOS application was exported before upload.
unzip -q "${ipas[0]}" -d "$work/inspection"
apps=("$work"/inspection/Payload/*.app)
[[ "${#apps[@]}" == 1 ]] || { echo "Expected exactly one application." >&2; exit 1; }
codesign --verify --deep --strict "${apps[0]}"
python3 - "${apps[0]}/Info.plist" <<'PY'
import plistlib, os, sys
with open(sys.argv[1], 'rb') as file:
    info = plistlib.load(file)
assert info['CFBundleIdentifier'] == os.environ['APPLE_BUNDLE_ID'], 'Bundle ID mismatch'
assert info['CFBundleVersion'] == os.environ['APPLE_BUILD_NUMBER'], 'Build number mismatch'
assert info.get('DTSDKName', '').startswith('iphoneos'), 'Not a physical iOS application'
assert {1, 2}.issubset(info.get('UIDeviceFamily', [])), 'App must target both iPhone and iPad'
for key in ('NSPhotoLibraryUsageDescription', 'NSCameraUsageDescription', 'NSLocationWhenInUseUsageDescription'):
    assert isinstance(info.get(key), str) and info[key].strip(), 'Missing privacy purpose string: ' + key
print('Signed iPhone and iPad app and required privacy disclosures validated.')
PY
# altool looks here for the team API key. Never print it or publish the IPA.
mkdir -p "$HOME/.appstoreconnect/private_keys"
api_key_path="$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_API_KEY_ID}.p8"
mv "$work/upload-key.p8" "$api_key_path"
xcrun altool --upload-app -f "${ipas[0]}" -t ios --apiKey "$ASC_API_KEY_ID" --apiIssuer "$ASC_API_ISSUER_ID"
echo "Uploaded to App Store Connect; Apple must process the build before TestFlight invitations are available."

ruby scripts/check_beta.rb "$api_key_path" || echo "Check App Store Connect processing separately before inviting testers."
