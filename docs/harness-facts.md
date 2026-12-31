# ホストの実挙動

hook の終了コードと時間切れの意味を、公式の文書と実測で確かめた記録。推測で設計すると、外れた時に検査が黙って通るので、確かめたことと確かめていないことを分けて置く。

出典は [Claude Code Hooks](https://code.claude.com/docs/en/hooks)、[Best practices](https://code.claude.com/docs/en/best-practices)、[Cursor Subagents](https://cursor.com/docs/subagents)、Codex の [Skills](https://developers.openai.com/codex/skills)・[Subagents](https://developers.openai.com/codex/subagents)・[Hooks](https://developers.openai.com/codex/hooks)。

## 終了コード: 2 以外は通る

| 終了コード | 意味 |
|---|---|
| `0` | 成功。stdout の JSON はこの時だけ解釈される |
| `2` | 止める。stderr がモデルに渡り、stdout は無視される |
| その他（`1`、`127` も） | 止めない。注意が出て、そのまま進む |

未定義の変数 1 つで終了コードが 1 になり、検査が通ってしまう。ゲートは、掛かっていると分かった時点で trap を張り、0 と 2 以外を 2 に変える。

`Stop`・`SubagentStop`・`PreToolUse` は止められる。`PostToolUse`・`Notification`・`SessionStart` は止められない。

## 時間切れ: 既定は 600 秒で、切れると通る

`command` の既定は 600 秒、`UserPromptSubmit` は 30 秒、`SessionEnd` は全部で 1.5 秒。時間切れは止めない扱いなので、遅い検査はゲートを無効にする。hook の設定に書く時間は、どのプロファイルの `timeout_total` と最長の検査の合計よりも長くする。`test-setup.sh` が `profiles/` から計算して確かめる。

## Stop hook

- `stop_hook_active` は、直前に止めたことで続いている間 `true` になる。ゲートはこの時に 1 回手を離す。公式の定義文は見つかっていない。挙動は実測した。
- 8 回続けて止めると、ホストが上書きして終わらせる（Best practices に記載）。ゲートは先に手を離すので届かない。
- 登録した `Stop` hook は、サブエージェントの完了時にも `SubagentStop` として走る。ゲートは `agent_id` を見て、この時は検査せずに通す。
- `Stop` の payload には `last_assistant_message` がある。transcript より先にこれを使う。

## Cursor

- `stop` hook はターンを止められない。`followup_message` が次の依頼として送られ、作業が続く。回数は `loop_limit`（既定 5）まで。
- サブエージェントの置き場所は `~/.cursor/agents/`。`~/.claude/agents/` だけに置いていた間、Cursor には届いていなかった。
- `tools:` は Claude Code 専用で、Cursor では `readonly` が当たる。読み取り専用は本文でも宣言する。

## Codex

codex-cli 0.158.0 で確かめた（2026-09-29）。

- スキルは `~/.agents/skills` を読み、リンクも追う。呼び方は `$name` で、`/` は組み込みコマンドだけ。
- サブエージェントは `~/.codex/agents/*.toml` だけを読む。`name`・`description`・`developer_instructions` が必須。`model` を書くと親の選択より優先される。
- hook の形は Claude Code と同じ。`Stop` は終了コード 2 と stderr で続きを促す。終了コード 0 の stdout は、空か JSON でなければならない。理由の付いた `allow` は受け付けないので、警告は `additionalContext` で返す。
- payload には `turn_id` と `model` が加わる。lint hook は `turn_id` で Codex を見分ける。
- 編集は `apply_patch` で、パスも中身も `tool_input.command` の中にある。matcher の `Write|Edit` は当たる。
- hook は、利用者が `/hooks` で信頼するまで黙って飛ばされる。

## headless（`claude -p`、2026-08-11 に実測）

| 前提 | 結果 |
|---|---|
| ターンの終わりに `Stop` hook が動く | 動く |
| 1 ターンで進む試行回数 | 2。止めた時に 1、手を離した時に 1 |
| スラッシュコマンド | 届く。`disable-model-invocation` 付きでも読まれる |
| `--json-schema` | スキーマは文字列で渡す。パスを渡すと、エラーにならず待ち続ける |
| `--bare` | hook・スキル・`CLAUDE.md` を読まない。ゲートも動かない |

## 検査の止め方

検査は自分のプロセスグループで動かし、時間切れの時はグループごと止める。シェルだけを止めると、`pnpm test` が起動した node やコンテナが残り、ポートをつかみ続ける。

## まだ確かめていないこと

- `CLAUDE_CONFIG_DIR` が使えるか。公式の設定の文書に記載が無い（2026-08-11）。使えるなら、`setup.sh` はホストが読まない場所に書いていることになる。
- Cursor の stop の payload に、セッションの識別子があるか。無い前提で作っている。
- PR レビューの本文を省いた時の実際の応答。REST は `COMMENT` と `REQUEST_CHANGES` で `body` が必須、GraphQL は任意（[REST](https://docs.github.com/en/rest/pulls/reviews#create-a-review-for-a-pull-request)・[GraphQL](https://docs.github.com/en/graphql/reference/pulls#addpullrequestreviewinput)）。
- 試行回数の上限 3、手動ゲートの期限 12 時間、検査ごとの時間 120 秒は、選んだ数で測ったものではない。
- `attempts.json` にロックは無い。同時に増やすと少なく数えることがあり、上限に着くのが遅れる。
