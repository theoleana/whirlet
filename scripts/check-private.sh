#!/bin/bash
# Stops anything private from becoming public.
#   scripts/check-private.sh <file or folder>...   looks inside files
#   scripts/check-private.sh --commits <range>     looks at what commits add, their messages and their authors
# What to look for is private too, so it is kept outside git: .git/info/private-check.py and .git/info/private-words.
source "$(dirname "$0")/lib.sh"
check="$COMMON/info/private-check.py" words="$COMMON/info/private-words"
[[ -s "$check" && -s "$words" ]] || fail "The list of private things is missing ($check, $words). Nothing was checked."
[[ $# -gt 0 ]] || fail "Say what to check."
if [[ "$1" != --commits ]]; then exec python3 -I "$check" "Private check" "$@"; fi
range="${2:?}" work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git log --format='%an <%ae>%n%cn <%ce>%n%B' "$range" > "$work/messages.txt"
[[ -s "$work/messages.txt" ]] || { echo "No commits to check."; exit 0; }
git log -p --binary --no-color --format= "$range" | { grep -a '^+' || true; } > "$work/added.txt"
# Files as they are now too: pictures are packed in the list above.
mkdir "$work/files"
git diff --name-only --diff-filter=d "${range%%..*}" "${range##*..}" | while IFS= read -r file; do
  mkdir -p "$work/files/$(dirname "$file")"; git show "${range##*..}:$file" > "$work/files/$file"
done
if grep -aniE -f "$words" "$work/messages.txt" "$work/added.txt" | cut -c1-200 | sed "s|$work/||" | head -20 | grep .; then fail "These words must not become public."; fi
if git log --format='%ae%n%ce' "$range" | grep -v '@users.noreply.github.com$' | sort -u | grep .; then fail "These email addresses must not become public."; fi
python3 -I "$check" "Private check" "$work"
