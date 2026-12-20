#!/usr/bin/env bash
# Generate only the iOS host; keep all shared Dart code and Android sources intact.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then echo "Run on macOS with Xcode and Flutter installed."; exit 1; fi
if [[ ! -d ios ]]; then
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  flutter create --platforms=ios --org com.scottyapp --project-name scotty --no-pub "$TMP/scotty"
  cp -R "$TMP/scotty/ios" .
  if [[ ! -f .metadata ]]; then cp "$TMP/scotty/.metadata" .; fi
fi
cp ios_src/AppDelegate.swift ios/Runner/AppDelegate.swift
python3 - <<'PY'
from pathlib import Path
import plistlib,re
p=Path('ios/Runner/Info.plist')
with p.open('rb') as f: info=plistlib.load(f)
info['CFBundleDisplayName']='Scotty'
info['CFBundleName']='Scotty'
info['FlutterDeepLinkingEnabled']=False
scheme='com.scottyapp.scotty'
types=info.setdefault('CFBundleURLTypes',[])
if not any(scheme in item.get('CFBundleURLSchemes',[]) for item in types):
    types.append({'CFBundleTypeRole':'Editor','CFBundleURLSchemes':[scheme]})
info['NSLocalNetworkUsageDescription']='Scotty uses your local Wi-Fi to receive or send live sheet music selections when internet service is unavailable.'
info['NSBonjourServices']=['_scottycue._tcp']
info['NSBluetoothAlwaysUsageDescription']='Scotty uses Bluetooth to share live tune and page changes with nearby ensemble devices during a performance.'
# App Store Connect also checks references in libraries, even when unused.
# These declarations accurately describe Scotty's PDF-only behavior. They do
# not request or grant any protected-resource access.
info['NSPhotoLibraryUsageDescription']='Scotty imports PDF sheet music you select in Files. Photo library access is not used or required.'
info['NSCameraUsageDescription']='Scotty imports PDF sheet music you select in Files. Camera access is not used or required.'
info['NSLocationWhenInUseUsageDescription']='Scotty uses local Wi-Fi for music synchronization. Geographic location access is not used or required.'
# No background Bluetooth, file sharing, broad network exceptions, or unnecessary entitlements.
for key in ['UISupportedInterfaceOrientations','UISupportedInterfaceOrientations~ipad']:
    info[key]=['UIInterfaceOrientationPortrait','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight']
info['UISupportedInterfaceOrientations~ipad'].append('UIInterfaceOrientationPortraitUpsideDown')
with p.open('wb') as f: plistlib.dump(info,f,sort_keys=False)
project=Path('ios/Runner.xcodeproj/project.pbxproj')
s=project.read_text()
s=re.sub(r'IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;', 'IPHONEOS_DEPLOYMENT_TARGET = 15.0;', s)
project.write_text(s)
pod=Path('ios/Podfile')
if pod.exists():
    s=pod.read_text()
    s=re.sub(r"(?m)^\s*#?\s*platform :ios, '[0-9.]+'", "platform :ios, '15.0'",s)
    pod.write_text(s)
PY
flutter pub get
echo "iOS project prepared. Open ios/Runner.xcworkspace after Flutter resolves dependencies."
