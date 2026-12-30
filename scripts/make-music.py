#!/usr/bin/env python3
"""Prepares Sounds/Music from the original public domain (CC0) files: trims silence, evens out the loudness, makes them small.
usage: make-music.py <folder with the original mp3 files>    Needs ffmpeg. The files came from https://archive.org/details/freepd, a copy of FreePD.com."""
import concurrent.futures as cf, json, os, re, subprocess as p, sys
from urllib.parse import quote
# folder on the archive | title | composer | mood | words to find it by
TRACKS = """upbeat|City Sunshine|Kevin MacLeod|Upbeat|happy sunny travel vlog summer
upbeat|Funshine|Kevin MacLeod|Upbeat|happy bright family fun
upbeat|Stereotype News|Rafael Krux|Upbeat|news corporate intro business
upbeat|Inventing Flight|Bryan Teoh|Upbeat|hopeful indie travel uplifting
misc|Energizing|Kevin MacLeod|Upbeat|sport workout energy
misc|Celebration|Alexander Nakarada|Upbeat|party folk joyful
featured|Study and Relax|Kevin MacLeod|Calm|lofi chill study background talk
misc|Infinite Wonder|Kevin MacLeod|Calm|ambient space slow documentary
upbeat|Be Chillin|Alexander Nakarada|Calm|relaxed chill beach easy
scoring|Slice of Life|Bryan Teoh|Calm|daily gentle vlog home
romantic|Parhelion|Alexander Nakarada|Emotional|piano touching sad beautiful
romantic|Isolation Waltz|Bryan Teoh|Emotional|waltz lonely piano nostalgic
romantic|Champ de tournesol|Komiku|Emotional|sunflowers tender memory
epic|Emotional Blockbuster 2|Rafael Krux|Emotional|cinematic strings film swell
epic|Epic Blockbuster 2|Rafael Krux|Epic|trailer cinematic orchestra battle
epic|Adventure|Rafael Krux|Epic|journey hero orchestra quest
epic|Strength of the Titans|Kevin MacLeod|Epic|drums war power trailer
epic|Fanfare X|Alexander Nakarada|Epic|brass intro opening award
scoring|Final Step|Rafael Krux|Tense|suspense thriller countdown
scoring|Driving Concern|Kevin MacLeod|Tense|investigation crime documentary pulse
scoring|Patron Saint of Heists|Bryan Teoh|Tense|heist sneaky spy plan
horror|Hidden Truth|Rafael Krux|Tense|mystery dark horror secret
electronic|Chronos|Alexander Nakarada|Electronic|synth tech gaming fast
electronic|Fireworks|Alexander Nakarada|Electronic|dance edm party drop
electronic|Hippety Hop|Alexander Nakarada|Electronic|hip hop beat street
electronic|Arpent|Kevin MacLeod|Electronic|synth retro technology
comedy|Managing Mischief|Bryan Teoh|Playful|funny sneaky cartoon comedy
comedy|Busybody|Bryan Teoh|Playful|funny busy cooking quirky
comedy|Silly Intro|Alexander Nakarada|Playful|funny short opening jingle
comedy|The Entertainer|Kevin MacLeod|Playful|ragtime piano silent film old
misc|Funkeriffic|Kevin MacLeod|Groove|funk bass cool
misc|Downtown Boogie|Bryan Teoh|Groove|boogie city drive funk
world|Be Jammin|Alexander Nakarada|World|reggae island beach
world|Bollywood Groove|Kevin MacLeod|World|india dance festival
world|Le Baguette|Alexander Nakarada|World|france paris cafe accordion
world|The Desert|Alexander Nakarada|World|arabic middle east travel""".splitlines()
raw, out = sys.argv[1], os.path.join(os.path.dirname(__file__), "..", "Sounds")
def make(line):
    where, title, by, mood, words = line.split("|"); src, name = f"{raw}/{title}.mp3", f"Music/{title}.m4a"
    log = p.run(["ffmpeg", "-hide_banner", "-i", src, "-af", "ebur128=peak=true,silencedetect=n=-52dB:d=0.3", "-f", "null", "-"], capture_output=True, text=True).stderr
    end = log[log.rfind("Summary"):]; loud = float(re.search(r"I:\s+(-?[\d.]+)", end)[1]); h, m, s = re.search(r"Duration: (\d+):(\d+):([\d.]+)", log).groups(); total = int(h) * 3600 + int(m) * 60 + float(s)
    quiet = [(float(a), float(b)) for a, b in re.findall(r"silence_start: (-?[\d.]+)[\s\S]*?silence_end: ([\d.]+)", log)]
    a = max(0, quiet[0][1] - 0.02) if quiet and quiet[0][0] < 0.1 else 0; b = min(total, quiet[-1][0] + 0.35) if quiet and quiet[-1][1] > total - 0.3 else total
    p.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-ss", f"{a:.3f}", "-to", f"{b:.3f}", "-i", src, "-map", "0:a:0", "-map_metadata", "-1", "-af", f"volume={-16 - loud:.2f}dB,alimiter=limit=0.89:level=false,afade=t=out:st={b - a - 0.25:.3f}:d=0.25,aresample=48000", "-ac", "2", "-c:a", "aac_at", "-b:a", "112k", os.path.join(out, name)], check=True)
    return dict(title=title, by=by, group=mood, words=words, file=name, seconds=round(b - a, 2), source=f"https://archive.org/download/freepd/{where}/{quote(title)}.mp3")
if __name__ == "__main__":
    os.makedirs(os.path.join(out, "Music"), exist_ok=True)
    with cf.ThreadPoolExecutor(4) as e: made = list(e.map(make, TRACKS))
    f = os.path.join(out, "library.json"); old = [x for x in (json.load(open(f)) if os.path.exists(f) else []) if x.get("effect")]
    json.dump(made + old, open(f, "w"), indent=1, ensure_ascii=False); print(len(made), "tracks")
