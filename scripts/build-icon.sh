#!/bin/zsh
# Convert the supplied artwork to native macOS icon sizes without altering it.
set -eu
cd "${0:A:h}/.."
source_icon="$PWD/Sources/VoiceMemoArchiver/Resources/VoiceMark.png"
pixels_w="$(/usr/bin/sips -g pixelWidth "$source_icon" | /usr/bin/awk '$1 == "pixelWidth:" { print $2 }')"
pixels_h="$(/usr/bin/sips -g pixelHeight "$source_icon" | /usr/bin/awk '$1 == "pixelHeight:" { print $2 }')"
if [[ "$pixels_w" != "$pixels_h" || "$pixels_w" -lt 1024 ]]; then
    print -u2 'VoiceMark.png must be square and at least 1024 pixels wide.'
    exit 1
fi
mkdir -p .build
icon_work="$(mktemp -d /private/tmp/voice-memo-icon.XXXXXX)"
trap '/bin/rm -rf "$icon_work"' EXIT
iconset="$icon_work/AppIcon.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    /usr/bin/sips -z "$size" "$size" "$source_icon" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    retina=$((size * 2))
    /usr/bin/sips -z "$retina" "$retina" "$source_icon" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
/usr/bin/iconutil -c icns "$iconset" -o "$icon_work/AppIcon.icns"
if [[ ! -s "$icon_work/AppIcon.icns" ]]; then
    print -u2 'Icon conversion did not produce an ICNS file.'
    exit 1
fi
cp "$icon_work/AppIcon.icns" "$PWD/.build/AppIcon.icns"
print 'AppIcon.icns generated with standard and Retina sizes.'
