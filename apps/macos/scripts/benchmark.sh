#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 2 || "$1" != --profile || -z "$2" ]]; then
    echo 'Usage: scripts/benchmark.sh --profile NAME' >&2
    exit 2
fi
swift build -c release --product VoiceBench
out=$(mktemp -d .build/bench.XXXXXXXX)
echo "$out"
bench=(.build/release/VoiceBench --profile "$2" 1)
models=(gpt-6-luna claude-haiku-5-5 glm-5-3-flash gemini-3-8-flash gemini-3-7-flash
        gemini-4-argon gemini-4-hydrogen gemini-3-5-flash)
pids=()
for model in "${models[@]}"; do
    (
        pair=("system.ai.$model:low:en:both" "system.ai.$model:low:ja:both")
        "${bench[@]}" "${pair[@]}" > "$out/$model.base"
        "${bench[@]}" --validation "${pair[@]}" > "$out/$model.validation"
    ) &
    pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid"; done
cat "$out"/*.base > "$out/xml.jsonl"
cat "$out"/*.validation > "$out/xml-validation.jsonl"
pids=()
for spec in gpt-6-luna:none claude-haiku-5-5:medium glm-5-3-flash:medium gemini-3-8-flash:medium \
            gemini-3-7-flash:medium gemini-4-argon:minimal gemini-4-hydrogen:minimal; do
    "${bench[@]}" --validation "system.ai.${spec}:en:both" "system.ai.${spec}:ja:both" > "$out/${spec%:*}.alt" &
    pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid"; done
cat "$out"/*.alt > "$out/xml-effort.jsonl"
"${bench[@]}" system.ai.gemini-4-argon:minimal:en:both > "$out/xml-argon.jsonl"
"${bench[@]}" --challenge system.ai.gpt-6-luna:low:en:both system.ai.gpt-6-luna:low:ja:both \
    system.ai.gemini-3-8-flash:low:ja:both system.ai.gemini-4-argon:minimal:en:both > "$out/xml-challenge.jsonl"
python3 scripts/summary.py "$out"/*.jsonl
