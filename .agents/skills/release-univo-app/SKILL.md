---
name: release-univo-app
description: Prepare, notarize, verify or publish a univo macOS release on GitHub with a signed Sparkle update feed. Use for univo のリリース準備、配布、公証、公開後の確認.
---

# Release univo

Run from the repository root. Follow [AGENTS.md](../../../AGENTS.md) for testing and privacy. Keep the local app in place. Only publish when the user asks to publish or cut a release. A request to prepare or check a release stops before external writes unless it explicitly includes notarization.

## Prepare

1. Inspect the latest published stable release of `mats16/univo` and the changes from that tag to the intended commit. For the first release inspect the reachable history. Check for existing releases, drafts and tags at the proposed version. Never replace an existing release or move a tag.
2. In [Info.plist](../../../Info.plist) increment the short version for the user-visible changes and increase the integer build number above the last published build. Use the requested version when specified. Keep the bundle identifier, feed URL and public key stable.
3. Write `.build/release-notes.md` in Japanese and English. State what users can do, the minimum macOS version, installation or migration steps and any privacy changes. Check each claim against the diff. This file becomes the GitHub body and is embedded in the signed feed. Keep credentials and internal notes out.
4. Unset `VOICE_TEST_PROFILE` and `VOICE_TRANSLATION_PROFILE`. Run `swift test -c release` and any applicable checks from AGENTS.md. Review the diff and test summaries. Commit the intended changes and push the release commit before publishing. Use a clean worktree.

## Sign and notarize

Use the matching Developer ID Application identity from `security find-identity -v -p codesigning` and an existing Apple notarytool keychain profile. Set `CODE_SIGN_IDENTITY` and `NOTARY_PROFILE` to their names. The Sparkle signing account is `univo`. Never export or replace the private key.

Run [scripts/build-app.sh](../../../scripts/build-app.sh) with `--release`. It signs a Universal app, submits it to Apple, staples and validates the ticket, and generates the signed ZIP and feed. Save the output directory printed on success as `dir`. If Apple rejects the submission, use `xcrun notarytool log ID --keychain-profile "$NOTARY_PROFILE"` to inspect the cause. Check history before retrying an interrupted submission.

## Verify and publish

Review the version, target commit and both languages of the release notes. Run the [release script](scripts/publish.py) with the directory from the build. The first command verifies without publishing. Only run the second for an authorized publication.

```sh
python3 .agents/skills/release-univo-app/scripts/publish.py "$dir"
python3 .agents/skills/release-univo-app/scripts/publish.py "$dir" --publish
```

If publishing is interrupted, inspect the remote tag and release before retrying. To recheck a published release, use the matching commit and build directory. Run the same script with `--verify-live` to compare the tagged feed and ZIP with the local files. For the latest release it also checks the feed URL that the app uses. Do not publish again. Report the release URL, commit, version, build, signature and download checks, and which in-app update paths you exercised.
