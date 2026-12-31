#!/usr/bin/env bash
# このリポジトリに合うプロファイルの絶対パスを 1 行出す。結果の読み方は profile.md。
# 引数を取らない。スキルの許可リストが、このパスだけを確認なしで実行できるようにするため。
repo="$(node -p 'require(process.env.HOME + "/.claude/.dotagents-managed.json").repo' 2>/dev/null)"
[[ -f "$repo/scripts/gate.sh" ]] || { echo "dotagents が導入されていない" >&2; exit 2; }
exec bash "$repo/scripts/gate.sh" profile
