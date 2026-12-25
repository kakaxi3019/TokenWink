#!/bin/bash
# Standalone logo artwork only. No animation assets are bundled with the app.
set -euo pipefail
cd "$(dirname "$0")/.."
swift scripts/icon.swift --wink-frames
cd .build/demo
cp blink.txt readme-blink.txt
cp blink.txt standalone-blink.txt
printf 'file wink/0.png\nduration 0.84\nfile wink/0.png\n' >> standalone-blink.txt
printf 'file wink/0.png\nduration 0.16\n' >> readme-blink.txt
ffmpeg_bin="${FFMPEG:-ffmpeg}"
input=(-loglevel error -y -f concat -safe 0 -i standalone-blink.txt)
"$ffmpeg_bin" "${input[@]}" -filter_complex \
  'scale=256:256:flags=lanczos,split[a][b];[a]palettegen=reserve_transparent=1[p];[b][p]paletteuse=dither=bayer:bayer_scale=3' \
  -loop -1 TokenWink.gif
"$ffmpeg_bin" "${input[@]}" -plays 1 -final_delay 1/25 -f apng TokenWink.png
"$ffmpeg_bin" "${input[@]}" -filter_complex \
  'color=c=0xf4f5f7:s=512x512:r=25:d=2[bg];[bg][0:v]overlay=shortest=1,format=yuv420p' \
  -c:v libx264 -crf 14 -movflags +faststart -an TokenWink.mp4

# README: 40 CSS pixels at 2x, 0.60 s open-to-open, no loop extension.
"$ffmpeg_bin" -loglevel error -y -f concat -safe 0 -i readme-blink.txt -filter_complex \
  'scale=80:80:flags=lanczos,split[a][b];[a]palettegen=reserve_transparent=1[p];[b][p]paletteuse=dither=bayer:bayer_scale=3' \
  -loop -1 -final_delay 16 ../../docs/icon.gif
