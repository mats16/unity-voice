#!/usr/bin/env python3
import argparse
import json
import os
import plistlib
import re
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

REPO = "mats16/unity-voice"
BASE = f"https://github.com/{REPO}/releases"
INFO_PLIST = "apps/macos/Info.plist"
NS = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def release_base(tag):
    # The signed v1.1.0 feed predates the repository rename.
    return "https://github.com/mats16/univo/releases" if tag == "v1.1.0" else BASE


def release_info(tag):
    tree = json.loads(output("gh", "api", f"repos/{REPO}/git/trees/{tag}?recursive=1"))
    require(not tree["truncated"], f"Incomplete file list for {tag}")
    entries = {entry["path"]: entry["sha"] for entry in tree["tree"]}
    path = INFO_PLIST if INFO_PLIST in entries else "Info.plist"
    require(path in entries, f"Missing Info.plist in {tag}")
    raw = output("gh", "api", f"repos/{REPO}/git/blobs/{entries[path]}", "-H", "Accept: application/vnd.github.raw+json")
    return plistlib.loads(raw.encode())


def verify_app(root, info):
    app = root / (info["CFBundleName"] + ".app")
    require(plistlib.loads((app / "Contents/Info.plist").read_bytes()) == info, "Wrong app metadata")
    output("codesign", "--verify", "--deep", "--strict", app)
    output("xcrun", "stapler", "validate", app)
    output("spctl", "--assess", "--type", "execute", app)


def verify(directory, tmp, version, info):
    feed = directory / "appcast.xml"
    archive = directory / f"univo-{version}.dmg"
    data, _, footer = feed.read_bytes().rpartition(b"<!-- sparkle-signatures:\n")
    match = re.fullmatch(rb"edSignature: (\S+)\nlength: (\d+)\n-->\s*", footer)
    require(match and int(match[2]) == len(data), "Missing or invalid Sparkle signature block")
    channel = ET.fromstring(data).find("channel")
    require(channel.findtext(NS + "bundleIdentifier") == info["CFBundleIdentifier"], "Wrong feed bundle ID")
    item, = channel.findall("item")
    enclosure = item.find("enclosure")
    require(item.findtext(NS + "version") == info["CFBundleVersion"] and
            item.findtext(NS + "shortVersionString") == version, "Wrong feed version")
    require(enclosure.get("url") == f"{BASE}/download/v{version}/{archive.name}" and
            int(enclosure.get("length")) == archive.stat().st_size, "Wrong archive URL or size")
    signed = tmp / "signed.xml"
    signed.write_bytes(data)
    output("swift", Path(__file__).with_name("verify.swift"), info["SUPublicEDKey"],
           signed, match[1].decode(), archive, enclosure.attrib[NS + "edSignature"])
    output("codesign", "--verify", "--strict", archive)
    output("xcrun", "stapler", "validate", archive)
    output("spctl", "--assess", "--type", "open", "--context", "context:primary-signature", archive)
    mount = tmp / "image"
    output("hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", mount, archive)
    try:
        require(os.readlink(mount / "Applications") == "/Applications", "Wrong Applications link")
        verify_app(mount, info)
    finally:
        output("hdiutil", "detach", mount)
    return feed, archive


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--publish", action="store_true")
    mode.add_argument("--verify-live", action="store_true")
    args = parser.parse_args()
    directory = args.directory
    info_path = Path(INFO_PLIST)
    if args.verify_live and not info_path.exists():
        info_path = Path("Info.plist")
    info = plistlib.loads(info_path.read_bytes())
    version = info["CFBundleShortVersionString"]
    tag = f"v{version}"
    head = output("git", "rev-parse", "HEAD")
    require((directory / "commit").read_text().strip() == head, "Build does not match HEAD")
    require(info["SUFeedURL"] == f"{BASE}/latest/download/appcast.xml", "Unexpected update feed")
    with tempfile.TemporaryDirectory() as temp:
        tmp = Path(temp)
        feed, archive = verify(directory, tmp, version, info)
        print(f"Verified {tag} build {info['CFBundleVersion']} at {head}", flush=True)
        if args.publish:
            require(not output("git", "status", "--porcelain"), "Dirty worktree")
            require(output("gh", "repo", "view", "--json", "nameWithOwner", "--jq", ".nameWithOwner") == REPO,
                    "Wrong repository")
            require(head in output("git", "ls-remote", "--heads", "origin").split(), "Push HEAD first")
            require(not output("git", "ls-remote", "origin", f"refs/tags/{tag}"), "Tag exists")
            pages = json.loads(output("gh", "api", "--paginate", "--slurp", f"repos/{REPO}/releases?per_page=100"))
            releases = [release for page in pages for release in page]
            require(all(r["tag_name"] != tag for r in releases), "Release or draft exists")
            if any(not r["draft"] and not r["prerelease"] for r in releases):
                latest = output("gh", "api", f"repos/{REPO}/releases/latest", "--jq", ".tag_name")
                previous = release_info(latest)
                require(previous["SUFeedURL"] == f"{release_base(latest)}/latest/download/appcast.xml",
                        f"Unexpected update feed in {latest}")
                for key in ("CFBundleIdentifier", "SUPublicEDKey"):
                    require(info[key] == previous[key], f"Changed {key} since {latest}")
                require(int(info["CFBundleVersion"]) > int(previous["CFBundleVersion"]), "Increase CFBundleVersion")
            notes = archive.with_suffix(".md")
            body = notes.read_text().strip()
            require(body and body == ET.parse(feed).findtext("channel/item/description", "").strip(),
                    "Check release notes")
            print(output("gh", "release", "create", tag, archive, feed, "-R", REPO, "--target", head,
                         "--title", f"Univo {version}", "--notes-file", notes, "--latest"))
        if args.publish or args.verify_live:
            require(output("gh", "api", f"repos/{REPO}/commits/{tag}", "--jq", ".sha") == head, "Wrong tag")
            downloads = [(path, f"{BASE}/download/{tag}/{path.name}") for path in (feed, archive)]
            if args.publish or output("gh", "api", f"repos/{REPO}/releases/latest", "--jq", ".tag_name") == tag:
                downloads.append((feed, info["SUFeedURL"]))
            for path, url in downloads:
                output("curl", "-fsSL", "--retry", "3", url, "-o", tmp / path.name)
                output("cmp", path, tmp / path.name)
            print(f"Verified public downloads at {BASE}/tag/{tag}")


if __name__ == "__main__":
    main()
