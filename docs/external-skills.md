# 外部スキル

README に挙げた必須のもの以外に、必要に応じて足す上流のスキルをまとめる。バージョンは、本文とスクリプトを読んで確かめたコミットかタグに固定してある。

## 日本語の下書きを推敲する

[yomiyasu](https://github.com/nanaism/yomiyasu/tree/f0b626fd7f7a4d466e0f6c6abb31dcd282c1164b/skills/yomiyasu)（v3.5.1）をインストールすると、エージェントが PR 本文・ADR・設計・レビュー・報告などを、出す前に推敲する。セッション開始時の hook と各 `da-*` の手順が指示するので、会話ごとに頼まなくてよい。長い文書は付属の検査を通し、短い返信は原則に沿って読み直す。

付属のスクリプトは Python の標準ライブラリだけで動き、外部と通信しない。ほかの日本語校正スキルとは指示が食い違うので併用しない。

```bash
npx skills@1.7.4 add https://github.com/nanaism/yomiyasu/tree/f0b626fd7f7a4d466e0f6c6abb31dcd282c1164b -g -a claude-code -a cursor -s yomiyasu
mkdir -p ~/.agents/.skill-licenses/yomiyasu
curl -fLsS https://raw.githubusercontent.com/nanaism/yomiyasu/f0b626fd7f7a4d466e0f6c6abb31dcd282c1164b/LICENSE \
  -o ~/.agents/.skill-licenses/yomiyasu/LICENSE
curl -fLsS https://raw.githubusercontent.com/nanaism/yomiyasu/f0b626fd7f7a4d466e0f6c6abb31dcd282c1164b/UNICODE-LICENSE.txt \
  -o ~/.agents/.skill-licenses/yomiyasu/UNICODE-LICENSE.txt
```

## 用途別の導入コマンド

使いたいものの行だけを実行する。

```bash
# 用語をそろえる
npx skills@1.7.4 add https://github.com/mattpocock/skills/tree/5beb35b040e3de97e54fa9e386d7e42d15c295c2 -g -a claude-code -a cursor -s domain-modeling

# 操作できる構成図
npx skills@1.7.4 add https://github.com/tt-a1i/archify/tree/v3.2.0 -g -a claude-code -a cursor -s archify

# モデル検査の結果を状態図にする
npx skills@1.7.4 add https://github.com/cursor/plugins/tree/bf0c7cd80abdbf7fe47b634978a7d1b4071f71a7/pstack -g -a claude-code -a cursor -s statechart
# -s で選んだスキルには含まれない、上流の pstack/ 直下の LICENSE も保存する
mkdir -p ~/.agents/.skill-licenses/cursor-plugins-pstack
curl -fLsS https://raw.githubusercontent.com/cursor/plugins/bf0c7cd80abdbf7fe47b634978a7d1b4071f71a7/pstack/LICENSE \
  -o ~/.agents/.skill-licenses/cursor-plugins-pstack/LICENSE
```

## 外部スキルを足す基準と外す基準

1. 通常の依頼で足りるなら、何も足さない。
2. 足りない時は上流のスキルを先に試し、上流が目的に合わない時だけ自作する。
3. インストールする前に、本文と付属スクリプトを読み、外部への通信・認証情報の読み取り・他のファイルの書き換えがないかを確かめる。バージョンは固定する。
4. 3 か月使わず、自作スキルからも、残す上流スキルからも呼ばれないものはアンインストールする。`executing-plans` のように、別の上流スキルが無いと動かないものがあるので、アンインストールした後に `verify-skills.sh` を通す。その時は `~/.agents/skills/` の実体も消す。

これまでの採否と理由は[決定の記録](decisions.md)の 10・42〜44・49・55 にある。
