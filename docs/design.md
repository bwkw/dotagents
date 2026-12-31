# 設計と仕組みの選び方

dotagents が解決しようとしている問題、スキル・hook・設定の置き場所の決め方、採用しなかった案を説明する。個別の決定は[決定の記録](decisions.md)、ホストの実挙動は [harness-facts.md](harness-facts.md) にある。

## 解こうとしている問題

- **設定が散って食い違う。** Claude Code 向けに書いたものは Cursor から見えない。コピーすると、いつの間にか中身がずれ、どちらが正しいか分からなくなる。
- **人が検証係になる。** エージェントは、できたように見えた時点で止まる。実行できる検査が無ければ、毎回人が全部を見る。
- **レビューが雑音になる。** 問題を探せと言われたエージェントは、必ず何かを見つける。的外れな指摘の多い報告は読まれなくなる。

## 考え方

| 考え方 | dotagents での形 |
|---|---|
| 足す前に、使っていないものを消す | 使用記録のないスキルや仕組みを先に消し、それから新しいものを足す |
| 主張より証拠 | 「テストを通した」を信じず、ゲートがコマンドを実行する |
| 同じ失敗は仕組みで防ぐ | 設計、型と lint、テスト、文書の順に試す |
| 聞くのは戻せないことだけ | 戻せる作業は進めて結果を見せる。GitHub への書き込みは頼まれた時だけ行う |
| 前提を疑う | 同じ前提に立つ直し方が 2 回失敗したら、前提を確かめてから次を直す |
| 分からないことは分からないと書く | 事実、推測、未確認を分ける |

多くは poteto さんの [noodle](https://github.com/poteto/noodle)・[brainmaxxing](https://github.com/poteto/brainmaxxing)・[pstack](https://github.com/cursor/plugins/tree/main/pstack) の原則と同じ考えで、同じ失敗が続いた時に作業を止める方法は [takt](https://github.com/nrslib/takt) のループ監視を参考にした。原則を 1 つずつスキルにはしない。原則の名前を増やすと、選ばれるべきスキルが選ばれにくくなるので、効く場所の手順に 1 文で書く。

## 何をどこに置くか

| 置き場所 | 置くもの |
|---|---|
| 上流のスキル | 誰にとっても同じように役立つ方法。TDD、デバッグ、計画の書き方 |
| `skills/`・`hooks/` | 上流に無い、自分の意見。何を所見とするか、何をもって完了とするか |
| `profiles/` | リポジトリごとの事実。検査コマンド、手順書の場所。Git の対象外 |

プロファイルまでこちらに置くのは、作業先に足すと、チームの規約との調整が要り、リポジトリごとに中身がずれていくため。その代わり、各リポジトリが自分の検査設定を持てないという不便は受け入れる。

## 問題が起きた時に、どの仕組みで防ぐか

| 起きたこと | 足すもの |
|---|---|
| 同じ規約違反が 2 回起きた | 設計や型で起こせなくする。残りを lint かテストで見つける |
| 同じ指示や手順書を何度も貼っている | スキル。いつも自分で打つなら `disable-model-invocation` を付ける |
| 操作のたびに必ず実行したい | hook |
| 読み返さない出力で会話が埋まる | サブエージェント |
| エージェントから見えないデータを写している | MCP サーバ |
| どの作業にも要り、実装を見ても分からない | `AGENTS.md` |

「`.env` を編集するな」と文書に書いても、守られる保証は無い。必ず守らせたいことは hook か検査に置く。

仕組みごとに、読まれる時と費用が違う。

| 仕組み | 読まれる時 | 費用 |
|---|---|---|
| `AGENTS.md` と、スキルの description | 毎セッション | 常に文脈に載る。description は全スキルで予算を分け合い、あふれると使用頻度の低いものから落ちる |
| スキルの本文 | 呼ばれた時 | セッションが終わるまで残る。読み直されない |
| `reference/` | 手順が指した時 | 読んだ分だけ |
| サブエージェント | 起動した時 | 親のキャッシュを引き継がないので、同じ内容を読み直す分のトークンが余分に掛かる |
| hook | イベントの時 | 出力しなければ 0 |

スキルには CLI に組み込まれたものやプラグインの分もあるので、ディスクのファイルを数えても全体の数は分からない。`/doctor` か `/skill-doctor` で見る。

## 3 つのホストの違い

スキルは、Cursor と Codex が読む項目だけで動くように書く必要がある。

| | Claude Code | Cursor | Codex |
|---|---|---|---|
| スキルの場所 | `~/.claude/skills/` | `~/.agents/skills/` など | `~/.agents/skills/` |
| 読む frontmatter | 多数 | `name`・`description`・`paths`・`disable-model-invocation`・`metadata` | `name`・`description` |
| 呼び方 | `/da-verify` | `/da-verify` | `$da-verify` |
| サブエージェント | `~/.claude/agents/*.md` | `~/.cursor/agents/*.md` | `~/.codex/agents/*.toml`。`setup.sh` が `.md` から作る |
| hook | `settings.json` | `hooks.json`。形が違う | `~/.codex/hooks.json`。`/hooks` で信頼するまで動かない |
| 常に読む文書 | `CLAUDE.md` | `AGENTS.md` | `AGENTS.md` |

`user-invocable: false` は Claude Code だけが読む。`x-present` には付け、層別レビューの 3 本には付けていない。1 つの層だけを見たい時に、人が名前で直接呼べるようにするためである。

使わない組み込みスキルは、`skillOverrides` に名前を書いて 1 つずつ止める。`disableBundledSkills` は、古いバージョンでは通知なく無視され、使っている `code-review` まで消してしまう。`skillOverrides` は Cursor が読まないので、Cursor にもあるスキルには使わない。

PATH にある `claude` と、Claude Desktop が動かす `claude` は、バージョンが違うことがある。設定が反映されない時は `which -a claude` で確かめる。

## 厳しく制約する 2 つの場所

モデルの判断に任せるのを基本にし、次の 2 つだけ強く縛る。

- **レビューの報告。** もっともらしいだけの所見と本当に重要な所見は、確かめるまで区別できない。そこで、残す確信度の下限と、反証を試す手順を決めておく。
- **検証。** エージェントの報告を信じなくて済むように、hook が検査コマンドを実行する。

それ以外の固定の手順や書式は、どんな失敗を防いでいるかを言えなければ消す。

## 採らなかったもの

| 案 | 理由 |
|---|---|
| 自作の無人ループ | 作ったが、使われなかった。takt に任せる（決定 55） |
| 会話から学んだことをためる専用の置き場所 | ホストの記憶機能と重なる。防げる失敗は検査に、残りはスキルの本文に移す |
| 横断検索のためのベクトル索引 | 索引が古くなる。エージェントの検索で足りている（決定 9） |
| plugin としての配布 | 名前に接頭辞が付き、名前で呼び合うスキルが壊れる（決定 1・3） |

## 分かっていないこと

- **スキルが成果を良くしているかを、まだ測っていない。** 測るなら `skill-creator` の比較か、pstack の [Eval の手順](https://github.com/cursor/plugins/blob/main/pstack/skills/poteto-mode/playbooks/eval.md)を使う。評価中だと候補に気づかせないことと、新しいセッションで動かすことに気をつける。
- 確信度の下限は測って決めていない。ゲートの数については `docs/harness-facts.md` に書いた。

## 出典

- 仕組み: [Claude Code の機能](https://code.claude.com/docs/en/features-overview) · [スキル](https://code.claude.com/docs/en/skills) · [Best practices](https://code.claude.com/docs/en/best-practices) · [Cursor のスキル](https://cursor.com/docs/skills) · [Codex のスキル](https://developers.openai.com/codex/skills)
- 考え方: [Böckeler, 観測する道具への投資](https://www.thoughtworks.com/en-de/insights/blog/generative-ai/harness-engineering-agent-feedback-exploring-ai-coding-sensors) · [Osmani, Agentic Code Review](https://addyosmani.com/blog/agentic-code-review/) · [Willison, Agentic Engineering Patterns](https://simonw.substack.com/p/agentic-engineering-patterns) · [Beck, Genie Lessons](https://newsletter.kentbeck.com/p/genie-lessons-nobody-wants-agents)

レビュー手順の数値と技法の出典:

| 主張 | 出典 |
|---|---|
| 見逃されるバグの半分は意味の誤りで、例外処理が多い | [Which bugs are missed in code reviews](https://arxiv.org/pdf/2205.09428) |
| 4 種のレビュアーの指摘の 93.4% は、1 つだけが見つけた | [Osmani](https://addyosmani.com/blog/agentic-code-review/) |
| LLM の判定には、位置・長さ・検証者ごとの偏りがある | [Justice or Prejudice?](https://arxiv.org/pdf/2410.02736) · [Are LLM Evaluators Really Narcissists?](https://arxiv.org/pdf/2601.22548) |
| 同じ文脈での自己修正は効きにくい | [LLMs Cannot Self-Correct Reasoning Yet](https://arxiv.org/abs/2310.01798) |
| 失敗が起きた後だと想像すると、原因を見つけやすい | [Performing a Project Premortem](https://www.researchgate.net/publication/3229642_Performing_a_Project_Premortem) |
| 大きな差分では、レビューが表面的になる | [AI Code Review](https://collinwilkins.com/articles/ai-code-review-best-practices-approaches-tools) |
| エージェントを増やしても 5〜10 体で頭打ちになる | [Understanding Agent Scaling via Diversity](https://arxiv.org/html/2602.03794v1) |
| サブエージェント 2 本で費用は 2.6〜5.9 倍になった | [The Subagent Tax](https://systima.ai/blog/subagent-tax) |
| 生成コードは存在しないパッケージを参照することがある | [AI Hallucinations in Production Code](https://www.devx.com/uncategorized/ai-hallucinations-production-code-risks-mitigations-2026/) |
| Core Web Vitals と WCAG 2.2 の基準 | [Core Web Vitals](https://www.corewebvitals.io/core-web-vitals/ultimate-checklist) · [WCAG 2.2](https://www.levelaccess.com/blog/wcag-2-2-aa-summary-and-checklist-for-website-owners/) |
| 本番投入前に見る項目 | [Google SRE](https://sre.google/sre-book/launch-checklist/) |
