#!/bin/sh
# Tests, builds and signs iScreenshot.app, installs it in /Applications and relaunches it.
# A stable signing identity keeps the Screen Recording permission across rebuilds.
set -eu
cd "$(dirname "$0")"
swift test
swift build -c release
app=build/iScreenshot.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp AppIcon.icns "$app/Contents/Resources/"
cp "$(swift build -c release --show-bin-path)/iScreenshot" "$app/Contents/MacOS/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.iscreenshot</string>
<key>CFBundleName</key><string>iScreenshot</string>
<key>CFBundleExecutable</key><string>iScreenshot</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --options runtime --sign "Apple Development" "$app"
codesign --verify --strict "$app"

# Ask the running copy to quit normally, so it can still warn about unsaved screenshots.
osascript -l JavaScript -e 'ObjC.import("AppKit")
$.NSRunningApplication.runningApplicationsWithBundleIdentifier("local.iscreenshot").js.forEach(a => a.terminate)' >/dev/null
tries=0
while pgrep -xq iScreenshot; do
    tries=$((tries + 1))
    if [ $tries -gt 60 ]; then
        echo "iScreenshot is still open, so nothing was installed. Quit it and run ./build.sh again." >&2
        exit 1
    fi
    sleep 0.5
done

installed=/Applications/iScreenshot.app
rm -rf "$installed"
ditto "$app" "$installed"
open "$installed"
echo "Installed and launched $installed"
