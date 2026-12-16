#!/usr/bin/env bash
# App Store Connect requires iOS SDK 26 or later for current uploads.
set -euo pipefail
if [[ "$(uname -s)" != Darwin ]]; then
  echo "This workflow requires macOS." >&2
  exit 1
fi
supports_sdk() {
  local sdk
  sdk="$(xcrun --sdk iphoneos --show-sdk-version 2>/dev/null || true)"
  [[ "$sdk" =~ ^[0-9]+([.][0-9]+)*$ ]] && (( ${sdk%%.*} >= 26 ))
}
if ! supports_sdk; then
  XCODE="$(python3 - <<'PY'
import pathlib, re
found = []
for path in pathlib.Path("/Applications").glob("Xcode*.app"):
    match = re.fullmatch(r"Xcode_(\d+(?:\.\d+)*)\.app", path.name)
    if match:
        version = tuple(map(int, match.group(1).split(".")))
        if version[0] >= 26:
            found.append((version, path))
if not found:
    raise SystemExit("No stable Xcode 26 or newer found")
print(max(found)[1] / "Contents/Developer")
PY
)"
  sudo xcode-select -s "$XCODE"
fi
supports_sdk || { echo "iOS SDK 26 or newer is required." >&2; exit 1; }
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
