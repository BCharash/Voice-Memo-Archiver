#!/bin/zsh
# Build and replace this app only. Refuse to interrupt a running export.
set -eu
cd "${0:A:h}/.."
install_dir="${VOICE_MEMO_INSTALL_DIR:-/Applications}"
installed_app="$install_dir/Voice Memo Archiver.app"
ensure_app_closed() {
    local check_status
    if /usr/bin/pgrep -f '/Voice Memo Archiver.app/Contents/MacOS/VoiceMemoArchiver' >/dev/null; then
        print -u2 'Quit Voice Memo Archiver with ⌘Q first, after any export has finished. Then run this command again.'
        return 1
    else
        check_status=$?
        if (( check_status != 1 )); then
            print -u2 'Cannot check whether the app is running. Nothing will be replaced.'
            return 1
        fi
    fi
}
ensure_app_closed
if [[ ! -d "$install_dir" || ! -w "$install_dir" ]]; then
    print -u2 "Cannot write to $install_dir. Use the Finder installation method or choose a writable VOICE_MEMO_INSTALL_DIR."
    exit 1
fi
if [[ -L "$installed_app" ]]; then
    print -u2 'The installed app is a symbolic link; use the Finder installation method.'
    exit 1
fi
if [[ -e "$installed_app" ]]; then
    existing_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$installed_app/Contents/Info.plist")
    if [[ "$existing_id" != 'local.voicememoarchiver.app' ]]; then
        print -u2 'A different app occupies this path; nothing was replaced.'
        exit 1
    fi
fi
./scripts/build-app.sh
built_folder="$(cat .build/app-build-folder.txt)"
built_app="$built_folder/Voice Memo Archiver.app"
/usr/bin/codesign --verify --deep --strict --all-architectures "$built_app"
# Stage beside the installed app so final moves stay on the same volume.
stage="$(mktemp -d "$install_dir/.voice-memo-update.XXXXXX")"
previous="$stage/Previous.app"
new_installed=0
finished=0
cleanup() {
    if (( ! finished )); then
        if (( new_installed )); then /bin/rm -rf "$installed_app"; fi
        if [[ -d "$previous" ]]; then
            if [[ -e "$installed_app" ]]; then
                print -u2 "Installation was interrupted. Previous app retained at: $previous"
                return
            fi
            if ! /bin/mv "$previous" "$installed_app"; then
                print -u2 "Could not restore automatically. Your previous app is at: $previous"
                return
            fi
        fi
    fi
    /bin/rm -rf "$stage"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
/usr/bin/ditto --norsrc "$built_app" "$stage/Voice Memo Archiver.app"
/usr/bin/codesign --verify --deep --strict --all-architectures "$stage/Voice Memo Archiver.app"
# Check again after building in case the app was opened while we waited.
ensure_app_closed
if [[ -e "$installed_app" ]]; then /bin/mv "$installed_app" "$previous"; fi
/bin/mv "$stage/Voice Memo Archiver.app" "$installed_app"
new_installed=1
/usr/bin/codesign --verify --deep --strict --all-architectures "$installed_app"
finished=1
print "Updated: $installed_app"
if [[ "${VOICE_MEMO_NO_OPEN:-0}" != '1' ]]; then /usr/bin/open "$installed_app"; fi
