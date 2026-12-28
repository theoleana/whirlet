#!/bin/bash
# Fills in the template as Converters/<Name> in this checkout.
source "$(dirname "$0")/lib.sh"
check_name "${1:-}"
name="$1" target="Converters/$1"
[[ ! -e "$target" ]] || fail "$target already exists."
id="$(sed -E 's/([a-z0-9])([A-Z])/\1-\2/g; s/([A-Z]+)([A-Z][a-z])/\1-\2/g' <<< "$name" | tr 'A-Z' 'a-z')"
cp -R templates/Converter "$target"
while IFS= read -r file; do
  sed -i '' -e "s/__NAME__/$name/g" -e "s/__ID__/$id/g" "$file"
  case "$file" in *.template) mv "$file" "$(dirname "$file")/$(basename "$file" .template | sed "s/NAME/$name/")" ;; esac
done < <(find "$target" -type f)
echo "Created $target. See docs/ADDING_A_CONVERTER.md."
