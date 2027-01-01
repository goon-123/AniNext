#!/bin/bash
# The one-second video with a subtitle that VlcFonts plays. Its result is in the repository.
set -eu
cd "$(dirname "$0")"
subtitles=$(mktemp --suffix=.srt); trap 'rm -f "$subtitles"' EXIT
printf '1\n00:00:00,000 --> 00:00:01,000\nAa\n' > "$subtitles"
ffmpeg -v error -y -bitexact -f lavfi -i color=black:size=64x64:rate=5:duration=1 -i "$subtitles" -map 0 -map 1 -c:v libx264 -c:s ass -disposition:s:0 default app/src/main/assets/letters.mkv
