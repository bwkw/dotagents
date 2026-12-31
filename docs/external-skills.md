# 外部スキルの採否と保守方針

## 日本語の下書きを推敲する

`yomiyasu` を入れると、エージェントは PR 本文、ADR、設計・仕様・修正計画、レビュー、調査・監査・検証の報告、返信など、人が読む日本語を出す前に推敲する。セッション開始時の hook（`dotagents-japanese-writing.sh`）がこの方針を 3 製品へ渡すので、会話ごとに頼む必要はない。全 `da-*` スキルの完了手順にも `yomiyasu` での推敲を置いてある。まとまった文書や報告は `yomiyasu` の手順と付属検査（`yomiyasu_check.py`）を通し、短い返信や途中経過は原則に沿って読み直す。既存 ADR の文章だけを整えるときは、見出しと順番、判断とその理由を保つ。[確認した版（v3.5.1）](https://github.com/nanaism/yomiyasu/tree/f0b626fd7f7a4d466e0f6c6abb31dcd282c1164b/skills/yomiyasu)

他の日本語校正スキルと併用すると指示が食い違うため、`ja-writing-humanizer` から置き換えた。

| 候補 | 向いている文章 | 選ぶ理由 |
|---|---|---|
| [yomiyasu](https://github.com/nanaism/yomiyasu/blob/f0b626fd7f7a4d466e0f6c6abb31dcd282c1164b/skills/yomiyasu/SKILL.md) | 技術記事、設計書・仕様書、PR 本文、ADR、レビュー、報告 | 主述関係や比喩動詞など構造レベルで直し、標準ライブラリのみの Python 検査（lint・意味差分チェック）と `.yomiyasu-words/` による用語管理が付く |
| [ja-writing-humanizer](https://github.com/viasnake/ja-writing-humanizer/blob/d9a84050a1f74d5359871acf283cddb2f47c67f2/skills/ja-writing-humanizer/SKILL.md) | README、短い PR 本文、告知の下書き | 以前採用していた軽量スキル。実行スクリプトや追加依存がない |
| [natural-japanese](https://github.com/coji/natural-japanese) | 議事録、調査報告、提案書 | 文書の構成から見直す手順と、日本語の読みにくさを調べる lint がある |
| [japanese-tech-writing](https://github.com/hikimay/japanese-tech-writing/blob/main/SKILL.md) | 書籍の章、長めの技術解説 | 論証の組み立てから公開前の点検まで扱う。脚注や改行など原稿向けの書式も指定する |

下のコマンドで確認済みの版（`v3.5.1`）を導入できる。付属スクリプト（`scripts/*.py`）は Python 標準ライブラリのみで動作し、外部通信を行わないことを確認した（`yomiyasu_check.py` が同梱の lint・diff を `subprocess.Popen` で呼ぶのみ）。上流の MIT ライセンスと `UNICODE-LICENSE.txt` はリポジトリ直下にもあるため、`~/.agents/.skill-licenses/yomiyasu/` へ保存する。

```bash
npx skills@1.7.4 add https://github.com/nanaism/yomiyasu/tree/f0b626fd7f7a4d466e0f6c6abb31dcd282c1164b -g -a claude-code -a cursor -s yomiyasu
mkdir -p ~/.agents/.skill-licenses/yomiyasu
curl -fLsS https://raw.githubusercontent.com/nanaism/yomiyasu/f0b626fd7f7a4d466e0f6c6abb31dcd282c1164b/LICENSE \
  -o ~/.agents/.skill-licenses/yomiyasu/LICENSE
curl -fLsS https://raw.githubusercontent.com/nanaism/yomiyasu/f0b626fd7f7a4d466e0f6c6abb31dcd282c1164b/UNICODE-LICENSE.txt \
  -o ~/.agents/.skill-licenses/yomiyasu/UNICODE-LICENSE.txt
```

## 用途別の導入コマンド

使いたいものの行だけを実行する。版は、内容を読んで検査したコミットかタグに固定してある。

```bash
# 用語をそろえる
npx skills@1.7.4 add https://github.com/mattpocock/skills/tree/5beb35b040e3de97e54fa9e386d7e42d15c295c2 -g -a claude-code -a cursor -s domain-modeling

# 操作できる構成図
npx skills@1.7.4 add https://github.com/tt-a1i/archify/tree/v3.2.0 -g -a claude-code -a cursor -s archify

# モデル検査の結果を状態図にする
npx skills@1.7.4 add https://github.com/cursor/plugins/tree/bf0c7cd80abdbf7fe47b634978a7d1b4071f71a7/pstack -g -a claude-code -a cursor -s statechart
# 選択コピーに含まれない上流ルートの著作権表示も保存する
mkdir -p ~/.agents/.skill-licenses/cursor-plugins-pstack
curl -fLsS https://raw.githubusercontent.com/cursor/plugins/bf0c7cd80abdbf7fe47b634978a7d1b4071f71a7/pstack/LICENSE \
  -o ~/.agents/.skill-licenses/cursor-plugins-pstack/LICENSE
```

## 選ぶ基準

1. 通常の依頼で足りるなら、何も足さない。
2. 足りない時は上流のスキルを先に試し、上流が目的に合わない時だけ自作する。
3. 入れる前に、本文と付属スクリプトを読み、外部への通信・認証情報の読み取り・他のファイルの書き換えがないかを確かめる。版は固定する。
4. 3 か月使わず、自作スキルからも、残す上流スキルからも呼ばれないものは外す。`executing-plans` のように、別の上流スキルを必須とするものがあるので、外した後に `verify-skills.sh` を通す。外す時は `~/.agents/skills/` の実体も消す。

これまでの採否と理由は[決定の記録](decisions.md)の 10・42〜44・49・55 にある。
