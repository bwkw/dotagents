# ホストの実挙動

Claude Code・Cursor・Codex（以下、ホスト）で、hook の終了コードと時間切れがどう扱われるかを、公式の文書と実測で確かめた記録。推測で設計すると、推測が外れた時に検査が働かないまま通ってしまう。そこで、確かめたことと確かめていないことを分けて書く。

出典は [Claude Code Hooks](https://code.claude.com/docs/en/hooks)、[Best practices](https://code.claude.com/docs/en/best-practices)、[Cursor Subagents](https://cursor.com/docs/subagents)、Codex の [Skills](https://developers.openai.com/codex/skills)・[Subagents](https://developers.openai.com/codex/subagents)・[Hooks](https://developers.openai.com/codex/hooks)。

## 終了コード: 2 以外では止まらない

| 終了コード | 意味 |
|---|---|
| `0` | 成功。stdout の JSON はこの時だけ解釈される |
| `2` | 止める。stderr がモデルに渡り、stdout は無視される |
| その他（`1`、`127` も） | 止めない。注意が出て、そのまま進む |

hook のスクリプトに未定義の変数が 1 つあるだけで終了コードが 1 になり、ターンが止まらずに終わってしまう。ゲートは、自分が有効だと分かった時点で trap を設定し、0 と 2 以外の終了コードを 2 に変える。

`Stop`・`SubagentStop`・`PreToolUse` は止められる。`PostToolUse`・`Notification`・`SessionStart` は止められない。

## 時間切れ: 既定は 600 秒で、時間切れの hook はターンを止めない

`command` の既定は 600 秒、`UserPromptSubmit` は 30 秒、`SessionEnd` は全部で 1.5 秒。時間切れになった hook はターンを止めないので、検査が遅いとゲートが働かなくなる。hook の設定に書く時間は、`timeout_total` と最も長い検査の時間を足した値より、どのプロファイルでも長くする。`test-setup.sh` が `profiles/` から計算して確かめる。

## Stop hook

- `stop_hook_active` は、hook が直前にターンを止め、エージェントが作業を続けている間 `true` になる。ゲートは、この値が `true` なら 1 回は止めずに終わらせる。公式の定義は見つかっておらず、挙動は実測で確かめた。
- hook が 8 回続けて止めると、ホストがそれを無視してターンを終わらせる（Best practices に記載）。ゲートはその前に止めるのをやめるので、8 回には届かない。
- 登録した `Stop` hook は、サブエージェントの完了時にも `SubagentStop` として走る。ゲートは `agent_id` を見て、この時は検査せずに通す。
- `Stop` の payload には `last_assistant_message` がある。会話の記録（transcript）より先に、こちらを使う。

## Cursor

- `stop` hook はターンを止められない。`followup_message` が次の依頼として送られ、作業が続く。回数は `loop_limit`（既定 5）まで。
- サブエージェントの置き場所は `~/.cursor/agents/`。`~/.claude/agents/` だけに置いていた間、Cursor では使えていなかった。
- `tools:` は Claude Code 専用で、Cursor では `readonly` がそれに当たる。どちらにも頼らず、読み取り専用であることを本文でも宣言する。

## Codex

codex-cli 0.158.0 で確かめた（2026-09-29）。

- スキルは `~/.agents/skills` を読み、リンクも追う。呼び方は `$name` で、`/` は組み込みコマンドだけ。
- サブエージェントは `~/.codex/agents/*.toml` だけを読む。`name`・`description`・`developer_instructions` が必須。`model` を書くと親の選択より優先される。
- hook の形は Claude Code と同じ。`Stop` は終了コード 2 と stderr で続きを促す。終了コード 0 の stdout は、空か JSON でなければならない。理由の付いた `allow` は受け付けないので、警告は `additionalContext` で返す。
- payload には `turn_id` と `model` が加わる。lint hook は `turn_id` で Codex を見分ける。
- 編集は `apply_patch` で、パスも中身も `tool_input.command` の中にある。matcher に `Write|Edit` と書いた hook も動く。
- hook は、利用者が `/hooks` で信頼するまで、通知なく飛ばされる。

## headless（`claude -p`、2026-08-11 に実測）

| 前提 | 結果 |
|---|---|
| ターンの終わりに `Stop` hook が動く | 動く |
| 1 ターンで増える試行回数 | 2。止めた時に 1、止めずに終わらせた時に 1 |
| スラッシュコマンドを受け付ける | 受け付ける。`disable-model-invocation` 付きでも読まれる |
| `--json-schema` | スキーマは文字列で渡す。パスを渡すと、エラーにならず待ち続ける |
| `--bare` | hook・スキル・`CLAUDE.md` を読まない。ゲートも動かない |

## 時間切れになった検査の止め方

検査は自分のプロセスグループで動かし、時間切れの時はグループごと止める。シェルだけを止めると、`pnpm test` が起動した node やコンテナが残り、ポートを占有し続ける。

## まだ確かめていないこと

- `CLAUDE_CONFIG_DIR` が使えるか。公式の設定の文書に記載が無い（2026-08-11）。使えるなら、この変数を設定した環境では、`setup.sh` がホストの読まない場所に書いていることになる。
- Cursor の stop の payload に、セッションの識別子があるか。無い前提で作っている。
- PR レビューの本文を省いた時の実際の応答。REST は `COMMENT` と `REQUEST_CHANGES` で `body` が必須、GraphQL は任意（[REST](https://docs.github.com/en/rest/pulls/reviews#create-a-review-for-a-pull-request)・[GraphQL](https://docs.github.com/en/graphql/reference/pulls#addpullrequestreviewinput)）。
- ゲートの試行回数の上限、手動ゲートの期限、検査ごとの時間 120 秒は、仮に選んだ数で、測って決めたものではない。
- `attempts.json` にロックは無い。複数のセッションが同時に増やすと、少なく数えて、上限に達するのが遅れることがある。
