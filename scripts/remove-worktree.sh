#!/bin/bash
# Tidies up after a merge: removes .worktrees/<Name> and the branch converter/<Name>.
# Git refuses if anything is uncommitted; this refuses if the branch is not merged into main
# (or into the branch given as second argument).
source "$(dirname "$0")/lib.sh"
check_name "${1:-}"
name="$1" merged_into="${2:-main}" worktree="$MAIN/.worktrees/$1" branch="converter/$1"
cd "$MAIN"
git merge-base --is-ancestor "$branch" "$merged_into" || fail "$branch is not merged into $merged_into. Nothing was removed."
git worktree remove "$worktree"
git update-ref -d "refs/heads/$branch" "$(git rev-parse "refs/heads/$branch")"
echo "Removed $worktree and $branch."
