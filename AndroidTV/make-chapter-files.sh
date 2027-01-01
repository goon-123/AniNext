#!/usr/bin/env bash
# The small files ChapterReaderTest reads.
set -euo pipefail
cd "$(dirname "$0")/app/src/test/resources"
list=$(mktemp); trap 'rm -f "$list"' EXIT
{
  echo ';FFMETADATA1'
  while IFS='|' read -r from to name; do printf '[CHAPTER]\nTIMEBASE=1/1000\nSTART=%s\nEND=%s\ntitle=%s\n' "$from" "$to" "$name"; done <<'LIST'
0|2000|Prologue
2000|4000|Opening
4000|8500|Épisode 話
8500|10000|Ending
LIST
} > "$list"
picture=(-f lavfi -i "color=c=black:size=32x32:rate=2:duration=10")
ffmpeg -v error -y "${picture[@]}" -i "$list" -map_metadata 1 -c:v mpeg4 front.mkv
ffmpeg -v error -y "${picture[@]}" -c:v mpeg4 none.mkv
ffmpeg -v error -y "${picture[@]}" -i "$list" -map_metadata 1 -c:v mpeg4 chapters.mp4
