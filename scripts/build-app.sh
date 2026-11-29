#!/bin/zsh
set -eu
cd "${0:A:h}/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
swift build --disable-sandbox --product VoiceMemoArchiver
build_folder="$(mktemp -d /private/tmp/voice-memo-archiver.XXXXXX)"
app_path="$build_folder/Voice Memo Archiver.app"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
cp .build/debug/VoiceMemoArchiver "$app_path/Contents/MacOS/VoiceMemoArchiver"
# SwiftPM resource bundle contains the local wordmark font, artwork and font license.
/usr/bin/ditto .build/debug/VoiceMemoArchiver_VoiceMemoArchiver.bundle "$app_path/Contents/Resources/VoiceMemoArchiver_VoiceMemoArchiver.bundle"
cat > "$app_path/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.voicememoarchiver.app</string>
<key>CFBundleName</key><string>Voice Memo Archiver</string>
<key>CFBundleDisplayName</key><string>Voice Memo Archiver</string>
<key>CFBundleExecutable</key><string>VoiceMemoArchiver</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.3.2</string>
<key>CFBundleVersion</key><string>7</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# Use an existing certificate identity when explicitly configured; never create
# certificates or alter Keychain trust as part of a build.
signing_identity="${VOICE_MEMO_SIGNING_IDENTITY:--}"
/usr/bin/codesign --force --sign "$signing_identity" --identifier local.voicememoarchiver.app "$app_path"
/usr/bin/codesign --verify --strict "$app_path"
/usr/bin/ditto -c -k --keepParent --norsrc "$app_path" "$PWD/.build/Voice Memo Archiver.zip"
print -r -- "$build_folder" > "$PWD/.build/app-build-folder.txt"
print "Verified app: $app_path"
print "ZIP: $PWD/.build/Voice Memo Archiver.zip"
print 'Open its folder: open "$(cat .build/app-build-folder.txt)"'
print 'Drag Voice Memo Archiver.app to Applications, then open it.'
if [[ "$signing_identity" == "-" ]]; then
    print 'Ad hoc development signing: Full Disk Access may need re-enabling after replacement.'
else
    print 'Certificate signing selected. Keep this identity, bundle identifier and install path consistent across updates.'
fi
