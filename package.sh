#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=build/Zapret.app
codesign --verify --deep --strict "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
minimum=$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")
name="Zapret-Mac-$version-arm64"
stage=$(mktemp -d "$PWD/build/package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/root" "$stage/image" dist
export COPYFILE_DISABLE=1
ditto --noextattr --noqtn "$app" "$stage/root/Zapret Mac.app"
pkgbuild --analyze --root "$stage/root" "$stage/components.plist"
plutil -replace 0.BundleIsRelocatable -bool NO "$stage/components.plist"
plutil -replace 0.BundleOverwriteAction -string upgrade "$stage/components.plist"
pkgbuild --root "$stage/root" --component-plist "$stage/components.plist" \
    --identifier local.zapret.mac.package --version "$version" --ownership recommended \
    --install-location /Applications "$stage/app.pkg"
cat > "$stage/distribution.xml" <<XML
<installer-gui-script minSpecVersion="2">
  <title>Zapret Mac $version</title>
  <options customize="never" require-scripts="false" hostArchitectures="arm64"/>
  <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
  <volume-check><allowed-os-versions><os-version min="$minimum"/></allowed-os-versions></volume-check>
  <choices-outline><line choice="app"/></choices-outline>
  <choice id="app" visible="false"><pkg-ref id="local.zapret.mac.package"/></choice>
  <pkg-ref id="local.zapret.mac.package" version="$version">app.pkg</pkg-ref>
</installer-gui-script>
XML
productbuild --distribution "$stage/distribution.xml" --package-path "$stage" "$stage/$name.pkg"
ditto "$stage/root" "$stage/image"
ln -s /Applications "$stage/image/Applications"
hdiutil create -volname "Zapret Mac" -srcfolder "$stage/image" -fs HFS+ -format UDZO "$stage/$name.dmg"
hdiutil verify "$stage/$name.dmg"
mv "$stage/$name.pkg" "$stage/$name.dmg" dist/
(cd dist && shasum -a 256 "$name.pkg" "$name.dmg" > "$name.sha256")
