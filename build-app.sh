#!/bin/bash
set -euo pipefail

INSTALL=0
if [ "$#" -eq 1 ] && [ "$1" = "--install" ]; then
    INSTALL=1
elif [ "$#" -ne 0 ]; then
    echo "Usage: ./build-app.sh [--install]" >&2
    exit 1
fi

cd "$(dirname "$0")"
swift test
swift build -c release
APP="dist/Pulau.app"
CONTENTS="$APP/Contents"
rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
cp .build/release/Pulau "$CONTENTS/MacOS/Pulau"
RESOURCE_BUNDLE=".build/release/Pulau_Pulau.bundle"
[ -d "$RESOURCE_BUNDLE" ] || { echo "FAIL: resource bundle missing: $RESOURCE_BUNDLE"; exit 1; }
cp -R "$RESOURCE_BUNDLE" "$CONTENTS/Resources/"
if [ -f "Assets/AppIcon.icns" ]; then
    cp "Assets/AppIcon.icns" "$CONTENTS/Resources/AppIcon.icns"
fi
cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Pulau</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>com.robby.Pulau</string>
<key>CFBundleName</key><string>Pulau</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# Signing: an Apple Development identity keeps TCC grants (Full Disk Access,
# Accessibility) stable across rebuilds. Preferred team is Mount Scopus
# Indonesia (8QDYV8TFBD / 97VN64SNFU) — the identity Pulau has always used.
# Override with PULAU_SIGN_IDENTITY, or set the partition list once so
# codesign stops asking for the keychain password every build:
#   security set-key-partition-list -S apple-tool:,apple: -s -k "<login pw>" \
#     ~/Library/Keychains/login.keychain-db
if [ -n "${PULAU_SIGN_IDENTITY:-}" ]; then
    IDENTITY="$PULAU_SIGN_IDENTITY"
else
    IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development: Robby Chandra \(8QDYV8TFBD\)/ {print $2; exit}')
    if [ -z "$IDENTITY" ]; then
        # Preferred cert missing: fall back to any of Robby's certificates.
        IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development: Robby Chandra/ {print $2; exit}')
    fi
fi
codesign --force --sign "${IDENTITY:--}" "$APP"
if [ -n "$IDENTITY" ]; then
    echo "Signed with Apple Development identity"
else
    echo "Signed ad-hoc; Full Disk Access grants may not persist across rebuilds"
fi
printf 'Built %s\n' "$APP"

if [ "$INSTALL" -eq 1 ]; then
    osascript -e 'tell application id "com.robby.Pulau" to quit' 2>/dev/null || true
    sleep 0.8
    pkill -x Pulau 2>/dev/null || true

    rm -rf /Applications/Pulau.app && ditto "$APP" /Applications/Pulau.app
    codesign --verify --deep --strict /Applications/Pulau.app

    PI_BRIDGE_SRC="Sources/Pulau/Resources/PiBridge/pulau-bridge.ts"
    PI_BRIDGE_DST="$HOME/.pi/agent/extensions/pulau-bridge.ts"
    if [ -f "$PI_BRIDGE_DST" ] && [ -f "$PI_BRIDGE_SRC" ] && ! cmp -s "$PI_BRIDGE_SRC" "$PI_BRIDGE_DST"; then
        cp "$PI_BRIDGE_SRC" "$PI_BRIDGE_DST"
        printf 'Synced %s\n' "$PI_BRIDGE_DST"
    fi

    open /Applications/Pulau.app
    echo "Installed and launched /Applications/Pulau.app"
fi
