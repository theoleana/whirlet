#!/bin/bash
# Finds code without reading whole files. Made fresh each time, so it is never out of date.
#   scripts/outline.sh App|Core|Support      every file there: lines, and what it is for
#   scripts/outline.sh <file.swift>...       its types and functions, with line numbers
#   scripts/outline.sh <word>                the files whose name or description has the word
source "$(dirname "$0")/lib.sh"
[[ $# -gt 0 ]] || { sed -n '2,5p' "$0" | cut -c3-; exit; }
if [[ -f "$1" ]]; then
  for file in "$@"; do
    echo "$file ($(wc -l < "$file" | tr -d ' ') lines)"
    grep -nE '^ {0,4}((public|private|fileprivate|internal|open|final|static|override|@[A-Za-z]+(\([^)]*\))?|lazy|mutating|convenience|indirect|nonisolated|required) )*(class|struct|enum|protocol|extension|actor|func|init|var [A-Za-z]+:? .*\{ *$)' "$file" | sed -E 's/ *\{.*$//; s/: {4}/:  /; s/(private|fileprivate|public|override|final) //g' | cut -c1-130
  done
  exit
fi
folders=(App/Sources Core/Sources Support TestKit Tools Converters) word="$1"
case "$1" in App|Core) folders=("$1/Sources") word="" ;; Support) folders=(Support TestKit Tools) word="" ;; esac
find "${folders[@]}" -name '*.swift' -not -path '*/Vendor/*' | LC_ALL=C sort | while IFS= read -r file; do
  about="$(grep -m1 -E '^// ?|^/// ?' "$file" | sed -E 's|^///? ?||' | cut -c1-110 || true)"
  line="$file $(wc -l < "$file" | tr -d ' ')  $about"
  if [[ -z "$word" ]] || grep -qi -- "$word" <<< "$line"; then echo "$line"; fi
done
