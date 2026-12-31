#!/usr/bin/env bash
# A minute of test picture with a tone and styled subtitles that no flag says to show, for PlaysOnTVTest.
set -euo pipefail
cd "$(dirname "$0")"
folder=app/src/androidTest/assets; mkdir -p "$folder"
subtitles=$(mktemp --suffix=.ass); trap 'rm -f "$subtitles"' EXIT
cat > "$subtitles" <<'ASS'
[Script Info]
ScriptType: v4.00+
PlayResX: 640
PlayResY: 360

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,Sans,26,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,0,2,10,10,20,1
Style: Sign,Sans,30,&H004A5AFF,&H000000FF,&H00FFFFFF,&H00000000,1,0,0,0,100,100,0,0,1,3,0,7,10,10,10,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
ASS
# A new line every two seconds, as in a real episode: playback starts in the middle.
for ((from = 0; from < 60; from += 2)); do
  time=$(printf '0:00:%02d.00,0:00:%02d.90' "$from" $((from + 1)))
  echo "Dialogue: 0,$time,Default,,0,0,0,,Line of dialogue at $from"
  echo "Dialogue: 0,$time,Sign,,0,0,0,,{\\pos(60,60)\\frz12}A tilted sign"
done >> "$subtitles"
ffmpeg -v error -y -f lavfi -i testsrc2=size=640x360:rate=24:duration=60 -f lavfi -i sine=frequency=440:duration=60 -i "$subtitles" \
  -map 0 -map 1 -map 2 -c:v libx264 -preset veryfast -pix_fmt yuv420p -g 48 -b:v 400k -c:a aac -b:a 64k -c:s ass \
  -metadata:s:a:0 language=jpn -metadata:s:s:0 language=eng -disposition:s:0 0 "$folder/test.mkv"
