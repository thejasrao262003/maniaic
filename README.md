# Director

A free, open-source video editor for the Mac. Drop in a recording of someone talking and it makes the first cut: it finds the best takes, removes repeats, false starts and dead air, and gives you three versions. Then you finish it by hand in a full timeline editor, or ask Claude to.

Version 0.3. The automatic cuts work best with people speaking English. You can choose another language when you add a recording.

## What it does

**Makes the first cut**
- Three versions to choose from: Tight, Story and Natural.
- A reason for every removed line, with buttons to put it back, play it, or use that take instead.
- A warning when a removed line may change what was meant, such as two takes giving different numbers.
- It checks its own work. It listens to the cut for clipped words, and looks at the joins for blinks, blur and bad framing.
- Vertical shorts with captions, picked from the full video.

**Starts from what you want**
- A start screen where you can scrub through your latest cut, describe a video for Claude to make, or do one job: record, add captions, clean up sound, or find shorts.
- Templates for talking videos, shorts, square posts, tutorials, interviews, podcasts and music montages, and ones you save yourself.
- Stars, folders, search and sorting for projects.
- A brand kit for your colours, fonts and logo. Director can also measure the pace of a video you like and cut yours the same way.

**Lets you edit everything**
- Edit by deleting words in the script, or on a timeline with several tracks and snapping. Lock, hide or mute a track, or turn a clip off.
- Watch footage first, mark the part you want, then insert it, overwrite with it, lay it on top, add it to the end, swap it for a clip, or fit it to a marked range.
- Mark a range of the cut to loop, delete, take out with a gap left behind, or export alone.
- Markers with names, colours, notes and a list.
- Split, trim, roll, slip, slide, copy, speed ramps, smooth slow motion, reverse, still frames, sound that starts before or after the picture. Keyframes you can drag, with a choice of how they ease. Copy only the settings you pick from one clip to another.
- Titles that move and can follow something in the picture, name tags for speakers, and captions that highlight each word. Captions can be translated, retyped, split, joined and loaded from SRT or VTT files.
- Automatic colour, matching one shot to another, changing a single colour, and noise reduction that compares neighbouring frames, so grain stops flickering.
- HDR in 10-bit, from HLG and PQ footage such as iPhone video. Without HDR switched on, that footage is converted properly for ordinary screens.
- 3D looks: lean or turn a picture in space, give titles solid letters, flip and cube transitions, and particles (snow, dust and more).
- Nested clips: turn several clips into one, change it as a whole, and double-click to work inside it.
- Colour wheels, curves, .cube looks, scopes, masks, blend modes, adjustment layers and stabilising. Blur or replace the background behind a person.
- Filters, blur, green screen, transitions, picture-in-picture, split screen and punch-in zooms.
- Wide, vertical, square and other shapes, with a crop that follows the face.
- Audio mixer with faders, meters, EQ, compression, a noise gate, a de-esser, pan, mute and solo. Even out clips recorded at different levels. Voice cleanup, music that ducks under speech, and loudness matching for YouTube, podcasts and broadcast.
- Search your footage by what's said or shown, and get suggestions for where B-roll fits.
- Cut to the beat of a song, and switch between up to nine cameras that Director lines up by sound. All of them play at once, and you switch with a click or the number keys while the cut plays.
- Audio Unit plug-ins on every mixer channel, with their own windows. A crash in someone else's plug-in can't take Director down.
- Go back to any point in the history, or to a version you saved.
- Record your camera, screen, both, or just your voice.

**Exports**
- MP4 (H.264 or HEVC, up to 4K), ProRes, sound only, a still picture, or captions (SRT or VTT).
- A marked range, a different frame rate, or a file kept under a size you choose. To fit, Director may make the picture smaller, and it tells you if the limit is too low for the length.
- Timelines for Final Cut Pro, Resolve and Premiere, and OpenTimelineIO.
- Several cuts at once. Claude can also write titles, a description and chapters for posting.

Projects save themselves.

## Build

You need macOS 26 or later, Apple silicon, and the Command Line Tools (`xcode-select --install`). Xcode isn't needed.

```sh
./scripts/build-app.sh
open dist/Director.app
```

## Chat with Claude

Open the Chat tab (⌘K) and say what should change: "the title covers their face, move it", "cut @Clip 3 in half", "which part drags?". Claude makes the edits on your timeline. Each answer lists what changed and has an undo button.

- **Point at things.** Type @ to mention the playhead, the marked range, a clip, title, sound, marker, another cut or a file. Or right-click something in the timeline and choose "Mention in chat". Claude also knows where the playhead is and what's selected.
- **Show things.** ⇧⌘K attaches what the preview shows. You can also attach the timeline, or drop or paste a picture. Click an attached picture to draw on it.
- **Keep working.** If you edit while Claude is working, your edits stay. You can then choose whether to use Claude's version.

Chat needs [Claude Code](https://claude.com/claude-code) on your Mac, signed in: run `claude` once in Terminal. Director has no sign-in of its own, and chat counts towards your Claude usage.

## Use it from Claude

The app contains an MCP server with 69 tools, so Claude can create, edit, check and export projects. To add it to [Claude Code](https://claude.com/claude-code), run this from the project folder:

```sh
claude mcp add director -- "$PWD/dist/Director.app/Contents/MacOS/director-mcp"
```

Then ask for something like:

> Make a project from ~/Movies/talk.mov, take out the part about pricing, add captions, and export a vertical short.

If the project is open in Director, the changes appear there and can be undone. Claude can read any media file you name and write the exports you ask for.

Inside the app, "Ask for a change" uses the same tools, limited to the cut you're looking at.

## Shortcuts

| Key | Action |
|---|---|
| Space | Play or pause |
| J K L | Play backwards, pause, play forwards (press again to go faster) |
| I O | Mark the start and end of a range, or of footage you're watching |
| ⇧X | Clear the marks |
| ⇧L | Loop |
| ← → | One frame (with Shift, ten) |
| ↑ ↓ | Previous or next join |
| Home, End | Start or end |
| S or ⌘B | Split at the playhead |
| X or ⌫ | Delete selected clips (⌫ also deletes words) |
| Z | Take out and leave a gap |
| ⇧Q ⇧W | Trim the clip's start or end to the playhead |
| ⇧E | Move the nearest join to the playhead |
| C V B E | Insert, overwrite, place on top, or add to the end (footage you're watching) |
| H | Turn clips off or on |
| ⌘C ⌘X ⌘V ⌘D | Copy, cut, paste, duplicate |
| ⌥⌘V | Paste only some settings |
| { } | Previous or next keyframe |
| F | Large preview |
| T | Add a title |
| M | Add a marker |
| N | Snapping on or off |
| Shift-F | Hold a still frame |
| A | Add an adjustment layer |
| U | Mute or unmute |
| , and . | Move the nearest join one frame |
| ⌘1 ⌘2 ⌘3 | Tight, Story, Natural |
| ⌥⌘1 ⌥⌘2 | Timeline, Mixer |
| ⌘I, ⇧⌘I | Add recordings; add pictures, B-roll or music |
| ⇧⌘R | Record |
| ⌘K | Chat with Claude |
| ⇧⌘K | Attach what the preview shows to the chat |
| ⌘E | Export |

Pinch or ⌘-scroll to zoom the timeline. Hold Option and drag a join to move only that join. Option-drag a clip to show a different part of the recording in the same place, or add ⌘ to slide the clip between its neighbours. You can change the single keys in Settings.

## Privacy

Transcription and editing happen on your Mac, and there is no tracking. Everything that uses Claude is optional: "Recut with Claude", the chat, posting text, and translation when this Mac can't do it. These send the transcript and the cut's details, never video or sound, through your own Claude Code sign-in, and Director asks first.

The chat also sends the pictures you attach. Claude sees other frames only if you turn on "Let Claude look at frames itself" in the chat's + menu, which is off at first. In the chat, Claude can use only Director's editing tools on the open project. It can't read your other files or run commands. Conversations are kept on your Mac.

The MCP server is different in one way: its `view_frame` tool shows Claude a still picture from your video.

## Limits

- The automatic cut has been tried mostly on English. In other languages it finds fewer filler words. Long stretches where it hears no words are left out, and it tells you where.
- The picture check can't judge style or expression.
- Removing or blurring the background works best with one person and good light.
- Audio plug-ins have to be Audio Units; VST doesn't work. Only Apple's own have been tested.
- There's no dubbing, camera RAW or node-based colour, and it doesn't upload for you.
- Files for Final Cut Pro, Resolve and Premiere have been checked with independent readers, not in those apps. They carry the cuts, not every effect. Nested clips are opened up in them, and speed changes only reach OTIO files.
- Recording is new and has had little testing.
- The app isn't signed with an Apple Developer ID, so a downloaded copy will be blocked until you allow it in System Settings. Building it yourself avoids this.

## Tests

```sh
./scripts/test.sh                                   # unit tests
./scripts/make-fixtures.sh                          # test recordings (needs ffmpeg)
swift run director-check Fixtures/garden.mp4 --out /tmp/director   # whole path, no window
```

MIT licence.
