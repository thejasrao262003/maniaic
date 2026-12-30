#!/usr/bin/env python3
"""Prepares Sounds/Recorded from public domain (CC0) recordings on Wikimedia Commons: takes the useful part and evens out the loudness.
usage: make-recordings.py <folder with the original files>    Needs ffmpeg."""
import json, os, re, subprocess as p, sys
# original file | name | recorded by | group | words to find it by | from | to | loudness
ROWS = """Light-Rain-Distant-Thunder-July-5th-2016.wav|Rain and far thunder|kvgarlic|Places|real rain storm weather calm|72|98|-22|Light_Rain_Distant_Thunder_July_5th_2016.wav
Tonitrus.ogg|Rolling thunder|Mysid|Places|real thunder storm weather|0|29.5|-17|Tonitrus.ogg
433589-jackthemurray-stream-river-water-up-close.wav|River up close|jackthemurray|Places|real water stream nature calm|10|34|-22|433589_jackthemurray_stream-river-water-up-close.wav
Waidachswald-Oberschefflenz-Abend-20250616-2005.ogg|Forest in the evening|Evillan|Places|real birds nature summer calm|20|46|-22|Waidachswald_Oberschefflenz_Abend_20250616_2005.ogg
211146-unfa-another-crowd.flac|Busy place|unfa|Places|real crowd people market street talking|8|32|-21|211146_unfa_another-crowd.flac
360703-eguobyte-large-crowd-medium-distance-stereo.wav|A thousand people|eguobyte|Places|real crowd people hall talking event|4|28|-21|360703_eguobyte_large-crowd-medium-distance-stereo.wav
442697-SBssa-Crowd-Talking-003.wav|People talking|SoundSnap|Places|real crowd cafe restaurant party chatter|10|34|-21|442697-SBssa-Crowd_Talking_003.wav
277021-sandermotions-applause-2.wav|Concert hall applause|Sandermotions|Places|real clap audience theatre|0|6.2|-17|277021_sandermotions_applause-2.wav
Sound-Effects-Applause-after-a-concert.ogg|Long applause|Amada44|Places|real clap audience cheering concert|0|18|-17|Sound_Effects_-_Applause_after_a_concert.ogg
Holga-shuttersound.ogg|Film camera shutter|Doitashimashite|Camera and tape|real photo click picture|0|2.1|-20|Holga_shuttersound.ogg
Car-Horn.wav|Car horn|15HPanska_Ruttner_Jan|Everyday life|real beep traffic honk|0|3.5|-17|Car_Horn.wav
DesiroTrainDeparting.ogg|Train leaving|Bert76|Everyday life|real station railway travel|3|21|-18|DesiroTrainDeparting.ogg
Chinook-helicopter-flying-over-Greenwich-in-London.ogg|Helicopter overhead|JoBrodie|Everyday life|real chopper flying army|30|58|-18|Chinook_helicopter_flying_over_Greenwich_in_London.ogg
Black-cat-sound-begging-the-foods.flac|Cat asking for food|매일 누군가가 도둑맞을 때마다|Everyday life|real meow animal pet|0|7|-20|Black_cat_sound_begging_the_foods.flac
Cat-Purring-Dec.-28-2026-.ogg|Cat purring|StalJosA|Everyday life|real animal pet calm|0|4.9|-21|Cat_Purring_(Dec._28,_2026).ogg
Cat-hissing-Zabuhailo.wav|Cat hissing|Zabuhailo|Everyday life|real animal pet angry|0|2.3|-19|Cat_hissing_-_Zabuhailo.wav""".splitlines()
raw, out = sys.argv[1], os.path.join(os.path.dirname(__file__), "..", "Sounds")
os.makedirs(os.path.join(out, "Recorded"), exist_ok=True); made = []
for row in ROWS:
    src, title, by, group, words, a, b, want, page = row.split("|"); a, b, n = float(a), float(b), f"Recorded/{title}.m4a"; cut = ["-ss", str(a), "-to", str(b), "-i", os.path.join(raw, src)]
    log = p.run(["ffmpeg", "-hide_banner", *cut, "-af", "highpass=f=30,ebur128", "-f", "null", "-"], capture_output=True, text=True).stderr
    loud = float(re.findall(r"I:\s+(-?[\d.]+)", log)[-1]); s = min(b - a, float(re.findall(r"time=00:00:([\d.]+)", log)[-1])); soft = 0.4 if s > 10 else 0.01
    p.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *cut, "-map", "0:a:0", "-map_metadata", "-1", "-af", f"highpass=f=30,volume={float(want) - loud:.2f}dB,alimiter=limit=0.84:level=false,afade=t=in:d={soft},afade=t=out:st={max(0, s - soft * 2):.3f}:d={soft * 2},aresample=48000", "-ac", "2", "-c:a", "aac_at", "-b:a", "128k", os.path.join(out, n)], check=True)
    made.append(dict(title=title, by=by, group=group, words=words, file=n, seconds=round(s, 2), source="https://commons.wikimedia.org/wiki/File:" + page, effect=True)); print(f"{title}: {s:.1f} s, was {loud}")
f = os.path.join(out, "library.json"); old = [x for x in json.load(open(f)) if not x.get("effect")]; json.dump(old + made, open(f, "w"), indent=1, ensure_ascii=False)
