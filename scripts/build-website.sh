#!/usr/bin/env bash
# Puts the website together: build-website.sh <tracker data folder> <output folder>
# The front page is website/, the extension tracker's page is under extensions/.
set -euo pipefail
cd "$(dirname "$0")/.."
tracker=$1 out=$2
mkdir -p "$out/screens" "$out/extensions"
cp website/* "$out/"
# The links follow the repository when it gets another name.
repo=${GITHUB_REPOSITORY:-goon-123/AnimeCompanion}
sed -i.bak "s#goon-123/AnimeCompanion#$repo#g; s#goon-123.github.io/AnimeCompanion#${repo%%/*}.github.io/${repo#*/}#g" "$out/index.html" && rm "$out/index.html.bak"
cp docs/assets/screenshots/*-0.62.jpg "$out/screens/"
cp "$tracker/index.html" "$tracker/data.json" "$out/extensions/"
# Every picture and page the front page names has to be there.
grep -oE '(src|href|poster)="[^":#]+"' website/index.html | sed -E 's/^[a-z]+="(.*)"$/\1/' | sort -u | while read -r file; do
  [ -e "$out/$file" ] || { echo "Missing on the website: $file" >&2; exit 1; }
done
