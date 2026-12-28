#!/bin/bash
# Writes Generated/Registry/Registry.swift: the list of all folders in Converters/. Not in git.
# FC_ONLY=<Name> limits it to one converter.
source "$(dirname "$0")/lib.sh"
mkdir -p Generated/Registry
new="Generated/Registry/.new"
names=()
while IFS= read -r folder; do
  name="$(basename "$folder")"
  [[ -z "$(ls "$folder")" ]] && continue  # git leaves empty folders behind when it switches branches.
  check_name "$name"
  [[ -n "$(find "$folder/Sources" -name '*.swift' 2>/dev/null)" ]] || fail "Converters/$name has no Swift files in Sources/."
  [[ -n "$(find "$folder/Tests" -name '*.swift' 2>/dev/null)" ]] || fail "Converters/$name has no tests in Tests/."
  if [[ -z "${FC_ONLY:-}" || "$FC_ONLY" == "$name" ]]; then names+=("$name"); fi
done < <(find Converters -mindepth 1 -maxdepth 1 -type d -not -name '.*' | LC_ALL=C sort)
[[ ${#names[@]} -gt 0 ]] || fail "No converters found."
{
  echo "// Written by scripts/generate-registry.sh. Do not edit."
  echo "import ConverterCore"
  for name in "${names[@]}"; do echo "import ${name}Converter"; done
  echo
  echo "public let allConverters: [any Converter] = ["
  for name in "${names[@]}"; do echo "    ${name}Converter.converters,"; done
  echo "].flatMap { \$0 }"
} > "$new"
if cmp -s "$new" Generated/Registry/Registry.swift; then rm "$new"; else mv "$new" Generated/Registry/Registry.swift; fi
