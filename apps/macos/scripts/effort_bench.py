"""Run 32 identical Japanese inputs per supported model and requested effort."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import subprocess
import tempfile

# Accepted by system.ai in the 2026-12-31 capability check.
models = {
    "gemini-4-hydrogen": ["none", "minimal", "low", "medium"],
    "gemini-3-7-flash": ["low", "medium"],
    "gemini-4-argon": ["none", "minimal", "low", "medium"],
    "gemini-3-8-flash": ["low", "medium"],
    "gemini-3-5-flash": ["minimal", "low", "medium"],
    "gpt-6-luna": ["none", "low", "medium"],
    "glm-5-3-flash": ["minimal", "low", "medium"],
    "claude-haiku-5-5": ["none", "minimal", "low", "medium"],
}
suites = {"base": [], "challenge": ["--challenge"], "validation": ["--validation"]}


def run(job):
    model, suite = job
    specs = [f"system.ai.{model}:{level}:en:plainFinal" for level in models[model]]
    path = dest / f"{model}.{suite}"
    with path.open("xb") as out:
        subprocess.run([".build/release/VoiceBench", "--profile", args.profile, "1",
                        *suites[suite], *specs], stdout=out, check=True)
    return path


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--profile", required=True)
    args = parser.parse_args()
    subprocess.run(["swift", "build", "-c", "release", "--product", "VoiceBench"], check=True)
    dest = Path(tempfile.mkdtemp(prefix="effort-", dir=".build"))
    print(dest, flush=True)
    jobs = [(model, suite) for suite in suites for model in models]
    with ThreadPoolExecutor(10) as pool, (dest / "effort-cost.jsonl").open("xb") as out:
        for path in pool.map(run, jobs):
            out.write(path.read_bytes())
