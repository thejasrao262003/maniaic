#!/bin/bash
# Builds dist/Director.app. Needs only the Command Line Tools, not Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Director
swift build -c release --product director-mcp
bin="$(swift build -c release --show-bin-path)"
out="dist/Director.app"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/Director.app"
mkdir -p dist "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Director" "$bin/director-mcp" "$app/Contents/MacOS/"
swiftc -o "$work/icon" scripts/icon.swift
"$work/icon" "$work/Director.iconset"
iconutil -c icns -o "$app/Contents/Resources/Director.icns" "$work/Director.iconset"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.director.mac</string>
<key>CFBundleName</key><string>Director</string>
<key>CFBundleExecutable</key><string>Director</string>
<key>CFBundleIconFile</key><string>Director</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.3.0</string>
<key>CFBundleVersion</key><string>3</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.video</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSSpeechRecognitionUsageDescription</key><string>Director writes down what is said in your footage, on this Mac.</string>
<key>NSCameraUsageDescription</key><string>Director records you when you press Record. The video stays on this Mac.</string>
<key>NSMicrophoneUsageDescription</key><string>Director records your voice when you press Record. The sound stays on this Mac.</string>
<key>CFBundleDocumentTypes</key><array>
<dict><key>CFBundleTypeName</key><string>Director Project</string><key>CFBundleTypeRole</key><string>Editor</string><key>LSItemContentTypes</key><array><string>app.director.project</string></array><key>LSHandlerRank</key><string>Owner</string></dict>
<dict><key>CFBundleTypeName</key><string>Footage</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSItemContentTypes</key><array><string>public.movie</string><string>public.audio</string><string>public.image</string></array><key>LSHandlerRank</key><string>None</string></dict>
</array>
<key>UTExportedTypeDeclarations</key><array><dict><key>UTTypeIdentifier</key><string>app.director.project</string><key>UTTypeDescription</key><string>Director Project</string><key>UTTypeConformsTo</key><array><string>public.json</string></array><key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>director</string></array></dict></dict></array>
</dict></plist>
P
codesign --force --sign - "$app/Contents/MacOS/director-mcp"
codesign --force --sign - "$app"
# Swap in the finished app only now, so a failed build leaves the old one alone.
rm -rf "$out"
mv "$app" "$out"
echo "Built $out"
