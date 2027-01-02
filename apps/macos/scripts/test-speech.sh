#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -f "$dir/sample.aiff" "$dir/sample.caf" "$dir/english.aiff"; rmdir "$dir"' EXIT
say -v Kyoko -o "$dir/sample.aiff" 'えーと、明日の打ち合わせは、3時、いや、4時からお願いします。'
afconvert -f caff -d LEI16@16000 -c 1 "$dir/sample.aiff" "$dir/sample.caf"
say -v Samantha -o "$dir/english.aiff" 'Please move the meeting to tomorrow morning.'
VOICE_TEST_ENGLISH="$dir/english.aiff" VOICE_TEST_AUDIO="$dir/sample.caf" swift test -c release
