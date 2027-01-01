#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
APP="$PWD/USB Mirror.app"
# Always test and rebuild so the installers never ship a stale app.
TESTS=$(mktemp -d "${TMPDIR:-/tmp}/usbmirror-tests.XXXXXX")
xcrun swiftc Source/MirrorGeometry.swift Source/Localization.swift Source/Snapshot.swift Source/Recording.swift Tests/main.swift -o "$TESTS/tests"
"$TESTS/tests"
rm -rf "$TESTS"
./build.command
codesign --verify --deep --strict "$APP"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
STAGING=$(mktemp -d "${TMPDIR:-/tmp}/usbmirror-package.XXXXXX")
trap 'rm -rf "$STAGING"' EXIT
mkdir -p "$STAGING/root/Applications" "$PWD/dist"
ditto --norsrc --noextattr --noqtn "$APP" "$STAGING/root/Applications/USB Mirror.app"
# Disable relocation so an existing copy elsewhere cannot redirect installation.
cat > "$STAGING/components.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><array><dict>
<key>RootRelativeBundlePath</key><string>Applications/USB Mirror.app</string>
<key>BundleIsRelocatable</key><false/>
<key>BundleIsVersionChecked</key><true/>
<key>BundleHasStrictIdentifier</key><true/>
<key>BundleOverwriteAction</key><string>upgrade</string>
</dict></array></plist>
PLIST
pkgbuild --root "$STAGING/root" --component-plist "$STAGING/components.plist" \
  --identifier local.usbmirror.mac.pkg --version "$VERSION" --install-location / \
  --ownership recommended "$STAGING/USBMirror-component.pkg"
cat > "$STAGING/Distribution.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
  <title>USB Mirror $VERSION</title>
  <options customize="never" require-scripts="false" hostArchitectures="arm64"/>
  <domains enable_localSystem="true" enable_currentUserHome="false" enable_anywhere="false"/>
  <volume-check><allowed-os-versions><os-version min="14.0"/></allowed-os-versions></volume-check>
  <choices-outline><line choice="usbmirror"/></choices-outline>
  <choice id="usbmirror" visible="false" title="USB Mirror">
    <pkg-ref id="local.usbmirror.mac.pkg"/>
  </choice>
  <pkg-ref id="local.usbmirror.mac.pkg" version="$VERSION" onConclusion="none">USBMirror-component.pkg</pkg-ref>
</installer-gui-script>
XML
productbuild --distribution "$STAGING/Distribution.xml" --package-path "$STAGING" \
  "$PWD/dist/USB-Mirror-v${VERSION}-macOS-AppleSilicon.pkg"
NAME="USB-Mirror-v${VERSION}-macOS-AppleSilicon"
rm -f "dist/$NAME.zip"
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$APP" "dist/$NAME.zip"
(cd dist && shasum -a 256 "$NAME.pkg" "$NAME.zip" > "USB-Mirror-v${VERSION}-SHA256.txt")
echo "PKG, ZIP, and SHA256 ready in $PWD/dist (unsigned; not notarized)."
