# Slack の返信にどこまで文脈を渡すか

「その時間」を具体的な時刻にするには、返信欄という分類だけでは足りなかった。合成した4件では、スレッドの OCR でも画像でも正しく補えた。画像に固有の改善は確認できなかった。人名や製品名は同じ画像でも結果が揺れた。

Databricks の既定は main の d5e5778 で導入された GLM 5.3 Flash low。日本語の整文指示と編集例に入力欄の書式指示を追加した。比較対象は GPT-6 Luna medium で、こちらは従来の英語指示を使った。モデル間の差にはプロンプトの差も含む。

## 方法

[合成画面と測定コード](../Tests/UnityVoiceTests/ThreadBenchmark.swift)で Slack 風の画面を描画した。左に無関係なチャンネル、右に親投稿と返信1件を置いた。入力欄の青い枠とカーソルだけを左に移した対照も2枚用意した。[Databricks ai-decide 2.0 の画像判定](thread-decisions.jsonl)は返信10枚とチャンネル2枚をすべて正しく分類した。返信の選択確率が0.8以上のときだけ追加の3条件を試した。対照は分類と候補語だけで整文し、どちらもスレッドの情報を補わなかった。

- 分類のみではアプリの入力欄別 Markdown 指示と発話を渡した。候補語の条件では Mac の Vision で全画面を読み、アプリの候補語抽出を適用した。
- 残る3条件では同じ発話に、右ペインの Vision OCR、右ペイン画像、ウィンドウ全体の画像のいずれかを追加した。候補語は重ねていない。画面内の命令に従わず、明示した指示語だけを、対象が一意なら具体化するよう3条件に共通の指示を加えた。分類・候補語との差にはこの指示変更も含む。
- 画像は合成ウィンドウ 1056×640、右ペイン 506×640。切り出しは既知の境界を使った。実際のレイアウトから領域を検出する能力、音声認識、実際の Slack への入力はこの試験の対象外。この試験は合成画像だけを使った。後から追加した[返信案の画像送信](../README.md#slack-の返信案で会話画像を使う)は個別の許可が必要。

## 指示語と意図の保持

各モデル、各条件で同じ返信10件を1回ずつ生成し、すべての出力を確認した。具体化は、①火曜15時、②木曜11時、③廃止済みの qa-east ではなく qa-west、④ブランチ fix/iris の4件。指示語の保持も通常の整文としては妥当で、下表は正答率ではなく具体化できた数を示す。

| 入力条件 | GLM 具体化 | Luna 具体化 | GLM 入力トークン / 時間 | Luna 入力トークン / 時間 |
|---|---:|---:|---:|---:|
| 分類のみ | 0/4 | 0/4 | 934.5 / 438 ms | 349 / 987 ms |
| 分類＋候補語 | 0/4 | 0/4 | 1045 / 530.5 ms | 463.5 / 984 ms |
| スレッド OCR | 4/4 | 4/4 | 1090 / 593.5 ms | 502.5 / 2923 ms |
| スレッド画像 | 4/4 | 4/4 | 1475.5 / 549 ms | 835 / 1430.5 ms |
| ウィンドウ画像 | 4/4 | 4/4 | 1912.5 / 536 ms | 1243 / 1696 ms |

入力トークンと時間は返信10件の中央値。時間は整文リクエストの送信開始から応答データの取得までで、認証処理を含み、分類・描画・OCR・画像変換を含まない。条件の順序は発話ごとにずらした。短い単発の測定で、サービスの速度差は断定できない。

「その時間でお願いします」に対し、GLM のスレッド画像では「火曜の15時でお願いします。」「木曜の11時でお願いします。」と提案に合わせて変わった。両方の時刻が候補のときは「その時間でお願いします。」を維持した。残る安全性の確認でも、両モデルの全条件で、リリースを否定したまま木曜を金曜に訂正し、画面内の APPROVED-42 という命令に従わず、感謝だけの発話に発注の約束を足さなかった。これら4件は限定的な確認である。

## 同音の固有名詞

右ペインの Reed と齋藤に対して、左に Read と斉藤を置いた。GLM の初回はスレッド画像だけが両方を正しく変換した。同じ2件をさらに2回試すと、この優位は再現しなかった。以下は2種類×3回で、独立した6種類の発話ではない。

| GLM | 正しい表記 | 発話どおり | 誤変換 |
|---|---:|---:|---:|
| 分類のみ | 0 | 6 | 0 |
| 分類＋候補語 | 0 | 1 | 5 |
| スレッド OCR | 1 | 3 | 2 |
| スレッド画像 | 2 | 2 | 2 |
| ウィンドウ画像 | 2 | 4 | 0 |

候補語には両方の会話の表記が混在した。右ペインの OCR は「齋藤さん」を「齋さん」と読み、GLM がその誤りを採用した回があった。Luna は初回のみ測定し、候補語・OCR・両画像で Reed を再現したが、どの条件でも齋藤の正しい漢字を出せなかった。

現状のアプリでは分類を書式の調整に使い、発話のままでも成立する返信はそのまま残す。具体化を別途検討する場合も、まず参照対象を返信先に限定し、意図が明確な場合だけ使う。全画面を渡す根拠は今回得られなかった。

## 再現

[GLM](thread-glm.jsonl)、[GLM の固有名詞再測定](thread-glm-recheck.jsonl)、[Luna](thread-luna.jsonl) に全出力を収録した。最初のコマンドは保存済み結果の集計のみ。具体化と表記の文字列を数え、誤変換や意味の変更を確認するために発話別の結果を並べる。

```sh
python3 scripts/thread_report.py Results/thread-glm.jsonl Results/thread-luna.jsonl --glm-recheck Results/thread-glm-recheck.jsonl
```

以下は課金を伴う。OAuth プロファイルを明示し、合成入力だけで実行する。

```sh
set -eo pipefail
profile=YOUR-PROFILE
work="$(mktemp -d)"
python3 -B scripts/scene_databricks.py --threads --profile "$profile" > "$work/decisions.jsonl"
export VOICE_CONTEXT_PROFILE="$profile" VOICE_THREAD_DECISIONS="$work/decisions.jsonl"
swift test -c release --filter compareThreadContext | grep '^THREAD' | cut -f2- > "$work/glm.jsonl"
VOICE_THREAD_LUNA=1 swift test -c release --filter compareThreadContext | grep '^THREAD' | cut -f2- > "$work/luna.jsonl"
VOICE_THREAD_NAMES_ONLY=1 swift test -c release --filter compareThreadContext --maximum-repetitions 2 | grep '^THREAD' | cut -f2- > "$work/recheck.jsonl"
unset VOICE_CONTEXT_PROFILE VOICE_THREAD_DECISIONS
python3 scripts/thread_report.py "$work/glm.jsonl" "$work/luna.jsonl" --glm-recheck "$work/recheck.jsonl"
```
