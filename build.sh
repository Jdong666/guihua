#!/bin/zsh
set -euo pipefail
SOURCE_DIR="${0:A:h}"
OUTPUT_DIR="$SOURCE_DIR/build"
APP="$OUTPUT_DIR/规划.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$OUTPUT_DIR/swift-cache"
SDK_PATH="$(xcrun --show-sdk-path)"
if [[ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]]; then SDK_PATH=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk; fi
xcrun swiftc -sdk "$SDK_PATH" -swift-version 5 -O -parse-as-library -target arm64-apple-macosx14.0 -module-cache-path "$OUTPUT_DIR/swift-cache" -framework SwiftUI -framework AppKit -framework EventKit "$SOURCE_DIR/Model.swift" "$SOURCE_DIR/Appearance.swift" "$SOURCE_DIR/ScheduleViews.swift" "$SOURCE_DIR/Store.swift" "$SOURCE_DIR/Views.swift" "$SOURCE_DIR/CalendarViews.swift" "$SOURCE_DIR/ManagementViews.swift" "$SOURCE_DIR/DesktopCharts.swift" "$SOURCE_DIR/App.swift" -o "$APP/Contents/MacOS/Liubai"
cp "$SOURCE_DIR/Info.plist" "$APP/Contents/Info.plist"
if [[ -f "$SOURCE_DIR/AppIcon.icns" ]]; then cp "$SOURCE_DIR/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"; fi
for ASSET in BrandLogo.png MenuMark.png; do
    if [[ -f "$SOURCE_DIR/$ASSET" ]]; then cp "$SOURCE_DIR/$ASSET" "$APP/Contents/Resources/$ASSET"; fi
done
codesign --force --sign - --identifier com.liubai.plans "$APP"
echo "已生成：$APP"
