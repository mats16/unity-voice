# 音声入力の整文比較

## 拡張版の検証データ

2027年1月2日に、アプリの推奨設定で2,100入力を各案1回ずつ測定しました。[用途別の再調整と再測定](prompt-retuned.md)には現在の指示による結果、[初回の比較](prompt-comparison.md)には調整前の結果があります。

日英中の合成データを使います。件数はモデルや反復の数を含みません。同じ内容でも翻訳先や入力欄が異なれば別の入力です。対照例は一部の語や条件を共有するため、独立した発話の標本ではありません。Apple Speech で認識した日本語36文は別枠のままです。

| 用途 | 従来 | 拡張版（従来分を含む） | 拡張版の入力数 |
|---|---:|---:|---:|
| [整文](../Tests/VoiceCoreTests/DictationBenchmark.swift) | 各言語16文 | 各言語160文 | 480 |
| [翻訳](../Tests/VoiceCoreTests/TranslationBenchmark.swift) | 11場面 | 110場面 × 6方向 | 660 |
| [AI 作文](../Tests/UnityVoiceTests/CompositionBenchmark.swift) | 16場面 | 160場面 × 3言語 | 480 |
| [Slack 返信](../Tests/UnityVoiceTests/ThreadBenchmark.swift) | 16場面 | 160場面 × 3言語 | 480 |

このディレクトリの計測手順は `apps/macos` で実行します。次の確認ではモデルに接続しません。合成会話の画像はメモリ内で切り出します。テストの成功はモデルの出力品質を示しません。

```sh
unset VOICE_TEST_PROFILE VOICE_TRANSLATION_PROFILE VOICE_CONTEXT_PROFILE
swift test -c release --filter validationCorpus
```

**以下は課金されます。** `YOUR-PROFILE` を使用する OAuth プロファイル名に置き換え、必要な行だけ実行してください。`expanded` はアプリの推奨設定で各入力を1回ずつ処理します。4行すべてで計2,100件です。Slack 返信には合成画像だけを使います。

```sh
VOICE_TEST_PROFILE=YOUR-PROFILE VOICE_DICTATION_BENCH=expanded swift test -c release --filter compareDictationPrompts
VOICE_TRANSLATION_PROFILE=YOUR-PROFILE VOICE_TRANSLATION_BENCH=expanded swift test -c release --filter compareTranslationPrompts
VOICE_CONTEXT_PROFILE=YOUR-PROFILE VOICE_COMPOSE_BENCH=expanded swift test -c release --filter compareCompositionPrompts
VOICE_CONTEXT_PROFILE=YOUR-PROFILE VOICE_SLACK_IMAGE_BENCH=expanded swift test -c release --filter compareSlackDrafts
```

整文の `DICTATION` 行にある `match` は期待文との正規化一致です。語順や疑問符の違いでも不一致になります。小数点やファイル名の途中のピリオドは残して比較します。ID 48〜83 は Apple Speech 用に予約し、追加分は 84〜515 です。

翻訳は `TRANSLATION` 行の原文 `words` と訳先 `target` に照らして採点してください。作文・返信は `DRAFT`・`REPLY` 行の `facts` を参照してください。`facts` は生成モデルに送りません。訂正前の値が残っていないか、別件の同じ値や変更元、期限、否定、引用の話者が消えていないかを確認します。返信では、候補が複数ある場合や見えない場合に一つを選んでいないかも確認します。

日本語の [VoiceBench](../Sources/VoiceBench/Bench.swift) は別枠です。`--validation` の8件に、9題材で訂正・比較・引用などを対比する72件を加えた `--validation-expanded` は、1モデル・1周につき80件の課金推論です。保存した JSONL は `VoiceBench --score ファイル名` で通信せずに再採点できます。

追加72件では必須語と禁則語に加えて、英数字の識別子・ファイル名と、符号や単位を含む数値を期待値と個数まで照合します。例えば `prod.yml` と `.prod.yml`、`0.75秒` と `マイナス0.75秒` は別の値です。検証例の表記に合わせた文字列照合であり、同じ値の言い換えを不合格にすることがあります。従来の8件や過去の測定の採点方式は変更していません。

### 翻訳の再判定

原文の言語ごとに別のセッション（Claude Opus 5.5）で、まず原文だけを読んで110件ずつ判定基準を作り、次に訳先ごとに順番を混ぜた訳文を採点しました。生成モデル、版名、測定回、過去の合否、他言語の原文は伏せました（`translation-blind`）。その後、版を把握した状態で基準を照合し、保留と単なる取消禁止の違い、数量の境界、送料と商品代金の区別などを見直しました。合否を変更した18訳には見直し前の `blindGrade` も残しています。表はこの見直し後の結果で、盲検のまま得た数値ではありません。

例815の「司机说 没有 还没到港口」は到着する主体を明示していません。話者と否定の返答が残る場合は `it` と `they` の両方を許容し、別の英語原文にある `I` を求めません。例584・585の `my sister` は訂正前の語か呼びかけかを決められず、一部の訳を保留にしました。

初回と再測定の翻訳は、各場面に英語の採点メモ `facts` を一つ用意して判定しました。各言語の発話が伝える内容は完全には一致しないため、現在のベンチマークでは翻訳に共通の採点メモを使いません。例えば、日本語の「定員」を学級の人数と決めつけたり、中国語の「大廳」に「主会場」の意味を求めたりしません。

保存済みの翻訳の `pass` と `facts` は測定時の記録です。2回分の2,640出力を原文・言語・訳先・訳文でまとめると1,760種類になり、同じ訳に異なる判定があったのは3種類でした。[再集計スクリプト](../scripts/prompt_comparison.py)は記録時の集計を表示した後、[原文別の基準と全訳の再判定](translation-adjudications.jsonl)を両回に適用します。原文や訳先の違い、未採点・重複・記録にない訳があれば集計を中止します。検査を無効にする `python3 -O` は使わないでください。

再判定では、原文の曖昧さを残す自然な訳を許容しました。例えば「缓存的那个」は「キャッシュされたもの」とも読めるため、文が完結しているだけでは減点しません。引用では話者と明示的な否定の返答が残っていれば、引用符は必須としません。「着払い」は送料の受取人負担を指し、商品代金の支払いとは区別します。英語の `cash on delivery` は送料にも使われるため、それだけで誤訳とはしません。時刻の境界はこの検証では中国語の「前」を時刻を含まない表現、英語の `by` と日本語の「まで」を時刻を含む表現として扱いました。

`translation` は全660入力のうち合格を確認した件数です。文脈が足りず判断できない訳は `uncertain` とし、合格には数えません。`translation-resolved` は2回のいずれかの案に保留がある入力を両回・両案から除きます。`reason` 中の番号は各訳先の `answers` の先頭を1とします。事後のモデル採点であり、人間による正解の保証や未知の入力での性能評価ではありません。

## 過去の測定結果

以下は各測定時点の指示による結果です。拡張版の測定結果ではありません。従来の集計スクリプトは従来の件数と反復を前提にしています。

[Slack の画像付き AI 作文：会話の切り出しと日英中の返信精度・速度・費用](slack-composition.md)

[日本語・英語・中国語の AI 作文：Terra と Sol の low・medium の精度、速度、費用](composition.md)

[日本語・英語・中国語を相互に翻訳した結果](translation.md)

[日本語・英語・中国語の通常入力で GPT-6 Luna と GLM 5.3 Flash の整文指示を比較](dictation.md)

[Slack 実機の返信欄と公開画像による整文検証](slack-window.md)

[Slack スレッドの返信で分類・候補語・OCR・画像を比較](thread-context.md)

[入力欄ごとの整文指示と Markdown の再検証](scene-writing.md)

[画面からメール・チャット・文書を判定した整文比較](scene.md)

[GLM 5.3 Flash の日本語整文と GPT-6 Luna の比較](glm.md)では、同じ68文を各設定で5回ずつ測定した。

従来の英語プレーンテキスト指示を使った [8モデル・25設定の合格数、速度、費用](effort-cost.md)（[CSV](effort-cost.csv)）。

[XMLの有無・タグの位置・具体例を比較した追加測定](markup.md)

2026年12月31日、指定の Unity Gateway で測定。この測定で選んだ設定は **GPT-6 Luna（`system.ai.gpt-6-luna`）の `low`、英語の XML 指示**。[追加測定](markup.md)後に詳細な英語のプレーンテキストへ変更した。訂正や否定の保持を優先し、同じ合格数なら待ち時間を重視した。音声の言語は別に指定できる。

## 最終候補の32例

| モデル | effort | 指示 | 合格 | 中央値 | p95 |
|---|---|---|---:|---:|---:|
| GPT-6 Luna | low | 英語 | 31/32 | 1.414秒 | 3.165秒 |
| Gemini 4 Argon | minimal | 英語 | 31/32 | 3.012秒 | 5.106秒 |
| GPT-6 Luna | low | 日本語 | 30/32 | 1.264秒 | 2.109秒 |
| Gemini 3.8 Flash | low | 日本語 | 30/32 | 1.726秒 | 5.581秒 |

共通22例と[新しい10例](xml-challenge.jsonl)を合わせた。候補は途中結果から選び、Argon の minimal は[不足の14例](xml-argon.jsonl)を追加測定した。32例すべてが独立した検証データというわけではない。

- 「予約を2名から3名に変更 じゃなくて 4名に変更してください」では、Argon だけが「2名から4名」を残した。他の3設定は「4名に変更」とし、元の人数を省いた。
- 「R&Dの条件は x < 5 ではなく x < 3」では、GPT は英日ともに訂正後の式だけを残した。Gemini の2設定は訂正前の式も残した。
- GPT の英日差は買い物リストの改行1件。訂正や否定で英語が優れるとは言えない。

## 8モデルで指示言語を比較

全モデルで effort を low に固定し、同じ[14例](xml.jsonl)と[8例](xml-validation.jsonl)を各1回測定した。入力と出力は日本語。表の時間は整文の中央値。

| モデル | 英語指示 | 英語の時間 | 日本語指示 | 日本語の時間 |
|---|---:|---:|---:|---:|
| GPT-6 Luna | 22/22 | 1.362秒 | 21/22 | 1.264秒 |
| Claude Haiku 5.5 | 17/22 | 1.006秒 | 17/22 | 0.957秒 |
| GLM 5.3 Flash | 16/22 | 0.830秒 | 18/22 | 0.822秒 |
| Gemini 3.8 Flash | 21/22 | 1.634秒 | 22/22 | 1.684秒 |
| Gemini 3.7 Flash | 21/22 | 4.294秒 | 21/22 | 4.276秒 |
| Gemini 4 Argon | 22/22 | 3.258秒 | 22/22 | 3.199秒 |
| Gemini 4 Hydrogen | 22/22 | 4.156秒 | 22/22 | 4.180秒 |
| Gemini 3.5 Flash（旧既定） | 20/22 | 2.805秒 | 21/22 | 1.382秒 |

合計は英語161/176、日本語164/176。各モデルで同じ22文を繰り返しており、小差から言語の優劣は断定できない。Gemini 4 Neon と Carbon は一覧にあったが、指定ワークスペースの予算上限で拒否された。別の接続先での代替測定はしていない。

## effort の比較

[別の effort](xml-effort.jsonl) でも同じ訂正・否定などの8例を測定した。各セルは合格数と成功応答の中央値。比較する指示言語はモデルごとに固定した。双方の言語の結果は記録に含む。

| モデル | 指示 | low | 比較した設定 | 結果 |
|---|---|---:|---|---:|
| GPT-6 Luna | 英語 | 8/8・1.34秒 | none | 7/8・1.10秒 |
| Claude Haiku 5.5 | 英語 | 7/8・1.01秒 | medium | 7/8・0.96秒 |
| GLM 5.3 Flash | 英語 | 6/8・0.84秒 | medium | 8/8・3.37秒 |
| Gemini 3.8 Flash | 日本語 | 8/8・1.68秒 | medium | 7/8・5.37秒 |
| Gemini 3.7 Flash | 日本語 | 7/8・4.29秒 | medium | 7/8・4.84秒 |
| Gemini 4 Argon | 英語 | 8/8・3.28秒 | minimal | 8/8・2.87秒 |
| Gemini 4 Hydrogen | 英語 | 8/8・4.78秒 | minimal | 8/8・4.40秒 |

「一度公開して、いや、やっぱりまだ公開しないで、下書きのままにしておいて」に対し、Luna の none は「下書きのままにしておいて。」だけになった。low は「まだ公開しないで、下書きのままにしておいて。」とした。GLM medium の日本語指示で1件、空または未完了の応答があり不合格とした。事前確認では Gemini 3.7/3.8 Flash の minimal と GLM の none は拒否された。

## 測定範囲と再現手順

macOS 26、Apple Silicon、CLI 1.21.0、Swift リリースビルド。アプリと同じ [測定当時の Gateway](https://github.com/mats16/unity-voice/blob/3ca1d32200e5088f4a121c470ea9f302a6292a48/Sources/VoiceCore/Gateway.swift) から Unity Gateway の `/ai-gateway/mlflow/v1/responses` を呼び出した。指示は同じ構造の英日2種類。発話は XML の特殊文字をエスケープして別の user メッセージに格納した。全条件で XML を使ったため、XML 自体の効果は切り分けていない。[旧測定](legacy.md)とは条件が異なる。

[採点コード](../Sources/VoiceBench/Bench.swift)は必須語・禁則語、列挙の改行などを判定する。例えば「公開せず」は意味を保っても「公開しない」の文字列に一致せず不合格になる。合格でも細かな誤りを見逃し得る。CLI 呼び出し開始から本文の取得までを測定した。モデル間は並行、同一モデルは英日を交互に先行させ、追加10例は4設定を順番に回した。一部の測定は別の組と重なった。回線や負荷の影響を含み、p95 は昇順で上位5%の境界を切り上げた観測値。サービス名と応答の effort を照合した。GLM は応答名が `glm-5.3-flash`。プロバイダー内部の計算量は未確認。

[音声テスト](xml-speech.txt)では合成した日本語1文を Apple Speech で一括認識し、推奨設定で5回とも「明日の打ち合わせは4時からお願いします。」となった。認識開始から整文完了までの中央値は1.492秒。実マイク、他アプリへの挿入時間、日本語以外の整文品質は未測定。

保存した518件の再集計は課金なし。2行目は合成文で518回の推論を行い、料金が発生する。予備試行と音声テストは別。

```sh
python3 scripts/summary.py Results/xml*.jsonl
./scripts/benchmark.sh --profile YOUR-PROFILE
```
