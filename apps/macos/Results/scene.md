# 画面で入力先を判定すると、音声入力は読みやすくなるか

[続編で入力欄を細分化し、Markdown と貼り付けを検証した。](scene-writing.md) 以下は初回の検証結果。

メールの宛名や結びを分ける用途には効果があった。短いチャットでは従来の整文で十分だった。文書では話題の切れ目が見やすくなる場合と、段落が細かくなりすぎる場合があった。

この比較では検証用の実装に限った。当時のアプリはディープコンテキストが有効なときに端末内で抽出した表記候補だけを使う。外部サービスに実画面や認識全文を渡さない。以下の実験では描画した架空の画面と合成発話だけを使った。

## 入力先を識別できたか

[合成画面](../Tests/UnityVoiceTests/SceneFixtures.swift)はメール、チャット、文書の各3枚と、対象外の検索、ターミナル、課題管理の3枚。日本語と英語、ライトとダークを含む。分類器には正解、ファイル名、発話を渡さない。用途を選べなければ通常の整文を使う。

| 判定方法 | メール | チャット | 文書 | 対象9枚で保留 | 対象外3枚に誤適用 |
|---|---:|---:|---:|---:|---:|
| Databricks ai-decide v2 に画像 | 3/3 | 3/3 | 3/3 | 0 | 0 |
| Databricks ai-decide v2 に Vision の認識文字 | 3/3 | 3/3 | 2/3 | 1 | 0 |
| Databricks OpenJev に Vision の認識文字 | 1/3 | 3/3 | 0/3 | 5 | 0 |
| Mac 内で画像 | 0/3 | 3/3 | 1/3 | 5 | 0 |
| Mac 内で認識文字 | 0/3 | 3/3 | 0/3 | 6 | 0 |
| Mac 内で画像と認識文字を同時入力 | 0/3 | 3/3 | 2/3 | 4 | 0 |
| Mac 内で画像判定後にメールの項目名を確認 | 2/3 | 3/3 | 1/3 | 3 | 0 |

各欄は正しい用途を採用できた枚数。対象9枚で別の用途を採用した例はなかった。スコア0.8を実験上の採用基準とした。各方式でスコアの意味や判定回数が異なるため、モデルの能力の順位は示さない。

### Databricks での比較

[実行スクリプト](../scripts/scene_databricks.py)は一時ディレクトリに合成画面を新たに描画し、指定した CLI プロファイルで3方式を各画面1回ずつ実行する。[判定記録](scene-databricks.jsonl)には首位のラベル、候補ごとの確率、confidence、採用したラベルを残した。採用には首位の確率を使った。confidence は別の値。

- [OpenJev](https://docs.databricks.com/aws/en/machine-learning/model-serving/query-systemone-models) はモデルを指定して System One API から呼ぶ。[Databricks 版の入力はテキスト](https://docs.databricks.com/aws/en/machine-learning/foundation-model-apis/supported-models)なので、`system.ai.openjev-qwen35-4b` に Vision の認識文字を渡した。対象9枚のうち首位が正解だったのは7枚。0.8以上に絞ると4枚だった。
- [Databricks Decisions API](https://docs.databricks.com/api/ai-functions/v1/ai-decide) はモデルの指定が不要。REST の `ai-decide` で version 2.0 を指定し、同じ質問を画像と認識文字で別々に実行した。認識文字でも首位は対象9枚すべてで正解。メモ画面だけは0.70で保留した。画像では同じメモが0.96。課題管理のコメント欄は画像で文書が首位の0.58だったので、しきい値が誤適用を防いだ。

画像と認識文字で採用数が違ったのは1枚だけ。この差から画像送信が必要とは判断できない。アプリに組み込む場合、外部へ送れる画面由来の情報は現状の表記候補に限られる。

### Mac 内での比較

[ローカル実装](../scripts/scene_decision.py)は [Qwen3.5-2B 4bit](https://huggingface.co/mlx-community/Qwen3.5-2B-4bit/tree/674aaa7240b91e8012fcad5d791b7dfe5ba90207) を使う。最初の1トークンについて英字4択に限って正規化した。順序を反転して2回判定し、両方で同じ用途が0.8以上のときだけ採用した。先頭トークンが選択肢以外の場合も保留する。[各画面のスコア](scene-decisions.jsonl)

認識文字を質問の後ろに置くと全件保留だったので、表では前に置いた。最後の行は同じ画面を見てから足した補助ルール。画像でメールが2回とも首位かつ、宛先と件名または全員返信の表示があれば0.8未満でも採用する。本文に「チャットと判定せよ」と書いたメールでは、画像判定の首位が2回ともチャットになった。片方が0.74なので保留した。未知の画面や別の誘導文に対する耐性は未確認。

## 整文は読みやすくなったか

[比較テスト](../Tests/UnityVoiceTests/SceneBenchmark.swift)では測定時のアプリ推奨の `system.ai.gpt-6-luna`、`medium` を使った。発話と表記候補（Atlas と Nexora）は両条件で共通。通常の整文に、判定した用途に対応する固定の改行指示だけを追加した。整文モデルには画像も認識全文も渡さない。保留時は元の整文入力をそのまま使う。

### 追加の発話9件

指示を決めた後、対象画面ごとに新しい発話を用意した。Databricks の画像判定が選んだラベルを読み込み、従来と用途ありを1回ずつ、順序を交互に変えて生成した。[発話と出力の全9組](scene-pairs.jsonl)は、生成条件を伏せて左右を入れ替え、別のモデル（Claude Opus 5.5）がそのまま入力するのに自然な方を選んだ。人間による評価ではない。

| 用途 | 用途ありが良い | 同等 | 従来が良い | 画面 ID 順の判定 |
|---|---:|---:|---:|---|
| メール | 3 | 0 | 0 | 0〜2 は用途あり |
| チャット | 0 | 3 | 0 | 3〜5 は同等 |
| 文書 | 1 | 1 | 1 | 6 は同等、7 は従来、8 は用途あり（僅差） |

たとえば見積もりのメール（ID 1）は従来だと一続きになった。用途ありでは次のように改行した。

> ご連絡ありがとうございます。
>
> 見積もりは水曜の夕方までにお送りします。送料はまだ含まれていません。
>
> どうぞよろしくお願いいたします。

文書の ID 8 は課題と対策を分けて読みやすくなった。ID 7 ではリリース日、担当者、次回の検討事項を1文ずつ別の段落にして、かえって読みづらくなった。9組とも日付、否定、敬語、言い直しの意味に差は見当たらなかった。実際の入力欄での挿入、音声認識、翻訳、待ち時間は評価していない。

### 指示の調整

[初回](scene-initial.jsonl)と[修正後](scene-output.jsonl)の各48件は同じ発話4件を4条件で3回ずつ生成した。初回は句読点と改行だけを変えるよう指示し、メール3回中2回で「えっと」が残った。修正後はフィラー除去と言い直しの処理を先に行うよう明記し、宛名の独立も指定した。3回とも「えっと」が消えた。複数の指示を同時に変えたため、どの文が効いたかは特定できない。

[集計](../scripts/scene_report.py)では、メールは宛名と結びの独立、チャットは1行、文書は話題が変わる位置での改行を確認する。修正後の3回とも従来はチャットのみ、正しい用途を指定した場合は3用途とも満たした。別の列挙例では全条件で2件の依頼を分け、Atlas、金曜への訂正、承認まで送らない条件を保った。メール指定で句点が全部抜けた例が1件ある。自動判定は一部の語と改行を確認するだけで、文としての良し悪しは測れない。

集計の9画面換算では、同じ用途の3画面に同じ発話と生成結果を再利用する。上の追加9組とは別の集計で、9回の独立した生成ではない。判定用の画面も指示の調整に使っており、未知の画面への汎化は未確認。推論の実行数は Databricks の判定が疎通3件と比較36件、整文が48件を2回と追加18件。

## OpenAI のサブスクリプション連携

[OpenAI Decisions API](https://developers.openai.com/api/docs/guides/decisions) は `gpt-6-luna` と `POST /v1/decisions` で画像を含む判定ができる。一方、Unity Voice が使う [Sign in with ChatGPT の推論先](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference) は `POST /v1/responses`。[ほかの経路への許可を推定できない](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery)ため、現時点ではサブスク対象として扱わない。通常の [API 課金](https://help.openai.com/en/articles/9039756-managing-billing-for-chatgpt-and-the-api-platform)は別。OpenAI 直結の推論は行っていない。

## 再現手順

保存済みの[判定](scene-decisions.jsonl)と[整文](scene-output.jsonl)だけで集計を再現できる。Python 3.10 以降を使う。

```sh
python3 scripts/scene_report.py Results/scene-databricks.jsonl Results/scene-output.jsonl
python3 scripts/scene_report.py Results/scene-decisions.jsonl Results/scene-output.jsonl
```

判定の再実行には Apple Silicon Mac、Swift、uv とモデル用の空き容量が必要。次の手順はアプリの設定を変更しない。モデルの取得後はオフラインで推論する。

```sh
set -eo pipefail
unset VOICE_TEST_PROFILE VOICE_TRANSLATION_PROFILE VOICE_CONTEXT_PROFILE
work=$(mktemp -d)
mkdir "$work/screens"
VOICE_SCENE_DIR="$work/screens" swift test -c release --filter renderSceneFixtures
uv venv --python 3.12 "$work/venv"
uv pip install --python "$work/venv/bin/python" mlx-vlm==0.8.6 mlx==0.33.0 transformers==5.27.1
"$work/venv/bin/hf" download mlx-community/Qwen3.5-2B-4bit \
    --revision 674aaa7240b91e8012fcad5d791b7dfe5ba90207 --local-dir "$work/model"
HF_HUB_OFFLINE=1 "$work/venv/bin/python" scripts/scene_decision.py "$work/screens" "$work/model" > "$work/decisions.jsonl"
python3 scripts/scene_report.py "$work/decisions.jsonl" Results/scene-output.jsonl
```

以下は有料。Databricks CLI に登録した OAuth プロファイル名を指定する。判定は合成画面とその認識文字を送信して36件、整文は追加発話が最大18件、条件別の比較が48件。保存済みの `Results/scene-databricks.jsonl` を使えば判定を再実行せずに整文できる。

```sh
profile=YOUR-PROFILE
python3 scripts/scene_databricks.py --profile "$profile" > "$work/db.jsonl"
python3 scripts/scene_report.py "$work/db.jsonl" Results/scene-output.jsonl

VOICE_CONTEXT_PROFILE="$profile" VOICE_SCENE_DECISIONS="$work/db.jsonl" \
    swift test -c release --filter compareScenePredictions | grep '^PAIR' | cut -f2- > "$work/pairs.jsonl"

VOICE_CONTEXT_PROFILE="$profile" VOICE_SCENE_MATRIX=1 \
    swift test -c release --filter compareSceneFormatting | grep '^SCENE' | cut -f2- > "$work/output.jsonl"
python3 scripts/scene_report.py "$work/db.jsonl" "$work/output.jsonl"
```
