#!/bin/bash
# Gets the open source programs that converters declare in Converters/<Name>/Tools/*.tool.
# Each download is pinned by its SHA-256 checksum and kept in the main checkout's .tools/, shared by
# all worktrees. Nothing is installed on the Mac. Usage: scripts/fetch-tools.sh [Name]
source "$(dirname "$0")/lib.sh"
only="${1:-}"
cache="$MAIN/.tools"
staged="$ROOT/.build/tools"
work=""
trap '[[ -z "$work" ]] || rm -rf "$work"' EXIT

fetch() {  # $1: .tool file
  local file="$1" converter key value
  converter="$(basename "$(dirname "$(dirname "$file")")")"
  local name="" version="" url="" sha256="" licence="" licence_url="" archive="" program=""
  while IFS='=' read -r key value || [[ -n "$key" ]]; do
    case "$key" in
      ''|'#'*) ;;
      name|version|url|sha256|licence|licence_url|archive|program) printf -v "$key" '%s' "$value" ;;
      *) fail "$file: unknown line \"$key\"." ;;
    esac
  done < "$file"
  for key in name version url sha256 licence licence_url archive program; do
    [[ -n "${!key}" ]] || fail "$file: \"$key\" is missing."
  done
  [[ "$name" =~ ^[A-Za-z0-9._-]+$ && "$name" != .* ]] || fail "$file: the name may use letters, digits, dots and dashes."
  [[ "$sha256" =~ ^[0-9a-f]{64}$ ]] || fail "$file: sha256 must be 64 lower-case hex digits."
  [[ "$program" != /* && "$program" != *..* ]] || fail "$file: program must be a path inside the download."
  [[ "$url" == https://* || ( "$url" == file://* && -n "${FC_ALLOW_FILE_URLS:-}" ) ]] || fail "$file: the url must start with https://."
  case "$archive" in zip|tar|none) ;; *) fail "$file: archive must be zip, tar or none." ;; esac

  # The folder name holds the checksum and layout, so a changed .tool file never reuses an old download.
  local ready="$cache/$name-$version-${sha256:0:16}-$archive"
  if [[ ! -d "$ready" ]]; then
    mkdir -p "$cache"
    work="$(mktemp -d "$cache/.fetching.XXXXXX")"  # Not local: the exit trap tidies it up.
    echo "Getting $name $version for ${converter}…"
    if ! curl -fL --silent --show-error --max-time 900 -o "$work/download" "$url"; then fail "Could not download $url"; fi
    local actual; actual="$(shasum -a 256 "$work/download" | cut -d' ' -f1)"
    if [[ "$actual" != "$sha256" ]]; then
      fail "$name: wrong checksum, so it was thrown away. Expected $sha256, got $actual."
    fi
    mkdir "$work/files"
    case "$archive" in
      zip) /usr/bin/ditto -xk "$work/download" "$work/files" ;;
      tar) tar -xf "$work/download" -C "$work/files" ;;
      none) mkdir -p "$work/files/$(dirname "$program")"; cp "$work/download" "$work/files/$program"; chmod 755 "$work/files/$program" ;;
    esac
    [[ -x "$work/files/$program" ]] || fail "$file: $program is not a program in the download."
    # If another worktree finished first, use its copy.
    mv -n "$work/files" "$ready" 2>/dev/null || true
    rm -rf "$work"
  fi
  mkdir -p "$staged/$converter"
  rm -rf "${staged:?}/$converter/$name"
  cp -Rc "$ready" "$staged/$converter/$name" 2>/dev/null || cp -R "$ready" "$staged/$converter/$name"
}

rm -rf "$staged"
mkdir -p "$staged"
while IFS= read -r file; do fetch "$file"; done < <(find Converters -path "Converters/${only:-*}/Tools/*.tool" | LC_ALL=C sort)
