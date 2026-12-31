#!/usr/bin/env bash
# A minute of test picture with a tone and styled subtitles, for PlaysOnTVTest.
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
Dialogue: 0,0:00:00.00,0:01:00.00,Default,,0,0,0,,A line of dialogue
Dialogue: 0,0:00:00.00,0:01:00.00,Sign,,0,0,0,,{\pos(60,60)\frz12}A tilted sign
ASS
ffmpeg -v error -y -f lavfi -i testsrc2=size=640x360:rate=24:duration=60 -f lavfi -i sine=frequency=440:duration=60 -i "$subtitles" \
  -map 0 -map 1 -map 2 -c:v libx264 -preset veryfast -pix_fmt yuv420p -g 48 -b:v 400k -c:a aac -b:a 64k -c:s ass \
  -metadata:s:a:0 language=jpn -metadata:s:s:0 language=eng -disposition:s:0 default "$folder/test.mkv"
