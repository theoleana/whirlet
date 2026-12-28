#!/bin/bash
# scripts/test.sh          all tests
# scripts/test.sh <Name>   one converter alone; the others are not even compiled
source "$(dirname "$0")/lib.sh"
if [[ $# -gt 0 ]]; then check_name "$1"; fi
prepare "${1:-}"
check_converters
# Few workers, because several worktrees may be testing at once.
if [[ -n "$FC_ONLY" ]]; then
  swiftpm test --parallel --num-workers 4 --filter "^${FC_ONLY}ConverterTests\\."
else
  swiftpm test --parallel --num-workers 6
fi
