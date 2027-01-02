# Shared by the other scripts. ROOT is this checkout (a worktree has its own), MAIN the original one.
set -euo pipefail
export LC_ALL=en_US.UTF-8
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
COMMON="$(cd "$ROOT" && cd "$(git rev-parse --git-common-dir)" && pwd -P)"
MAIN="$(dirname "$COMMON")"
cd "$ROOT"

fail() { echo "ERROR: $*" >&2; exit 1; }

# Runs one command with its output in .build/logs/<name>.log, and shows only what matters if it fails.
# FC_VERBOSE=1 shows everything. Give it a single command: in a function, a failure halfway would go unnoticed.
quiet() {
  local log="$ROOT/.build/logs/$1.log" code=0; shift
  if [[ -n "${FC_VERBOSE:-}" ]]; then "$@"; return; fi
  mkdir -p "$ROOT/.build/logs"
  "$@" > "$log" 2>&1 || code=$?
  [[ "$code" != 0 ]] || return 0
  { grep -E 'error:|ERROR|Fatal|[Cc]rash|unexpected signal' "$log" | grep -v '^\[[0-9]*/' | awk '!seen[$0]++' | cut -c1-400 | head -25 || true; } >&2
  echo "FAILED ($code). The last lines, and everything in $log:" >&2
  tail -n 8 "$log" | cut -c1-300 >&2
  return "$code"
}

check_name() {
  [[ "${1:-}" =~ ^[A-Z][A-Za-z0-9]+$ ]] || fail "Give a converter name in CamelCase, such as VideoToMP4."
}

# Builds one converter ($1) or everything (no argument), always in this checkout's own folders.
prepare() {
  export FC_ONLY="${1:-}"
  SCRATCH="$ROOT/.build/${FC_ONLY:-all}"
  mkdir -p "$SCRATCH" "$ROOT/.build/tmp"
  export TMPDIR="$ROOT/.build/tmp/"
  if [[ -n "$FC_ONLY" ]]; then [[ -d "Converters/$FC_ONLY/Sources" ]] || fail "There is no Converters/$FC_ONLY/Sources."; fi
  quiet registry scripts/generate-registry.sh
  quiet tools scripts/fetch-tools.sh $FC_ONLY
  quiet helpers scripts/build-helpers.sh $FC_ONLY
  if [[ -z "$FC_ONLY" ]]; then quiet sparkle scripts/fetch-sparkle.sh; fi
  export FC_TOOLS_DIR="$ROOT/.build/tools"
}

# --manifest-cache none: SwiftPM otherwise remembers the old list of converter folders.
# --disable-keychain: nothing here needs a password, and SwiftPM would otherwise ask to look for one.
swiftpm() {
  local command="$1"; shift
  swift "$command" --scratch-path "$SCRATCH" --manifest-cache none --disable-keychain "$@"
}

# Compiles and runs the checks: duplicate IDs, clashing options, missing tools.
check_converters() {
  quiet compile-check swiftpm build --product CheckConverters
  quiet check "$(swiftpm build --show-bin-path)/CheckConverters" || fail "The converters have the problems listed above."
}
