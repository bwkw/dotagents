#!/usr/bin/env bash
# 推敲スキルを導入した人にだけ、セッションの最初に使い方を渡す。
if [[ ! -r "$HOME/.agents/skills/yomiyasu/SKILL.md" ]]; then
  echo '{}'
  exit 0
fi

policy='[dotagents] 人に届ける日本語（PR の説明、ADR、設計・仕様・修正計画、レビュー、調査・監査・検証の報告、返信など）は、出す前に yomiyasu で推敲する。まとまった文書や報告は yomiyasu の手順と付属検査を通し、短い返信や途中経過は一度読んだ原則に沿って読み直す。依頼された言語・書式を優先し、見出しと順序、判断とその理由、条件・数値・未確認事項を保つ。コード・ログ・引用・URL は原文のまま扱う。'
if [[ "${1:-}" == cursor ]]; then
  printf '{"additional_context":"%s"}\n' "$policy"
else
  printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"%s"}}\n' "$policy"
fi
