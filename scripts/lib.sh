# Shared by the other scripts. ROOT is this checkout (a worktree has its own), MAIN the original one.
set -euo pipefail
export LC_ALL=en_US.UTF-8
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
COMMON="$(cd "$ROOT" && cd "$(git rev-parse --git-common-dir)" && pwd -P)"
MAIN="$(dirname "$COMMON")"
cd "$ROOT"

fail() { echo "ERROR: $*" >&2; exit 1; }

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
  scripts/generate-registry.sh
  scripts/fetch-tools.sh $FC_ONLY
  scripts/build-helpers.sh $FC_ONLY
  if [[ -z "$FC_ONLY" ]]; then scripts/fetch-sparkle.sh; fi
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
  swiftpm build --product CheckConverters
  "$(swiftpm build --show-bin-path)/CheckConverters" || fail "The converters have the problems listed above."
}
