#!/usr/bin/env bash
# Build a native, signed ExerciseDetector.app (no Xcode project needed).
set -euo pipefail
cd "$(dirname "$0")"

APP="build/ExerciseDetector.app"
BIN="$APP/Contents/MacOS/ExerciseDetector"

echo "› compiling Swift sources…"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -parse-as-library \
  Sources/ExerciseClassifier.swift \
  Sources/PoseEngine.swift \
  Sources/ExerciseDetectorApp.swift \
  -framework SwiftUI -framework AVFoundation -framework Vision \
  -framework CoreImage -framework AppKit \
  -o "$BIN"

echo "› writing Info.plist…"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>            <string>Exercise Detector</string>
  <key>CFBundleDisplayName</key>     <string>Exercise Detector</string>
  <key>CFBundleIdentifier</key>      <string>com.demo.exercisedetector</string>
  <key>CFBundleExecutable</key>      <string>ExerciseDetector</string>
  <key>CFBundlePackageType</key>     <string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key> <string>6.0</string>
  <key>CFBundleShortVersionString</key>    <string>1.0</string>
  <key>CFBundleVersion</key>         <string>1</string>
  <key>LSMinimumSystemVersion</key>  <string>14.0</string>
  <key>NSHighResolutionCapable</key> <true/>
  <key>LSApplicationCategoryType</key> <string>public.app-category.healthcare-fitness</string>
  <key>NSCameraUsageDescription</key>
  <string>Exercise Detector uses your webcam to detect which exercise you are doing.</string>
</dict>
</plist>
PLIST

echo "› ad-hoc code signing…"
codesign --force --deep --sign - "$APP"

echo "✓ built $APP"
echo "  run with:  open \"$PWD/$APP\""
