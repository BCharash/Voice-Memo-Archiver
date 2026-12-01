#!/bin/zsh
set -eu
cd "${0:A:h}/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
# Resolve a stable signing identity before building. Never silently fall back to
# ad hoc signing: that would reset the app identity on the next update.
signing_identity="${VOICE_MEMO_SIGNING_IDENTITY:-}"
if [[ -z "$signing_identity" ]]; then
    identity_report="$(/usr/bin/security find-identity -v -p codesigning)"
    developer_ids=("${(@f)$(print -r -- "$identity_report" | /usr/bin/awk '/"Developer ID Application:/ { print $2 }')}")
    development_ids=("${(@f)$(print -r -- "$identity_report" | /usr/bin/awk '/"Apple Development:/ { print $2 }')}")
    if [[ -n "${developer_ids[1]:-}" ]]; then
        if (( ${#developer_ids} != 1 )); then
            print -u2 'Multiple Developer ID certificates found. Set VOICE_MEMO_SIGNING_IDENTITY to the certificate you want to use consistently.'
            exit 1
        fi
        signing_identity="$developer_ids[1]"
    elif [[ -n "${development_ids[1]:-}" ]]; then
        if (( ${#development_ids} != 1 )); then
            print -u2 'Multiple Apple Development certificates found. Set VOICE_MEMO_SIGNING_IDENTITY to choose one consistently.'
            exit 1
        fi
        signing_identity="$development_ids[1]"
    elif [[ "${VOICE_MEMO_ALLOW_ADHOC:-0}" == '1' ]]; then
        signing_identity='-'
    else
        print -u2 'No accessible code-signing certificate found. Configure an Apple Development or Developer ID identity, then retry.'
        print -u2 'For an explicitly ad hoc test build only, set VOICE_MEMO_ALLOW_ADHOC=1.'
        exit 1
    fi
fi
if [[ "$signing_identity" == '-' && "${VOICE_MEMO_ALLOW_ADHOC:-0}" != '1' ]]; then
    print -u2 'Ad hoc signing requires explicit VOICE_MEMO_ALLOW_ADHOC=1.'
    exit 1
fi
build_info="$PWD/Sources/VoiceMemoArchiver/Resources/BuildInfo.plist"
app_version="$(/usr/libexec/PlistBuddy -c 'Print :Version' "$build_info")"
app_build="$(/usr/libexec/PlistBuddy -c 'Print :Build' "$build_info")"
# These values are used in filenames as well as Info.plist; reject unsafe input.
if [[ ! "$app_version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' || ! "$app_build" =~ '^[0-9]+$' ]]; then
    print -u2 'BuildInfo.plist must contain a numeric x.y.z Version and integer Build.'
    exit 1
fi
# Xcode can cross-compile both slices on Intel; SwiftPM combines them with lipo.
# Keep one bundle identifier for both architectures and future updates.
build_args=(--disable-keychain --disable-netrc --disable-sandbox --product VoiceMemoArchiver -c release --arch arm64 --arch x86_64)
python3 scripts/prepare-subject-runtime.py
swift build "${build_args[@]}"
bin_path="$(swift build "${build_args[@]}" --show-bin-path)"
/usr/bin/lipo "$bin_path/VoiceMemoArchiver" -verify_arch arm64 x86_64
./scripts/build-icon.sh
build_folder="$(mktemp -d /private/tmp/voice-memo-archiver.XXXXXX)"
app_path="$build_folder/Voice Memo Archiver.app"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
cp "$bin_path/VoiceMemoArchiver" "$app_path/Contents/MacOS/VoiceMemoArchiver"
mkdir -p "$app_path/Contents/Helpers"
/usr/bin/ditto --norsrc .build/SubjectRuntime "$app_path/Contents/Helpers/SubjectRuntime"
/bin/rm "$app_path/Contents/Helpers/SubjectRuntime/manifest.json"
# Subject inference runs out of process, so its ggml symbols cannot collide with Whisper.
for runtime_library in "$app_path"/Contents/Helpers/SubjectRuntime/*.dylib; do
    /usr/bin/codesign --force --options runtime --sign "$signing_identity" "$runtime_library"
done
/usr/bin/codesign --force --options runtime --sign "$signing_identity" "$app_path/Contents/Helpers/SubjectRuntime/llama-completion"
cp .build/AppIcon.icns "$app_path/Contents/Resources/AppIcon.icns"
# The checksum-pinned Whisper XCFramework is dynamically linked. Embed and
# re-sign its universal macOS framework with our identity for library validation.
framework_source="$PWD/.build/artifacts/voice memo archiver/whisper/whisper.xcframework/macos-arm64_x86_64/whisper.framework"
/usr/bin/lipo "$framework_source/whisper" -verify_arch arm64 x86_64
mkdir -p "$app_path/Contents/Frameworks"
/usr/bin/ditto --norsrc "$framework_source" "$app_path/Contents/Frameworks/whisper.framework"
if ! /usr/bin/otool -l "$app_path/Contents/MacOS/VoiceMemoArchiver" | /usr/bin/grep -Fq 'path @executable_path/../Frameworks '; then
    /usr/bin/install_name_tool -add_rpath '@executable_path/../Frameworks' "$app_path/Contents/MacOS/VoiceMemoArchiver"
fi
/usr/bin/ditto --norsrc "$bin_path/VoiceMemoArchiver_VoiceMemoArchiver.bundle" "$app_path/Contents/Resources/VoiceMemoArchiver_VoiceMemoArchiver.bundle"
cat > "$app_path/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.voicememoarchiver.app</string>
<key>CFBundleName</key><string>Voice Memo Archiver</string>
<key>CFBundleDisplayName</key><string>Voice Memo Archiver</string>
<key>CFBundleExecutable</key><string>VoiceMemoArchiver</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleShortVersionString</key><string>0.0.0</string>
<key>CFBundleVersion</key><string>0</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $app_version" "$app_path/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $app_build" "$app_path/Contents/Info.plist"
# Certificate and private-key access stays in macOS codesign/Keychain.
# The default designated requirement is retained; no privacy checks are weakened.
/usr/bin/codesign --force --options runtime --sign "$signing_identity" "$app_path/Contents/Frameworks/whisper.framework"
/usr/bin/codesign --force --options runtime --sign "$signing_identity" --identifier local.voicememoarchiver.app "$app_path"
/usr/bin/codesign --verify --deep --strict --all-architectures "$app_path"
{
    print "Voice Memo Archiver $app_version — Build $app_build"
    print ''
    cat distribution/'Read Me First.txt'
} > "$build_folder/Read Me First.txt"
versioned_zip="$PWD/.build/Voice Memo Archiver-$app_version-build$app_build.zip"
# Pack the app and instructions at the ZIP root, with no extra enclosing folder.
/usr/bin/ditto -c -k --norsrc "$build_folder" "$versioned_zip"
cp "$versioned_zip" "$PWD/.build/Voice Memo Archiver.zip"
print -r -- "$build_folder" > "$PWD/.build/app-build-folder.txt"
print "Version: $app_version (Build $app_build)"
print "Versioned ZIP: $versioned_zip"
print "Architectures: $(/usr/bin/lipo -archs "$app_path/Contents/MacOS/VoiceMemoArchiver")"
print "Verified app: $app_path"
print "ZIP: $PWD/.build/Voice Memo Archiver.zip"
print 'Open its folder: open "$(cat .build/app-build-folder.txt)"'
print 'Drag Voice Memo Archiver.app to Applications, then open it.'
if [[ "$signing_identity" == "-" ]]; then
    print 'Ad hoc development signing: Full Disk Access may need re-enabling after replacement.'
else
    print 'Certificate signing selected. Keep this identity, bundle identifier and install path consistent across updates. This ZIP is not notarized.'
fi
