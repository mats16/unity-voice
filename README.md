# Univo

Univo は音声入力、翻訳、AI 作文のためのアプリです。現在は macOS 26 以降で使えます。音声は Mac 上で文字に変換し、整文や翻訳には利用者が選んだ Databricks または ChatGPT を使います。

[Mac 版をダウンロード](https://github.com/mats16/unity-voice/releases/latest) · [インストールと使い方](apps/macos/README.md) · [データの扱い](apps/macos/README.md#データの扱い)

## リポジトリ構成

各 OS 向けのアプリと公開サイトを `apps/` 配下にまとめます。

| 成果物 | 配置先 | 状態 |
|---|---|---|
| macOS | [apps/macos](apps/macos/) | Swift パッケージ。計測ツールと[検証結果](apps/macos/Results/README.md)もここにあります。 |
| iOS | `apps/ios/` | 計画中。実装はまだありません。 |
| Android | `apps/android/` | 計画中。実装はまだありません。 |
| 公開サイト | [apps/site](apps/site/) | GitHub Pages で配信する静的サイトです。 |

`VoiceCore` は Mac のマイク制御や CLI 起動を含むため、macOS 版に置きます。複数のアプリで使うコードができたら、その部分だけを `packages/` に切り出します。

## macOS 版をビルドする

Swift 6.2 以降と macOS 26 以降の SDK が必要です。リポジトリのルートから実行します。

```sh
cd apps/macos
unset VOICE_TEST_PROFILE VOICE_TRANSLATION_PROFILE VOICE_CONTEXT_PROFILE
swift test -c release
./scripts/build-app.sh
```

アプリの出力先はリポジトリ直下の `Univo.app` です。署名と追加のテストについては [macOS 版のビルドと確認](apps/macos/README.md#ビルドと確認) を参照してください。

## ライセンス

Univo は [MIT ライセンス](LICENSE) で配布しています。
