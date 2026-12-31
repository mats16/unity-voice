#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 2 || "$1" != --profile || -z "$2" ]]; then
    echo 'Usage: scripts/markup.sh --profile NAME' >&2
    exit 2
fi
swift build -c release --product VoiceBench
out=$(mktemp -d .build/markup.XXXXXXXX)
echo "$out"
bench=(.build/release/VoiceBench --profile "$2" 1)
compare() {
    local suite=$1 model style
    shift
    local pids=() args=()
    for model in "${models[@]}"; do
        args=()
        for style in "$@"; do args+=("system.ai.${model}:low:en:$style"); done
        "${bench[@]}" "--$suite" "${args[@]}" > "$out/$model.$suite" &
        pids+=("$!")
    done
    for pid in "${pids[@]}"; do wait "$pid"; done
    cat "$out/"*."$suite" > "$out/markup-$suite.jsonl"
}
models=(gpt-6-luna claude-haiku-5-5 glm-5-3-flash gemini-3-8-flash gemini-3-7-flash
        gemini-4-argon gemini-4-hydrogen gemini-3-5-flash)
compare common plain both
models=(gpt-6-luna claude-haiku-5-5 glm-5-3-flash gemini-3-8-flash)
compare repairs plain instructions transcript both plainExamples xmlExamples
models=(gpt-6-luna)
compare holdout both plainExamples xmlExamples plainGuided xmlGuided
spec=system.ai.gpt-6-luna:low:en
styles=("$spec:both" "$spec:plainGuided" "$spec:xmlGuided")
"${bench[@]}" "${styles[@]}" > "$out/base" &
base=$!
"${bench[@]}" --validation "${styles[@]}" > "$out/validation" &
validation=$!
"${bench[@]}" --challenge "${styles[@]}" > "$out/challenge"
wait "$base"
wait "$validation"
cat "$out/base" "$out/validation" "$out/challenge" > "$out/markup-regression.jsonl"
styles=("$spec:plainFinal" "$spec:xmlFinal" "$spec:xmlContext" "$spec:xmlScoped")
pids=()
for suite in base validation challenge repairs holdout; do
    args=("${bench[@]}")
    if [[ "$suite" != base ]]; then args+=("--$suite"); fi
    "${args[@]}" "${styles[@]}" > "$out/$suite.final" &
    pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid"; done
cat "$out"/*.final > "$out/markup-final.jsonl"
python3 scripts/summary.py "$out"/*.jsonl
