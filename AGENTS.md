# Unity Voice

Unity Voice is a dictation and translation app for macOS 26+. Use Swift 6.2+ and the macOS 26 SDK or later.

## Where to make changes

- `Sources/VoiceCore/`: speech recognition, Databricks CLI integration, and Unity Gateway requests. Tests: `Tests/VoiceCoreTests/`.
- `Sources/UnityVoice/`: recording through text insertion, shortcuts, settings, and the setup tour. Tests: `Tests/UnityVoiceTests/`.
- `Sources/VoiceBench/` and `scripts/`: benchmarks and reports. `Results/` contains historical measurements, not the current app defaults.
- Update the user-facing `README.md` when changing user interactions or data handling.

## Privacy and text insertion

- Recognize speech on the Mac. Delete temporary audio files on completion or cancellation. Never send audio or selected text off the device.
- Send the transcript and editing or translation instructions only to the user-selected endpoint. Only when the user enables Deep Context, include bounded spelling candidates from the verified input window. Never send the full window or OCR transcript. The only image exception is an explicitly requested Slack thread draft with separate, default-off consent for the selected Databricks workspace and model. Send only the verified conversation crop above the reply editor, excluding the draft and other panes. If verification fails, omit the image. Do not persist images, include them in logs or send them to another provider. If the profile points to a different endpoint, require the user to select it again. Do not store tokens in the app.
- Immediately before automatic insertion, verify that the app, input field, selection range, and selected text still match the start of recording. Never retry an unconfirmed insertion. Write to the clipboard only when the user explicitly chooses Copy.

## Verification

Live inference incurs charges. Unless the user requests it and specifies a profile, clear the inference profiles in the shell used for testing:

```sh
unset VOICE_TEST_PROFILE VOICE_TRANSLATION_PROFILE VOICE_CONTEXT_PROFILE
swift test -c release
```

- Speech recognition: run `./scripts/test-speech.sh` with synthetic Japanese and English speech.
- Tour or settings UI: set `VOICE_UI_DIR` to an empty directory, run `swift test -c release --filter renderScreens`, and inspect the images.
- Manual app checks: build with `./scripts/build-app.sh`. It replaces the existing `Unity Voice.app`, so keep its signature checks intact.
