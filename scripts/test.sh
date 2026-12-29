#!/bin/bash
# scripts/test.sh          all tests
# scripts/test.sh <Name>   one converter alone; the others are not even compiled
source "$(dirname "$0")/lib.sh"
if [[ $# -gt 0 ]]; then check_name "$1"; fi
prepare "${1:-}"
check_converters
# PDFs from web content are "printed" to a file. Those tests run apart, where no printer can be reached.
web="$(grep -l '^import WebPDF' Converters/${FC_ONLY:-*}/{Sources,Tests}/*.swift 2>/dev/null | cut -d/ -f2 | sort -u | sed 's/$/ConverterTests/' | tr '\n' '|' || true)"
if [[ -z "$FC_ONLY" ]]; then web+="FileConverterTests\\.WebRendererStressTests"; fi
web="${web%|}"
# Few workers, because several worktrees may be testing at once.
run=(test --parallel --num-workers 6)
if [[ -n "$FC_ONLY" ]]; then run=(test --parallel --num-workers 4 --filter "^${FC_ONLY}ConverterTests\\."); fi
if [[ -z "$web" ]]; then swiftpm "${run[@]}"; exit; fi

queue() { lpstat -W all -o 2>/dev/null | awk '{ print $1 }' | sort; }
before="$(queue)"
if [[ "$web" != "${FC_ONLY}ConverterTests" ]]; then swiftpm "${run[@]}" --skip "^($web)"; else swiftpm build --build-tests; fi
FC_PRINTING_BLOCKED=1 sandbox-exec -f scripts/no-printing.sb \
  swift test --scratch-path "$SCRATCH" --manifest-cache none --disable-keychain --disable-sandbox --skip-build --parallel --num-workers 4 --filter "^($web)"
[[ "$(queue)" == "$before" ]] || fail "The print queue changed during the tests. Look at it with lpstat before running them again."
