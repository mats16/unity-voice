import argparse
import base64
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from scene_decision import CHOICES, INSTRUCTIONS

questions = {"scene": {"type": "choice", "instructions": INSTRUCTIONS, "criteria": CHOICES}}


def classify(profile, method, text, png):
    if method == "openjev":
        route = "/ai-gateway/typesafe/v1/systemone"
        body = {"model": "system.ai.openjev-qwen35-4b", "state": text}
    else:
        route = "/api/2.0/ai-functions/ai-decide"
        part = {"type": "text", "text": text}
        if method == "decide_image":
            part = {"type": "image", "image_url": "data:image/png;base64," + base64.b64encode(png).decode()}
        body = {"options": {"version": "2.0"}, "state": [part]}
    raw = subprocess.run(
        ["databricks", "api", "post", route, "--profile", profile, "--json", "@/dev/stdin", "-o", "json"],
        input=json.dumps(dict(body, questions=questions)), text=True, stdout=subprocess.PIPE, check=True, timeout=60,
    )
    response = json.loads(raw.stdout)
    result = response if method == "openjev" else response["response"]
    answer = result["answers"]["scene"]
    label = answer["choice"]
    scores = answer["probabilities"]
    if answer["type"] != "choice" or scores.keys() != questions["scene"]["criteria"].keys() or label not in scores:
        raise ValueError("Unexpected decision")
    if not all(0 <= p <= 1 for p in scores.values()) or scores[label] != max(scores.values()):
        raise ValueError("Unexpected probabilities")
    return {"choice": label if scores[label] >= 0.8 else "unknown", "raw": label,
            "scores": scores, "confidence": answer["confidence"]}


parser = argparse.ArgumentParser(description="Send 12 synthetic windows to Databricks for 36 paid decisions.")
parser.add_argument("--profile", required=True)
parser.add_argument("--detail", action="store_true", help="16 synthetic windows, detailed image choice only")
parser.add_argument("--threads", action="store_true", help="Synthetic Slack replies and channel controls, image choice only")
args = parser.parse_args()
if args.threads:
    args.detail = True
if args.detail:
    questions["scene"] = {
        "type": "choice",
        "instructions": INSTRUCTIONS + " Locate the caret or focused outline. A visible side panel alone does not imply focus.",
        "criteria": {
            "mail": "Email body including replies",
            "channel": "Message addressed to a whole chat channel, not a reply",
            "dm": "Private conversation with a person, direct message",
            "thread": "Chat reply in the thread pane of a channel",
            "body": "Main document page, including when a review sidebar is visible",
            "comment": "Reply inside the review/comment sidebar of a document",
            "notes": "Note-taking app, meeting notes or checklist",
            "unknown": "Search, terminal, issue tracker, other apps or uncertain focus",
        },
    }
if args.threads:
    questions["scene"]["instructions"] += (
        " In Slack, use the blue caret and blue border to identify which composer is active. "
        "Choose thread for the reply box in the Thread pane and channel for the main message box."
    )
if not args.profile.strip():
    parser.error("A profile is required")
with tempfile.TemporaryDirectory() as tmp:
    env = {k: v for k, v in os.environ.items() if not k.startswith("VOICE_")}
    if args.detail:
        env["VOICE_THREAD_FIXTURES" if args.threads else "VOICE_DETAIL"] = "1"
    subprocess.run(["swift", "test", "-c", "release", "--filter",
                    "renderThreadFixtures" if args.threads else "renderSceneFixtures"],
                   cwd=Path(__file__).resolve().parents[1], env=dict(env, VOICE_SCENE_DIR=tmp),
                   stdout=sys.stderr, check=True)
    directory = Path(tmp)
    for i, case in enumerate(json.loads((directory / "manifest.json").read_text())):
        png = (directory / f"{i}.png").read_bytes()
        row = {"id": i, "expected": case["expected"]}
        if args.detail and not args.threads:
            row["expected"] = "mail mail mail channel dm thread body notes body unknown unknown unknown body comment dm channel".split()[i]
        for method in (["decide_image"] if args.detail else ["openjev", "decide_text", "decide_image"]):
            row[method] = classify(args.profile, method, "" if args.threads else "\n".join(case["lines"]), png)
        print(json.dumps(row, allow_nan=False), flush=True)
