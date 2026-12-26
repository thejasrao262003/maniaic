#!/bin/bash
# Makes test recordings with the built-in voices. Needs ffmpeg. Usage: make-fixtures.sh [folder]
set -euo pipefail
out="${1:-Fixtures}"; mkdir -p "$out"
make() { # name voice size rate extra-video-filter text
  say -v "$2" -r 175 -o "$out/$1.aiff" "$6"
  local d; d=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$out/$1.aiff")
  ffmpeg -v error -y -f lavfi -i "testsrc2=s=$3:r=$4:d=$d" -i "$out/$1.aiff" -vf "null$5" -c:v libx264 -preset veryfast -pix_fmt yuv420p -c:a aac -ar 48000 -shortest "$out/$1.mp4"
}
make garden Samantha 1280x720 30 "" "Hi, today I want to show you how I plan a small garden. [[slnc 1800]] The first thing you need is, um, the first thing you. [[slnc 1500]] The first thing you need is a notebook and a pencil. [[slnc 900]] Do not buy any plants before you measure the space. [[slnc 2200]] Most people waste money because they skip the measuring step. [[slnc 700]] My neighbour spent three hundred dollars on roses that never got any sun. [[slnc 1600]] My neighbour spent three hundred dollars on roses, and they never got any sun. [[slnc 1200]] Anyway, where was I. [[slnc 1900]] Tomatoes need six hours of light, but lettuce does not. [[slnc 800]] So watch your garden for one full day before you plant anything. [[slnc 1400]] That is the whole trick, and it costs nothing. [[slnc 600]] Thanks for watching, and good luck with your garden." &
make portrait Samantha 720x1280 30000/1001 ",hue=s=0.3" "Now let's talk about water. [[slnc 1500]] Water in the morning, um, not at night. [[slnc 1300]] Never water the leaves. [[slnc 1500]] You can use forty litres a week. [[slnc 1500]] You can use sixty litres a week. [[slnc 900]] That keeps the roots deep." &
wait
ffmpeg -v error -y -f lavfi -i "color=c=teal:s=640x480:r=25:d=6" -c:v libx264 -pix_fmt yuv420p "$out/silent.mp4"
cp "$out/portrait.aiff" "$out/voice-only.aiff"
