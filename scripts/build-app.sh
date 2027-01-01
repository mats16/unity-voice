#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/univo.app"
previous="$app"
if [[ ! -e "$app" && -d "$PWD/Unity Voice.app" ]]; then previous="$PWD/Unity Voice.app"; fi
identity=${CODE_SIGN_IDENTITY:-}
requirement=""
if [[ -d "$previous" && -z "$identity" ]]; then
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

swift build -c release --product univo
stage=$(mktemp -d "$PWD/.build/sign.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
next="$stage/univo.app"
mkdir -p "$next/Contents/MacOS" "$next/Contents/Resources"
cp Info.plist "$next/Contents/"
cp .build/release/univo "$next/Contents/MacOS/"
cp -R .build/release/univo_univo.bundle "$next/Contents/Resources/"
codesign --force --timestamp=none --sign "${identity:--}" "$next"
codesign --verify --deep --strict "$next"
if [[ -n "$requirement" ]]; then
    codesign --verify -R="$requirement" "$next"
fi
if [[ -d "$app" ]]; then
    swift -e 'import Darwin
        guard renamex_np(CommandLine.arguments[1], CommandLine.arguments[2], UInt32(RENAME_SWAP)) == 0
        else { perror("univo.app"); exit(1) }' "$next" "$app"
else
    mv "$next" "$app"
fi
echo "$app"
