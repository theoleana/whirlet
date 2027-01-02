#!/bin/bash
# Merges one finished converter branch, safely. One merge at a time, for all worktrees.
#   scripts/merge-converter.sh <Name>              merge converter/<Name> into main
#   scripts/merge-converter.sh <Name> --into X     into another branch that is checked out somewhere
#   ... --allow-shared                             the branch may change shared files (agree on it first)
# It rebases the branch, checks it for private things, runs all tests on the result and only then moves the target forward.
# If anything fails up to there, the target is unchanged. After a merge into main it pushes main to
# GitHub (origin), if there is one. A failed push never undoes the merge; the exit code is then 3.
# It never forces, resets or throws away work.
source "$(dirname "$0")/lib.sh"
check_name "${1:-}"
name="$1" branch="converter/$1" target=main shared=no
shift
while [[ $# -gt 0 ]]; do
  case "$1" in
    --into) target="${2:?}"; shift 2 ;;
    --allow-shared) shared=yes; shift ;;
    *) fail "Unknown option $1" ;;
  esac
done

checkout_of() {  # folder where a branch is checked out
  git worktree list --porcelain | awk -v b="branch refs/heads/$1" '/^worktree /{ w = substr($0, 10) } $0 == b { print w }'
}

lock="$COMMON/fc-merge.lock"
for attempt in $(seq 1 900); do
  if mkdir "$lock" 2>/dev/null; then break; fi
  owner="$(cat "$lock/pid" 2>/dev/null || true)"
  if [[ -n "$owner" ]] && ! kill -0 "$owner" 2>/dev/null; then
    fail "A merge stopped halfway (process $owner is gone). Check 'git status' in its worktree, then remove: $lock"
  fi
  [[ "$attempt" == 1 ]] && echo "Waiting for another merge to finish…"
  [[ "$attempt" == 900 ]] && fail "Another merge has held the lock for 30 minutes: $lock"
  sleep 2
done
echo $$ > "$lock/pid"
trap 'rm -f "$lock/pid"; rmdir "$lock" 2>/dev/null || true' EXIT

work="$(checkout_of "$branch")"; into="$(checkout_of "$target")"
[[ -n "$work" ]] || fail "$branch is not checked out in a worktree."
[[ -n "$into" ]] || fail "$target is not checked out anywhere."
[[ -z "$(git -C "$work" status --porcelain)" ]] || fail "$work has uncommitted changes. Commit them first."
[[ -z "$(git -C "$into" status --porcelain)" ]] || fail "$into has uncommitted changes. Commit them first."
[[ -n "$(git rev-list "$target..$branch")" ]] || fail "$branch has nothing new."

outside="$(git diff --name-only "$target...$branch" | grep -v "^Converters/$name/" || true)"
if [[ -n "$outside" && "$shared" == no ]]; then
  echo "$outside" >&2
  fail "$branch changes files outside Converters/$name (listed above). Move that work to its own branch, or use --allow-shared if it was agreed."
fi

before="$(git rev-parse "$target")"
if ! git -C "$work" rebase -q "$target"; then
  git -C "$work" rebase --abort
  fail "$branch conflicts with $target. It is back as it was; rebase it by hand in $work."
fi
if [[ "$target" == main ]]; then "$work/scripts/check-private.sh" --commits "$target..$branch" || fail "$branch would make something private public. $target is unchanged; fix it in $work."; fi
"$work/scripts/test.sh" || fail "Tests failed after rebasing. $target is unchanged; fix it in $work."
[[ "$(git rev-parse "$target")" == "$before" ]] || fail "$target moved during the tests. Run this again."
[[ -z "$(git -C "$work" status --porcelain)" ]] || fail "The tests left changes in $work. $target is unchanged."
git -C "$into" merge -q --ff-only "$branch"
echo "Merged $branch into $target at $(git rev-parse --short "$target")."
[[ "$target" == main ]] || exit 0
echo "To update the real app: scripts/release.sh"
if git remote get-url origin >/dev/null 2>&1; then
  if GIT_TERMINAL_PROMPT=0 git push -q origin main; then
    echo "Pushed main to GitHub."
  else
    echo "WARNING: The merge into main is done, but pushing it to GitHub failed (see above)." >&2
    echo "Don't merge again and don't force. Fix the cause, then run: git push origin main" >&2
    exit 3
  fi
fi
