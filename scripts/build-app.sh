#!/bin/bash
# Builds dist/MANIAIC.app. Needs only the Command Line Tools, not Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product MANIAIC
swift build -c release --product maniaic-mcp
bin="$(swift build -c release --show-bin-path)"
out="dist/MANIAIC.app"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/MANIAIC.app"
mkdir -p dist "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/MANIAIC" "$bin/maniaic-mcp" "$app/Contents/MacOS/"
mkdir -p "$app/Contents/Frameworks"
cp Vendor/tinyasr/libtinyasr.dylib Vendor/webm/libmaniaicwebm.dylib "$app/Contents/Frameworks/"
cp Vendor/tinyasr/LICENSE "$app/Contents/Resources/TinyASR-LICENSE.txt"
cp Vendor/webm/LICENSE "$app/Contents/Resources/WebM-LICENSE.txt"
cp -R Sounds "$app/Contents/Resources/Sounds"
# Debug data holds the folder names of the Mac that built it.
strip -S "$app/Contents/MacOS/MANIAIC" "$app/Contents/MacOS/maniaic-mcp"
swiftc -o "$work/icon" scripts/icon.swift
"$work/icon" "$work/MANIAIC.iconset"
iconutil -c icns -o "$app/Contents/Resources/MANIAIC.icns" "$work/MANIAIC.iconset"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.maniaic.mac</string>
<key>CFBundleName</key><string>MANIAIC</string>
<key>CFBundleExecutable</key><string>MANIAIC</string>
<key>CFBundleIconFile</key><string>MANIAIC</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.4.1</string>
<key>CFBundleVersion</key><string>6</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.video</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSSpeechRecognitionUsageDescription</key><string>MANIAIC writes down what is said in your footage, on this Mac.</string>
<key>NSCameraUsageDescription</key><string>MANIAIC records you when you press Record. The video stays on this Mac.</string>
<key>NSMicrophoneUsageDescription</key><string>MANIAIC records your voice when you press Record. The sound stays on this Mac.</string>
<key>CFBundleDocumentTypes</key><array>
<dict><key>CFBundleTypeName</key><string>MANIAIC Project</string><key>CFBundleTypeRole</key><string>Editor</string><key>LSItemContentTypes</key><array><string>app.maniaic.project</string></array><key>LSHandlerRank</key><string>Owner</string></dict>
<dict><key>CFBundleTypeName</key><string>Footage</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSItemContentTypes</key><array><string>public.movie</string><string>public.audio</string><string>public.image</string><string>public.3d-content</string></array><key>LSHandlerRank</key><string>None</string></dict>
<dict><key>CFBundleTypeName</key><string>3D Model</string><key>CFBundleTypeRole</key><string>Viewer</string><key>CFBundleTypeExtensions</key><array><string>glb</string><string>gltf</string><string>blend</string><string>fbx</string></array><key>LSHandlerRank</key><string>None</string></dict>
</array>
<key>UTExportedTypeDeclarations</key><array><dict><key>UTTypeIdentifier</key><string>app.maniaic.project</string><key>UTTypeDescription</key><string>MANIAIC Project</string><key>UTTypeConformsTo</key><array><string>public.json</string></array><key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>maniaic</string><string>director</string></array></dict></dict></array>
</dict></plist>
P
codesign --force --sign - "$app/Contents/Frameworks/"*.dylib
codesign --force --sign - "$app/Contents/MacOS/maniaic-mcp"
codesign --force --sign - "$app"
# Swap in the finished app only now, so a failed build leaves the old one alone.
rm -rf "$out"
mv "$app" "$out"
echo "Built $out"
