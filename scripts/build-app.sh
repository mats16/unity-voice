#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/Univo.app"
identity=${CODE_SIGN_IDENTITY:-}
requirement=""
if [[ $# -gt 1 || ( $# == 1 && $1 != --release ) ]]; then
    echo "Usage: $0 [--release]" >&2
    exit 1
fi
previous="$app"
if [[ ! -d "$previous" ]]; then previous="$PWD/Unity Voice.app"; fi
if [[ ! -d "$previous" ]]; then previous="$PWD/univo.app"; fi
if [[ $# == 0 && -d "$previous" && -z "$identity" ]]; then
    # Never silently replace a certificate-signed app with an ad-hoc build.
    signature=$(codesign -dvv "$previous" 2>&1)
    if ! grep -q '^Signature=adhoc$' <<<"$signature"; then
        identity=$(sed -n '/^Authority=/{s/^Authority=//;p;q;}' <<<"$signature")
        requirement=$(codesign -dr- "$previous" 2>&1 | sed -n 's/^designated => //p')
        if [[ -z "$identity" || -z "$requirement" ]]; then
            echo "既存の署名を確認できません。CODE_SIGN_IDENTITY を指定してください。" >&2
            exit 1
        fi
    fi
fi

if [[ ${1:-} == --release ]]; then
    : "${CODE_SIGN_IDENTITY:?Developer ID Application の署名 ID を指定してください}"
    : "${NOTARY_PROFILE:?notarytool のキーチェーンプロファイルを指定してください}"
    if [[ -n $(git status --porcelain) || ! -s .build/release-notes.md ]]; then
        echo "変更をコミットし、.build/release-notes.md にリリースノートを用意してください。" >&2
        exit 1
    fi
    commit=$(git rev-parse HEAD)
    swift build -c release --product UnityVoice --arch arm64 --arch x86_64
    for arch in arm64 x86_64; do lipo .build/release/UnityVoice -verify_arch "$arch"; done
    sign=(--force --timestamp --options runtime --sign "$identity")
else
    swift build -c release --product UnityVoice
    sign=(--force --timestamp=none --sign "${identity:--}")
fi
stage=$(mktemp -d "$PWD/.build/sign.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
next="$stage/Univo.app"
mkdir -p "$next/Contents/MacOS" "$next/Contents/Resources"
cp Info.plist "$next/Contents/"
cp AppIcon.icns "$next/Contents/Resources/"
cp LICENSE "$next/Contents/Resources/LICENSE.txt"
cp .build/release/UnityVoice "$next/Contents/MacOS/Univo"
cp -R .build/release/UnityVoice_UnityVoice.bundle "$next/Contents/Resources/"
sparkle=.build/artifacts/sparkle/Sparkle
cp "$sparkle/LICENSE" "$next/Contents/Resources/Sparkle-LICENSE.txt"
framework="$next/Contents/Frameworks/Sparkle.framework"
ditto .build/release/Sparkle.framework "$framework"
for component in "$framework"/Versions/Current/{XPCServices/*.xpc,Autoupdate,Updater.app} "$framework"; do
    codesign "${sign[@]}" "$component"
done
if [[ ${1:-} == --release ]]; then
    codesign "${sign[@]}" --entitlements scripts/UnityVoice.entitlements "$next"
else
    codesign "${sign[@]}" "$next"
fi
codesign --verify --deep --strict "$next"
if [[ ${1:-} == --release ]]; then
    version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
    if [[ $("$sparkle/bin/generate_keys" --account unity-voice -p) != "$(plutil -extract SUPublicEDKey raw Info.plist)" ]]; then
        echo "Sparkle の署名鍵と公開鍵が一致しません。" >&2
        exit 1
    fi
    ditto -c -k --keepParent --norsrc "$next" "$stage/submit.zip"
    xcrun notarytool submit "$stage/submit.zip" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$next"
    xcrun stapler validate "$next"
    spctl --assess --type execute --verbose "$next"
    output=$(mktemp -d "$PWD/.build/v$version.XXXXXXXX")
    dmg="$output/univo-$version.dmg"
    mkdir "$stage/image"
    mv "$next" "$stage/image/"
    ln -s /Applications "$stage/image/Applications"
    hdiutil create -volname "Univo" -srcfolder "$stage/image" -format UDZO "$dmg"
    codesign --timestamp --sign "$identity" "$dmg"
    xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
    cp .build/release-notes.md "$output/univo-$version.md"
    "$sparkle/bin/generate_appcast" --account unity-voice --embed-release-notes \
        --full-release-notes-url https://github.com/mats16/unity-voice/releases \
        --download-url-prefix "https://github.com/mats16/unity-voice/releases/download/v$version/" "$output"
    test -s "$output/appcast.xml"
    echo "$commit" > "$output/commit"
    echo "$output"
    exit 0
fi
if [[ -n "$requirement" ]]; then
    codesign --verify -R="$requirement" "$next"
fi
if [[ -d "$app" ]]; then
    swift -e 'import Darwin
        guard renamex_np(CommandLine.arguments[1], CommandLine.arguments[2], UInt32(RENAME_SWAP)) == 0
        else { perror("Univo.app"); exit(1) }' "$next" "$app"
else
    mv "$next" "$app"
fi
echo "$app"
