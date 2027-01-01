# univo

macOS 26 以降向けの音声入力・翻訳アプリ。Swift 6.2 以降と macOS 26 以降の SDK を使う。

## 変更先

- `Sources/VoiceCore/`：音声認識、Databricks CLI 連携、Unity Gateway へのリクエスト。テストは `Tests/VoiceCoreTests/`。
- `Sources/univo/`：録音から入力までの状態管理、ショートカット、設定、セットアップツアー。テストは `Tests/univoTests/`。
- `Sources/VoiceBench/` と `scripts/`：ベンチマークと集計。`Results/` は測定時点の記録なので、現行の既定値の根拠にしない。
- 操作やデータの扱いを変えたら、ユーザー向けの `README.md` も更新する。

## 守ること

- 音声は Mac 上で認識し、終了・キャンセル時に一時ファイルを削除する。音声や選択中の文字は送信しない。
- 文字起こしと整文・翻訳の指示は、ユーザーが選んだ接続先にだけ送る。プロファイルの接続先が変わったら再選択を求める。トークンはアプリに保存しない。
- 自動入力の直前に、録音開始時と同じアプリ・入力欄・選択範囲・選択内容か確認する。挿入結果が不明なら再試行しない。クリップボードへの書き込みは明示的なコピー操作に限る。

## 確認

実際の推論には料金が発生する。ユーザーが実行とプロファイルを指定した場合を除き、次の変数を解除してから確認する。

```sh
unset VOICE_TEST_PROFILE VOICE_TRANSLATION_PROFILE
swift test -c release
```

- 音声認識の変更時は `./scripts/test-speech.sh` で日英の合成音声を確認する。
- ツアーや設定の変更時は、空のディレクトリを `VOICE_UI_DIR` に指定し、`swift test -c release --filter renderScreens` で出力した画像を目視確認する。
- アプリ本体の動作確認には `./scripts/build-app.sh` を使う。既存の `univo.app` を置き換えるため、署名の検証を省略しない。
