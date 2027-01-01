#!/usr/bin/env bash
# A minute of test picture with a tone, chapters and styled subtitles that no flag says to show, for PlaysOnTVTest.
# Then the same as files a TV often can't play by itself, and in HEVC, which most can.
set -euo pipefail
cd "$(dirname "$0")"
folder=app/src/androidTest/assets; mkdir -p "$folder"
subtitles=$(mktemp --suffix=.ass); chapters=$(mktemp); trap 'rm -f "$subtitles" "$chapters"' EXIT
{
  echo ';FFMETADATA1'
  while read -r from to name; do printf '[CHAPTER]\nTIMEBASE=1/1\nSTART=%s\nEND=%s\ntitle=%s\n' "$from" "$to" "$name"; done <<'LIST'
0 10 Prologue
10 25 Opening
25 50 Episode
50 60 Ending
LIST
} > "$chapters"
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
picture=(-f lavfi -i testsrc2=size=640x360:rate=24:duration=60 -f lavfi -i sine=frequency=440:duration=60 -i "$subtitles" -i "$chapters")
tracks=(-map 0 -map 1 -map 2 -map_metadata 3 -metadata:s:a:0 language=jpn -metadata:s:s:0 language=eng)
avc=(-c:v libx264 -preset veryfast -g 48 -b:v 400k)
ffmpeg -v error -y "${picture[@]}" "${tracks[@]}" "${avc[@]}" -pix_fmt yuv420p -c:a aac -b:a 64k -c:s ass -disposition:s:0 0 "$folder/test.mkv" &
ffmpeg -v error -y "${picture[@]}" "${tracks[@]}" "${avc[@]}" -pix_fmt yuv420p10le -c:a dca -strict -2 -ar 48000 -b:a 384k -c:s ass -disposition:s:0 0 "$folder/hi10p.mkv" &
ffmpeg -v error -y "${picture[@]}" "${tracks[@]}" -c:v libx265 -x265-params log-level=error -preset ultrafast -pix_fmt yuv420p -b:v 400k -c:a aac -b:a 64k -c:s ass -disposition:s:0 0 "$folder/hevc.mkv" &
ffmpeg -v error -y "${picture[@]}" -map 0 -map 1 -c:v wmv2 -b:v 700k -c:a wmav2 "$folder/old.wmv" &
# Japanese by default, and English. Signs apart from the dialogue.
ffmpeg -v error -y "${picture[@]}" -map 0 -map 1 -map 1 -map 2 -map 2 -map_metadata 3 "${avc[@]}" -pix_fmt yuv420p -c:a aac -b:a 64k -c:s ass \
  -metadata:s:a:0 language=jpn -metadata:s:a:1 language=eng -metadata:s:a:1 title=Dub -disposition:a:0 default -disposition:a:1 0 \
  -metadata:s:s:0 language=eng -metadata:s:s:0 title=Dialogue -metadata:s:s:1 language=eng -metadata:s:s:1 "title=Signs & Songs" -disposition:s:0 default -disposition:s:1 0 "$folder/dual.mkv" &
for job in $(jobs -p); do wait "$job"; done
