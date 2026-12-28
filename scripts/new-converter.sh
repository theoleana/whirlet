#!/bin/bash
# Starts work on a converter: its own branch (converter/<Name>) and worktree (.worktrees/<Name>),
# with the template filled in. Usage: scripts/new-converter.sh <Name> [base branch]
source "$(dirname "$0")/lib.sh"
check_name "${1:-}"
name="$1" base="${2:-main}" worktree="$MAIN/.worktrees/$1"
[[ ! -e "$worktree" ]] || fail "$worktree already exists."
git show-ref --verify --quiet "refs/heads/converter/$name" && fail "The branch converter/$name already exists. To get it back: git worktree add \".worktrees/$name\" \"converter/$name\""
git worktree add -q -b "converter/$name" "$worktree" "$base"
if git cat-file -e "$base:Converters/$name/Sources" 2>/dev/null; then
  echo "Converters/$name exists already; you are set to change it."
else
  "$worktree/scripts/scaffold.sh" "$name"
fi
echo "Work here: $worktree"
