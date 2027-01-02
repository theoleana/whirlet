#!/bin/bash
# Prints one line per part, or what failed. Full output: .build/logs/. FC_VERBOSE=1 shows everything.
# scripts/test.sh                  all tests
# scripts/test.sh <Name>...        these converters, each alone; the others are not even compiled
# scripts/test.sh App [Class]      the app's own tests, or only one class of them
# scripts/test.sh Core [Class]     the same for Core
# scripts/test.sh --changed        what this branch changed since main. Merging still runs everything.
source "$(dirname "$0")/lib.sh"

if [[ "${1:-}" == --changed ]]; then
  files="$({ git diff --name-only "$(git merge-base main HEAD)"; git ls-files --others --exclude-standard; } | sort -u)"
  parts="$(sed -nE 's|^Converters/([^/]+)/.*|\1|p' <<< "$files" | sort -u)"
  if grep -qE '^(Package\.swift|TestKit/|Support/|Tools/|scripts/|templates/)' <<< "$files"; then echo "Shared files changed: testing everything."; exec "$0"; fi
  if grep -q '^Core/' <<< "$files"; then parts+=$'\nCore\nApp'; elif grep -qE '^App/' <<< "$files"; then parts+=$'\nApp'; fi
  [[ -n "${parts//[[:space:]]/}" ]] || { echo "Nothing to test: no code changed."; exit 0; }
  for part in $parts; do
    if [[ "$part" != Core && "$part" != App && ! -d "Converters/$part/Sources" ]]; then echo "Converters/$part was removed: testing everything."; exec "$0"; fi
  done
  for part in $parts; do "$0" "$part"; done
  exit
fi
if [[ $# -gt 1 && "$1" != App && "$1" != Core ]]; then for name in "$@"; do "$0" "$name"; done; exit; fi

label="${1:-everything}" only="" filter="" class="${2:-}"
if [[ -n "$class" ]]; then [[ "$class" =~ ^[A-Za-z0-9_]+$ ]] || fail "Give the name of a test class."; label+=" $class"; fi
case "${1:-}" in
  "") ;;
  App) filter="^FileConverterTests\\.${class:+$class/}" ;;
  Core) filter="^ConverterCoreTests\\.${class:+$class/}" ;;
  *) check_name "$1"; only="$1" filter="^$1ConverterTests\\." ;;
esac
started=$SECONDS passed=0
rm -f "$ROOT"/.build/logs/{compile-check,compile-tests,tests,tests-web}.log  # Or an earlier run's warnings would be counted.
prepare "$only"
check_converters

# Runs tests and counts them. A filter that matches nothing is a mistake, not a pass.
count() {  # $1: name of the log, the rest: the command
  local log="$1" n; shift
  quiet "$log" "$@"
  [[ -z "${FC_VERBOSE:-}" ]] || return 0
  n="$(tr '\r' '\n' < "$ROOT/.build/logs/$log.log" | sed -nE 's|^\[([0-9]+)/([0-9]+)\] Testing .*|\2|p' | tail -1)"
  [[ -n "$n" ]] || fail "No tests ran for $label. See $ROOT/.build/logs/$log.log"
  passed=$((passed + n))
}

# PDFs from web content are "printed" to a file. Those tests run apart, where no printer can be reached.
web=""
if [[ -z "$filter" || -n "$only" ]]; then
  web="$(grep -l '^import WebPDF' Converters/${only:-*}/{Sources,Tests}/*.swift 2>/dev/null | cut -d/ -f2 | sort -u | sed 's/$/ConverterTests/' | tr '\n' '|' || true)"
fi
stress='FileConverterTests\.WebRendererStressTests'
if [[ -z "$filter" ]] || [[ "${1:-}" == App && ( -z "$class" || "$class" == WebRendererStressTests ) ]]; then web+="$stress"; fi
web="${web%|}"
# Few workers, because several worktrees may be testing at once.
run=(test --parallel --num-workers 6)
if [[ -n "$only" ]]; then run=(test --parallel --num-workers 4); fi
if [[ -n "$filter" ]]; then run+=(--filter "$filter"); fi

queue() { lpstat -W all -o 2>/dev/null | awk '{ print $1 }' | sort; }
before="$(queue)"
if [[ -z "$web" ]]; then count tests swiftpm "${run[@]}"
elif [[ "$web" == "${only}ConverterTests" || "$class" == WebRendererStressTests ]]; then quiet compile-tests swiftpm build --build-tests
else count tests swiftpm "${run[@]}" --skip "^($web)"; fi
if [[ -n "$web" ]]; then
  export FC_PRINTING_BLOCKED=1
  count tests-web sandbox-exec -f scripts/no-printing.sb \
    swift test --scratch-path "$SCRATCH" --manifest-cache none --disable-keychain --disable-sandbox --skip-build --parallel --num-workers 4 --filter "^($web)"
  [[ "$(queue)" == "$before" ]] || fail "The print queue changed during the tests. Look at it with lpstat before running them again."
fi
warnings="$(cat .build/logs/{compile-check,compile-tests,tests}.log 2>/dev/null | grep 'warning:' | sort -u | wc -l | tr -d ' ' || true)"
echo "PASSED $label: $passed tests in $((SECONDS - started)) s$([[ "$warnings" == 0 ]] || echo ", $warnings compiler warnings in .build/logs")"
