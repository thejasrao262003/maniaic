import AppKit
import AVFoundation

/// The editing tools Claude can use. Each works on a project file, so the app and Claude can share one.
public actor Toolbox {
    public enum Reply: Sendable { case text(String), picture(Data, String) }
    public struct Tool: @unchecked Sendable { public let name: String, about: String, schema: [String: Any], writes: Bool, files: Bool }

    private let only: String?, onlyCut: UUID?, openCut: URL?, look: Bool
    private var past: [String: [(before: Data, after: Data)]] = [:]
    private let cache = MediaCache()

    /// With `only`, every tool works on that one file and none can read or write others.
    /// `openCut` is a file with the id of the cut the person has open, which tools use unless another is named. `look` adds view_frame.
    public init(only: String? = nil, cut: UUID? = nil, openCut: URL? = nil, look: Bool = false) { self.only = only; onlyCut = cut; self.openCut = openCut; self.look = look }

    // MARK: What there is

    private static func obj(_ p: [String: Any], _ need: [String] = []) -> [String: Any] { ["type": "object", "properties": p, "required": need] }
    private static func s(_ d: String, _ of: [String]? = nil) -> [String: Any] { var o: [String: Any] = ["type": "string", "description": d]; if let of { o["enum"] = of }; return o }
    private static func n(_ d: String) -> [String: Any] { ["type": "number", "description": d] }
    private static func b(_ d: String) -> [String: Any] { ["type": "boolean", "description": d] }
    private static func list(_ of: [String: Any], _ d: String) -> [String: Any] { ["type": "array", "items": of, "description": d] }

    private static let settings: [String: Any] = {
        var p: [String: Any] = [:]
        for x in Param.allCases where x != .volume { p[x.rawValue] = n("\(x.title), \(x.range.lowerBound) to \(x.range.upperBound), normally \(x.neutral)") }
        return ["type": "object", "description": "Look settings. x and y move by shares of the frame (0.25 is a quarter; up is positive y). scale 1 fits the frame. tip and turn move 3D models only, in degrees.", "properties": p, "additionalProperties": false]
    }()
    private static let model = obj([
        "light": s("Lighting", ModelLook.Light.allCases.map(\.rawValue)), "brightness": n("0 to 4, normally 1"), "light_turn": n("Moves the lights around it, degrees"),
        "finish": s("What it's made of; original keeps its own materials", ModelLook.Finish.allCases.map(\.rawValue)), "spin": n("Degrees it turns by itself every second, 0 to stop"), "shadow": b("Shadow on the ground"),
        "plays": b("Play its own animation, over and over"), "animation": s("Which of its animations, by name from get_project"), "pace": n("Animation speed, 1 is normal"), "lens": n("Perspective: 10 is nearly flat, 32 normal, 90 very strong")]).merging(["description": "3D models only. Turn and tip it with settings or keyframes."]) { a, _ in a }
    private static let effects: [String: Any] = ["type": "object", "description": "Effects and strengths from 0 (off) to 1", "properties": Dictionary(uniqueKeysWithValues: Effect.allCases.map { ($0.rawValue, n([$0.title, $0.words].filter { !$0.isEmpty }.joined(separator: ": "))) }), "additionalProperties": false]
    private static let keyframes = list(obj(["param": s("Setting to animate", Param.allCases.map(\.rawValue)), "time": n("Seconds from the start of the clip"), "value": n("Value at that time"), "ease": s("How it moves on to the next keyframe; smooth if left out", Ease.allCases.map(\.rawValue))], ["param", "time", "value"]), "Animate settings. Replaces earlier keyframes for the settings named.")
    private static let titleBits: [String: Any] = [
        "text": s("Words to show"), "style": s("Starting style", TitleText.Style.allCases.map(\.rawValue)), "font": s("Font name, such as Avenir Next Heavy"), "size": n("Letter size as a share of the frame's shorter side, e.g. 0.08"),
        "color": s("Letter colour, #RRGGBB"), "depth": n("Thickness of the letters, 0 flat to 1. Tilt them with tiltX and tiltY in set_clip's settings to see it"), "outline": n("Outline thickness 0 to 1"), "shadow": b("Drop shadow"), "box": s("Background colour #RRGGBB or #RRGGBBAA, or none"), "align": s("Alignment", TitleText.Align.allCases.map(\.rawValue)),
        "letters": s("What the letters are made of. Balloon, neon, retro, comic, sticker, candy, glass, hollow and chalk use the title's colour", ["plain"] + LetterStyle.allCases.map(\.rawValue)), "motion": s("How the words arrive and leave", ["none"] + TextMotion.allCases.map(\.rawValue)), "bar": s("Colour of a strip down the left edge, #RRGGBB, or none")]
    private static let designBits: [String: Any] = [
        "words": list(["type": "string"], "Its words, in the order find_designs gives. Things that go one on a line are split by line breaks"), "colors": list(["type": "string"], "#RRGGBB, in the order find_designs gives"), "font": s("Font name"),
        "photos": list(["type": "string"], "Names of photos or footage from get_project to show in it, in order"), "pace": n("How fast it moves: 0.5 is half speed, 2 is double"), "x": n("Middle, share of the width right of centre"), "y": n("Middle, share of the height above centre"), "scale": n("Size, 1 is as designed")
    ]
    private static let titlePlace: [String: Any] = [
        "x": n("Sideways, -0.5 to 0.5, 0 is centre"), "y": n("Up or down, -0.5 to 0.5, 0 is centre"),
        "area": obj(["left": n("Left edge, 0 to 1"), "right": n("Right edge, 0 to 1"), "bottom": n("Bottom edge, 0 to 1"), "top": n("Top edge, 0 to 1")], ["left", "right", "bottom", "top"]).merging(["description": "Part of the frame to fill, in shares of it: 0, 0 is the bottom left and 1, 1 the top right. Moves the words there and makes them as big as fits, so leave out size, x and y. Use it when someone draws a box for a title. For a tall area, put line breaks in the text."]) { _, b in b }]
    private static let finish: [String: Any] = {
        let wheel: [String: Any] = obj(["x": n("-1 to 1, right is red"), "y": n("-1 to 1, up-left is green, down-left is blue"), "level": n("Brightness, -1 to 1")])
        return [
            "smooth": b("Main clips slower than normal: draw in-between frames"), "sound_lead": n("Main clips: seconds the sound starts before the picture (J cut). Negative lets the clip before be heard under this one (L cut)."),
            "off": b("Turn it off: it keeps its place but isn't seen or heard"), "clean_noise": n("Remove grain and flicker by comparing neighbouring frames, 0 off to 1. Better than denoise, slower to prepare"), "denoise": n("Smooth away grain and speckle, 0 to 1"),
            "color_range": obj(["hue": n("Colour to change, degrees: 0 red, 60 yellow, 120 green, 240 blue. -1 removes the change"), "width": n("Degrees either side, normally 25"), "min_saturation": n("Leave duller colours alone, 0 to 1, normally 0.2"), "dark": n("Leave darker colours alone, 0 to 1"), "light": n("Leave lighter colours alone, 0 to 1"), "soft": n("Soft edge, 0 to 1"), "turn": n("Shift the colour by degrees"), "saturation": n("0 to 2, 1 is unchanged"), "brightness": n("-1 to 1"), "rest": n("Saturation of everything else; 0 makes the rest black and white")]),
            "parts_off": list(["type": "string", "enum": Look.Rest.allCases.map(\.rawValue)], "Parts of its look to switch off for now without losing their settings. Everything not listed is on, so [] switches all back on"),
            "steady": n("Hold shaky footage still, 0 to 1"), "background": s("What to do behind a person: none, remove, blur, or a colour #RRGGBB"), "behind_person": b("Titles and overlays: show it behind whoever is in the picture, in front of everything else"), "cutout": obj(["fine": b("Looks closer at hair and fingers, slower"), "edge": n("Moves the edge in (-1) or out (1)"), "soft": n("Soft edge, 0 to 1")], []), "blend": s("Overlays: how they mix with what's underneath", ["normal"] + Blend.allCases.map(\.rawValue)),
            "lut": s("Name of a colour table the person has added, or none"), "lut_strength": n("0 to 1"),
            "mask": obj(["shape": s("Shape, or none to remove it", ["none"] + Mask.Shape.allCases.map(\.rawValue)), "points": list(list(["type": "number"], "x, y"), "An outline of your own: [x, y] corners in order, shares of the picture from its bottom left. Look at view_frame first"), "smooth": b("Join the points with a smooth line instead of straight sides"), "x": n("Middle, share of the picture from its centre"), "y": n("Up is positive"), "w": n("Width, share of the picture"), "h": n("Height"), "feather": n("Soft edge, 0 to 1"), "rotation": n("Degrees"), "inverted": b("Hide the inside instead")]),
            "grade": ["type": "object", "description": "Colour wheels and curve. Replaces the clip's current grade; give {} to remove it.", "properties": ["shadows": wheel, "mids": wheel, "highlights": wheel, "curve": list(["type": "array", "items": ["type": "number"]], "Brightness curve as [in, out] points from 0 to 1, e.g. [[0,0],[0.25,0.2],[0.75,0.82],[1,1]]")]] as [String: Any]
        ]
    }()

    /// Tools that aren't about one project.
    private static let loose: Set<String> = ["list_projects", "find_sounds"]
    private static let all: [Tool] = {
        func t(_ name: String, _ about: String, _ p: [String: Any], _ need: [String] = [], writes: Bool = true, files: Bool = false, cut: Bool = true) -> Tool {
            var q = p
            if !loose.contains(name) { q["project"] = s("Path of the .maniaic project file") }
            if cut { q["cut"] = s("Which cut: tight, story, natural, or a short clip's name. Story if left out.") }
            let required: [String] = loose.contains(name) ? need : ["project"] + need
            return Tool(name: name, about: about, schema: obj(q, required), writes: writes, files: files)
        }
        return [
            t("list_projects", "List the projects in MANIAIC's library.", [:], writes: false, files: true, cut: false),
            t("create_project", "Make a project from recordings. Transcribes them and builds three cuts (tight, story, natural). Takes about 1 second per 40 seconds of footage.", ["media": list(["type": "string"], "Paths of the recordings"), "keep": s("Topics that must stay in"), "language": s("Language spoken, such as es_ES, hi_IN, kn_IN or ru. Leave out for English. Some languages fetch a 30 to 40 MB model the first time")], ["media"], files: true, cut: false),
            t("add_media", "Bring in B-roll, pictures, 3D models from Blender and other programs (\(Model.types.sorted().joined(separator: ", "))), music or sound effects, ready to place with add_overlay or add_sound.", ["media": list(["type": "string"], "Paths")], ["media"], files: true, cut: false),
            t("get_project", "Overview: footage, cuts, lengths, format, captions and mixer.", [:], writes: false, cut: false),
            t("get_script", "The transcript, line by line, showing which lines are in the cut, when they play, and why others were left out.", [:], writes: false),
            t("get_timeline", "Every clip, title, overlay, sound and marker in a cut, with ids, times and settings.", [:], writes: false),
            t("edit_script", "Cut whole lines from a cut or put them back, by line number from get_script.", ["cut_lines": list(["type": "integer"], "Lines to take out"), "restore_lines": list(["type": "integer"], "Lines to put back"), "open_on": ["type": "integer", "description": "Line to move to the very start"]]),
            t("cut_words", "Cut some words out of one line.", ["line": ["type": "integer"], "words": s("The exact words to remove, as they appear in the line")], ["line", "words"]),
            t("fix_words", "Correct a transcription mistake, for captions and the script. Doesn't change the sound.", ["line": ["type": "integer"], "wrong": s("Words as they appear now"), "right": s("Correct spelling; may be more or fewer words")], ["line", "wrong", "right"], cut: false),
            t("split", "Split the main clip under a time, or an overlay or sound if you give its id.", ["time": n("Seconds"), "id": s("An overlay or sound. Leave out for the main track.")], ["time"]),
            t("trim", "Move the start or end of a clip or item. Positive is later.", ["id": s("Id"), "edge": s("Which edge", ["head", "tail"]), "seconds": n("How far to move it")], ["id", "edge", "seconds"]),
            t("move", "Move a main clip to a new place in the order, or an item to a new time.", ["id": s("Id"), "position": ["type": "integer", "description": "For main clips: new place, 1 is first"], "time": n("For items: new start time"), "lane": ["type": "integer"]], ["id"]),
            t("delete", "Delete clips or items. Main clips close up the gap.", ["ids": list(["type": "string"], "Ids")], ["ids"]),
            t("duplicate", "Copy clips or items, placed right after the originals.", ["ids": list(["type": "string"], "Ids")], ["ids"]),
            t("set_clip", "Change how clips or items look, sound and move. Only what you give changes. Use ids [\"all\"] for every main clip.", finish.merging([
                "ids": list(["type": "string"], "Ids"), "speed": n("1 is normal, 2 twice as fast"), "reversed": b("Play backwards (main clips)"), "volume_db": n("-60 to 24, 0 is unchanged"), "muted": b("Silence a main clip"),
                "settings": settings, "effects": effects, "filter": s("Colour filter", Filter.allCases.map(\.rawValue)), "filter_strength": n("How much of the filter shows, 0 to 1"), "mirrored": b("Flip left to right"), "fit": s("How it fills the frame", Fit.allCases.map(\.rawValue)),
                "fade_in": n("Items: seconds"), "fade_out": n("Items: seconds"), "duck": b("Sound items: get quieter under speech"), "model": model, "keyframes": keyframes, "clear_keyframes": b("Remove all animation first")]) { a, _ in a }, ["ids"]),
            t("set_ramp", "Change a main clip's speed gradually. Give from and to, or middle to ease into a speed and back out.", ["id": s("Id"), "from": n("Speed at the start"), "to": n("Speed at the end"), "middle": n("Speed for the middle, 1 at both ends"), "curve": s("Or a ready-made curve, which splits the clip into parts: " + SpeedCurve.allCases.map { "\($0.rawValue) (\($0.hint.lowercased()))" }.joined(separator: ", "), SpeedCurve.allCases.map(\.rawValue))], ["id"]),
            t("adjust_join", "Fine-tune a main clip without changing the cut's length. roll moves the join before it, slip shows another stretch of the same footage, slide moves it between its neighbours.", ["id": s("Id"), "how": s("Which", ["roll", "slip", "slide"]), "seconds": n("How far; positive is later")], ["id", "how", "seconds"]),
            t("add_adjustment", "Add a layer that changes everything under it, such as a colour or blur, for a while. Style it with set_clip. With a mask it changes one area; use follow to keep that area on something that moves.", ["time": n("Start, seconds"), "seconds": n("How long")], ["time", "seconds"]),
            t("follow", "Make a title, overlay or masked adjustment follow something moving in the picture. Look with view_frame first and give the box around it at the item's start.", ["id": s("Id of the item that should follow"), "x": n("Left edge of the box, 0 to 1 from the left"), "y": n("Bottom edge, 0 to 1 from the bottom"), "w": n("Width, 0 to 1"), "h": n("Height, 0 to 1")], ["id", "x", "y", "w", "h"]),
            t("wear", "Put a 3D model overlay on the head of whoever is in the footage under it, such as glasses, a mask, a helmet or a hat, or cover their head with a character's (whole). It moves and turns with them and goes behind their head where it should. A character with shape keys named like the iPhone's (jawOpen, eyeBlinkLeft, mouthSmileLeft) talks and blinks as they do. Look with view_frame afterwards; adjust it with set_clip's scale, x, y, tip and turn. The first time, it downloads Google's face model (\(HeadModel.size) MB).", ["id": s("Id of the 3D model overlay"), "as": s("Where it sits", ["none"] + Worn.Spot.allCases.map(\.rawValue)), "out": n("Centimetres further from the head; negative is closer")], ["id"]),
            t("use_from_cut", "Swap in another cut's version of some lines.", ["lines": list(["type": "integer"], "Neighbouring line numbers from get_script"), "from_cut": s("Cut to take them from")], ["lines", "from_cut"]),
            t("replace_words", "Correct how something is written everywhere it's said, for captions and the script.", ["find": s("Words as they appear now"), "replace": s("Correct spelling")], ["find", "replace"], cut: false),
            t("set_speaker", "Say who is speaking in some lines.", ["lines": list(["type": "integer"], "Line numbers"), "name": s("Name; empty clears it")], ["lines", "name"], cut: false),
            t("name_speakers", "Put each speaker's name on screen the first time they talk. Set speakers first.", [:]),
            t("translate_captions", "Show captions in another language. Without translations it uses this Mac's own, and returns the lines it couldn't do for you to translate and send back.", ["language": s("Language code such as es, or none for the words as spoken"), "translations": list(obj(["line": s("The line exactly as given"), "text": s("Its translation")], ["line", "text"]), "Your translations"), "both": b("Show the words as spoken with the translation smaller underneath")], ["language"]),
            t("search_footage", "Find moments by what's said, what's shown or writing in the picture.", ["query": s("What to look for")], ["query"], cut: false),
            t("suggest_broll", "Match the project's B-roll and pictures to what's being said. Suggests; places nothing.", [:]),
            t("cut_to_beat", "Move the joins of the main track onto the beat of the music in the cut, and mark the beats.", ["every": ["type": "integer", "description": "Use every 1st, 2nd or 4th beat; 1 if left out"], "marks_only": b("Only add markers")]),
            t("make_montage", "Make a new cut from the project's clips set to a piece of its music, changing on the beat.", ["music": s("Media name"), "beats": ["type": "integer", "description": "Beats per clip, usually 2 or 4"]], ["music"], cut: false),
            t("switch_camera", "Show another camera's picture over some main clips, lined up by sound.", ["media": s("The other camera's recording"), "ids": list(["type": "string"], "Main clip ids")], ["media", "ids"]),
            t("save_version", "Keep the cuts as they are now under a name.", ["name": s("Name")], ["name"], cut: false),
            t("restore_version", "Go back to a saved version. Names are in get_project.", ["name": s("Name")], ["name"], cut: false),
            t("apply_brand", "Use the person's saved colours, fonts and logo on a cut's titles, designs and captions.", [:]),
            t("set_transition", "Set how main clips arrive. Use ids [\"all\"] for every join.", ["ids": list(["type": "string"], "Ids of the clips that come in"), "kind": s("Transition, or none", ["none"] + Transition.Kind.allCases.map(\.rawValue)), "seconds": n("Length, usually 0.3 to 0.8. Left out, the length that suits it"), "from": s("The side the new clip comes from, for \(Transition.Kind.allCases.filter(\.turns).map(\.rawValue).joined(separator: ", "))", Transition.Way.allCases.map(\.rawValue)), "sound": s("A sound played with it, by name from find_sounds, or \"auto\" for the one that suits it. It follows the join when things move"), "sound_volume_db": n("How loud that sound is, -6 if left out")], ["ids", "kind"]),
            t("freeze_frame", "Hold the frame at a time as a still.", ["time": n("Seconds"), "seconds": n("How long to hold it")], ["time", "seconds"]),
            t("add_title", "Put text on screen. A template gives a designed look with movement; anything else you set changes it.", titleBits.merging(["template": s("Designed title", TitleTemplate.all.map(\.id)), "time": n("Start, seconds"), "seconds": n("How long")]) { a, _ in a }.merging(titlePlace) { a, _ in a }, ["text", "time", "seconds"]),
            t("find_designs", "Look through the ready-made designs: templates that move by themselves (\(Design.Group.allCases.filter { !$0.isElement }.map { $0.rawValue.lowercased() }.joined(separator: ", "))) and elements (\(Design.Group.allCases.filter(\.isElement).map { $0.rawValue.lowercased() }.joined(separator: ", "))). Says what words, colours and photos each takes.", ["query": s("A name, group or use, such as chart, lower third, arrow or subscribe. Leave out for the names of all of them")], writes: false, cut: false),
            t("add_design", "Put a design from find_designs in the cut.", designBits.merging(["design": s("Its name from find_designs"), "time": n("Start, seconds"), "seconds": n("How long; what suits it if left out")]) { a, _ in a }, ["design", "time"]),
            t("set_design", "Change a design that's in the cut. Only what you give changes.", designBits.merging(["id": s("Id"), "design": s("Swap it for another design")]) { a, _ in a }, ["id"]),
            t("set_title", "Change a title's words, style, size or place.", titleBits.merging(titlePlace) { a, _ in a }.merging(["id": s("Id")]) { a, _ in a }, ["id"]),
            t("add_overlay", "Place a picture, 3D model or B-roll video over the main track.", ["media": s("Media name from get_project"), "time": n("Start, seconds"), "seconds": n("How long; the whole thing if left out"), "from": n("Where to begin inside the video"), "layout": s("Where it sits", ["full", "top_right", "top_left", "bottom_right", "bottom_left", "left_half", "right_half"]), "volume_db": n("Its own sound; silent if left out")], ["media", "time"]),
            t("add_sound", "Place music or a sound effect.", ["media": s("Media name from get_project"), "time": n("Start, seconds"), "seconds": n("How long; to the end of the cut for music if left out"), "from": n("Where to begin inside the file"), "volume_db": n("Default -12 for music"), "duck": b("Quieter under speech; true if left out"), "fade_in": n("Seconds"), "fade_out": n("Seconds")], ["media", "time"]),
            t("find_sounds", "Look through the sound library that comes with MANIAIC: \(SoundEffect.all.count + LibraryTrack.recorded.count) sound effects and \(LibraryTrack.music.count) pieces of music, all free to use in any video. Groups of effects: \(SoundEffect.Group.allCases.map(\.rawValue).joined(separator: ", ")). Moods of music: \(LibraryTrack.moods.joined(separator: ", ")).", ["query": s("A name, group, mood or use, such as whoosh, tense or vlog. Leave out for everything"), "kind": s("effects, music or both", ["effects", "music", "both"])], writes: false, cut: false),
            t("add_library_sound", "Put a sound from the library in the cut, by its name from find_sounds. Music is shortened or extended on the beat so its own ending lands on the end of the video, and gets quieter under speech.", ["name": s("The sound's name"), "time": n("When it should hit, seconds. 0 for music under everything"), "every_cut": b("Effects: put it on every cut of the main track instead of at a time"), "at": list(["type": "number"], "Effects: several times at once, seconds"), "volume_db": n("-60 to 12; 0 is as it is"), "whole": b("Music: keep its own length instead of ending with the video"), "duck": b("Get quieter under speech")], ["name"]),
            t("set_captions", "Turn on-screen captions on or off and style them.", ["on": b("Show captions"), "style": s("Style. From pop on they move with the voice: pop grows the word being said, marker slides a box behind it, karaoke fills words, build adds them one by one, stack piles big words", Captions.Style.allCases.map(\.rawValue)), "size": n("0.03 to 0.15"), "words": ["type": "integer", "description": "Words shown at once, 1 to 8. 0 shows whole lines"], "shift": n("Seconds later than the voice, negative for earlier"), "font": s("A typeface on this Mac, or default"), "height": n("0 bottom to 1 top"), "color": s("#RRGGBB"), "accent": s("Colour of the word being said, #RRGGBB"), "uppercase": b("All capitals")]),
            t("check_words", "Words the transcript may have wrong: not in the dictionary, or hard to hear. Fix them with replace_words.", ["right": list(["type": "string"], "Words that are right after all, to stop listing them")]),
            t("set_canvas", "Change the shape of the picture. Cropped shapes can follow the speaker's face.", ["shape": s("Shape", Canvas.Shape.allCases.map(\.rawValue)), "follow_face": b("Keep the face in frame"), "hdr": b("Keep the bright highlights of HDR footage. Exports become 10-bit")]),
            t("nest_clips", "Turn neighbouring main clips, or overlays, into one clip that can be moved, slowed and given a look as a whole. What's inside becomes a cut of its own, which other tools can edit by name.", ["ids": list(["type": "string"], "Clip ids; titles and overlays go inside only when listed too"), "name": s("Name for the new cut")], ["ids"]),
            t("unnest_clip", "Put what's inside a nested clip back on the timeline.", ["id": s("Id of the nested clip")], ["id"]),
            t("line_up_cameras", "Line up recordings of the same moment by their sound, so show_camera can switch between them.", ["media": list(["type": "string"], "Names of the recordings, two to nine")], ["media"]),
            t("show_camera", "Switch the picture to another camera from a time until the next switch. The sound stays. Use line_up_cameras first.", ["media": s("The camera's recording"), "time": n("Seconds in the cut")], ["media", "time"]),
            t("list_plug_ins", "Audio Unit effects on this Mac.", [:], writes: false),
            t("set_plug_in", "Add an Audio Unit to a mixer channel, or change one that's there. Replies with its settings and their ranges.", ["channel": s("Channel, as in set_mixer"), "name": s("Name of the plug-in"), "settings": ["type": "object", "description": "Setting names and values"], "off": b("Leave it in place but skip it"), "remove": b("Take it off the channel")], ["channel", "name"]),
            t("punch_in", "Alternate a slight zoom between neighbouring clips of the same shot, to hide jump cuts.", ["amount": n("1.1 to 1.25 looks natural; 1 removes it")], ["amount"]),
            t("clean_voice", "Remove background noise and even out a recording's voice.", ["clip": s("Footage name; all recordings if left out"), "level": s("Strength", VoiceCleanup.allCases.map(\.rawValue))], ["level"], cut: false),
            t("set_mixer", "Set a mixer channel. Channels: voice (main track), sound 1, sound 2, overlay 1 and so on.", ["channel": s("Channel"), "gain_db": n("-60 to 12"), "pan": n("-1 left to 1 right"), "low": n("Bass, -12 to 12 dB"), "mid": n("Mids, -12 to 12 dB"), "high": n("Treble, -12 to 12 dB"), "compress": n("0 to 1"), "gate": n("Turn down background sound between words, 0 to 1"), "deess": n("Soften harsh S sounds, 0 to 1"), "mute": b("Mute"), "solo": b("Solo")], ["channel"]),
            t("match_loudness", "Set overall loudness for a platform.", ["target": s("Platform", Loudness.Target.allCases.map(\.rawValue))], ["target"]),
            t("add_marker", "Leave a note at a time.", ["time": n("Seconds"), "text": s("Name"), "note": s("Longer note"), "color": s("#RRGGBB")], ["time", "text"]),
            t("edit_marker", "Change, move or delete the marker nearest a time.", ["time": n("Where it is now, seconds"), "to": n("Move it here"), "text": s("Name"), "note": s("Longer note"), "color": s("#RRGGBB"), "delete": b("Remove it")], ["time"]),
            t("place_footage", "Put footage on the main track. insert pushes later clips along, overwrite covers what's there, append adds to the end, replace swaps the footage of one clip, fit changes the speed to exactly fill a stretch of the cut.", ["media": s("Media name from get_project"), "how": s("Which", Cut.Way.allCases.map(\.rawValue)), "from": n("Where to start in the footage, seconds"), "to": n("Where to stop in the footage; its end if left out"), "time": n("insert, overwrite, fit: where in the cut"), "until": n("fit: end of the stretch to fill"), "id": s("replace: the clip or item to change")], ["media", "how"]),
            t("add_color", "Add black or a plain colour to the main track, for a pause, a gap or a background under a title.", ["color": s("#RRGGBB; black if left out"), "time": n("Seconds"), "seconds": n("How long"), "overwrite": b("Cover what's there instead of pushing it along")], ["time", "seconds"]),
            t("delete_range", "Take a stretch of the cut out, by time.", ["from": n("Seconds"), "to": n("Seconds"), "leave_gap": b("Leave black of the same length, so nothing after it moves")], ["from", "to"]),
            t("lift", "Remove clips but leave a gap of the same length, so nothing after them moves.", ["ids": list(["type": "string"], "Ids")], ["ids"]),
            t("trim_to", "Trim to a time. start or end cuts that side off the main clip playing then; join moves the nearest join there without changing the cut's length.", ["time": n("Seconds"), "side": s("Which", ["start", "end", "join"])], ["time", "side"]),
            t("set_track", "Lock or hide a whole track. Locked tracks can't be changed until unlocked. Mute tracks with set_mixer.", ["track": s("main, overlay 1, sound 1 and so on"), "locked": b("Lock it"), "hidden": b("Hide its picture; sound tracks go silent")], ["track"]),
            t("paste_settings", "Copy settings from one clip to others.", ["from": s("Id to copy from"), "ids": list(["type": "string"], "Ids to change"), "what": list(["type": "string", "enum": ["colour", "position", "effects", "volume", "speed"]], "What to copy; everything but speed if left out")], ["from", "ids"]),
            t("auto_color", "Balance clips' colour and brightness, or match them to another clip in the cut. Check the result with view_frame.", ["ids": list(["type": "string"], "Ids"), "match": s("Id of the clip they should look like")], ["ids"]),
            t("level_clips", "Set clips' volumes so their louder parts sound equally loud.", ["ids": list(["type": "string"], "Ids"), "target_db": n("Average level of the voice, normally -20")], ["ids"]),
            t("get_captions", "The captions line by line, with times.", [:], writes: false),
            t("edit_captions", "Change captions line by line, without touching the sound or script. Line numbers are from get_captions. After the first change captions stop following spelling fixes in the script; set automatic to go back.", ["changes": list(obj(["line": ["type": "integer"], "text": s("New words; empty deletes the line"), "start": n("Seconds"), "end": n("Seconds")], ["line"]), "Changes"), "add": list(obj(["text": s("Words"), "start": n("Seconds"), "end": n("Seconds")], ["text", "start", "end"]), "New lines"), "automatic": b("Throw away edited lines and use the words as spoken")]),
            t("import_captions", "Use captions from an SRT or VTT file.", ["path": s("The file")], ["path"], files: true),
            t("new_timeline", "Add a timeline next to the cuts: a copy of one to try something out on, or an empty one to build with place_footage. New cuts never replace it.", ["name": s("What to call it"), "empty": b("Start with nothing instead of a copy")]),
            t("rename_timeline", "Rename a timeline that was added with new_timeline, or a short.", ["name": s("The new name")], ["name"]),
            t("delete_timeline", "Delete a timeline that was added with new_timeline, or a short. The three main cuts can't be deleted.", ["name": s("Its name")], ["name"], cut: false),
            t("suggest_finish", "Finishing touches worked out from the joins and the words: transitions, words on screen, sounds and music, each with a reason. Call it without “add” to see them and change nothing; give “add” to put some in. A starting point: read the script and make better ones yourself with set_transition, add_title, add_design and add_library_sound where you can.", ["add": list(["type": "string"], "Ids from the list, or all")]),
            t("make_short", "Make a vertical, captioned short from a run of lines, as a new cut. Pick lines that make sense alone.", ["from_line": ["type": "integer"], "to_line": ["type": "integer"], "name": s("Short name")], ["from_line", "to_line", "name"]),
            t("review", "Listen to a cut and look at its joins for clipped words, long pauses, blinks, blur and framing. Repairs clipped words.", [:]),
            t("view_frame", "See one finished frame as a picture.", ["time": n("Seconds")], ["time"], writes: false, files: true),
            t("export", "Write a finished file. alpha is ProRes 4444 with see-through empty parts, frames is a folder of see-through PNGs, gif is up to 60 seconds, webm is for websites, webmClear is WebM with see-through empty parts for websites and OBS. Won't replace an existing file unless told to.", ["path": s("Where to save it"), "format": s("Format", Exporter.Preset.allCases.map(\.rawValue) + ["srt", "vtt", "fcpxml", "premiere", "otio"]), "from": n("Export only from here, seconds"), "to": n("Export only up to here"), "fps": n("Frames per second; the footage's own if left out"), "max_mb": n("Keep a finished video under about this many megabytes"), "overlays_only": b("Leave out the main footage and its sound: only titles, designs, captions and overlays. With alpha, frames or webmClear the rest is see-through, for laying over video in another editor"), "replace": b("Replace an existing file")], ["path", "format"], writes: false, files: true),
            t("undo", "Undo the last change made with these tools.", [:], cut: false),
        ]
    }()

    public nonisolated var tools: [Tool] {
        guard only != nil else { return Self.all }
        return Self.all.filter { !$0.files || look && $0.name == "view_frame" }.map { t in
            var sch = t.schema, p = sch["properties"] as? [String: Any] ?? [:]
            p["project"] = nil; if onlyCut != nil { p["cut"] = nil }
            sch["properties"] = p; sch["required"] = (sch["required"] as? [String] ?? []).filter { $0 != "project" }
            return Tool(name: t.name, about: t.about, schema: sch, writes: t.writes, files: t.files)
        }
    }

    // MARK: Running one

    private struct Args {
        let d: [String: Any]
        func str(_ k: String) -> String? { d[k] as? String }
        func num(_ k: String) -> Double? { if d[k] is Bool, !(d[k] is NSNumber) { return nil }; let v = (d[k] as? NSNumber)?.doubleValue ?? (d[k] as? String).flatMap(Double.init); return v?.isFinite == true ? v : nil }
        func int(_ k: String) -> Int? { num(k).flatMap { abs($0) < 1e9 ? Int($0) : nil } }
        func flag(_ k: String) -> Bool? { (d[k] as? NSNumber)?.boolValue }
        func strs(_ k: String) -> [String] { d[k] as? [String] ?? (d[k] as? String).map { [$0] } ?? [] }
        func ints(_ k: String) -> [Int] { (d[k] as? [NSNumber])?.map(\.intValue) ?? [] }
        func need(_ k: String) throws -> String { guard let v = str(k), !v.isEmpty else { throw ManiaicError("“\(k)” is missing.") }; return v }
        func needNum(_ k: String) throws -> Double { guard let v = num(k) else { throw ManiaicError("“\(k)” should be a number.") }; return v }
        func pick<T: RawRepresentable & CaseIterable>(_ k: String, _ t: T.Type) throws -> T? where T.RawValue == String {
            guard let v = str(k) else { return nil }
            guard let x = T(rawValue: v) else { throw ManiaicError("“\(k)” can be: \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return x
        }
    }

    public func call(_ name: String, _ raw: [String: Any]) async throws -> Reply {
        guard let tool = tools.first(where: { $0.name == name }) else { throw ManiaicError("There's no tool called \(name).") }
        // A misspelled setting would otherwise be left out without a word.
        let may = Set((tool.schema["properties"] as? [String: Any] ?? [:]).keys).union(["project", "cut"])
        if let odd = raw.keys.filter({ !may.contains($0) }).min() { throw ManiaicError("\(name) has no “\(odd)”, so nothing was changed. It takes: \(may.sorted().joined(separator: ", ")).") }
        let a = Args(d: raw)
        if name == "find_designs" {
            let q = (a.str("query") ?? "").trimmingCharacters(in: .whitespaces).lowercased(), all = Design.allCases
            if q.isEmpty { return .text(Design.Group.allCases.map { g in "\(g.rawValue): " + g.designs.map(\.rawValue).joined(separator: ", ") }.joined(separator: "\n")) }
            let hit = all.filter { d in ([d.rawValue, d.title, d.plan.group.rawValue] + d.plan.also.split(separator: " ").map(String.init)).contains { $0.lowercased().contains(q) } }, found = hit.isEmpty ? all.filter { d in q.split(separator: " ").contains { w in w.count > 2 && "\(d.title) \(d.plan.also) \(d.plan.group.rawValue)".lowercased().contains(w) } } : hit
            guard !found.isEmpty else { return .text("No design matches “\(q)”. Leave “query” out to see them all.") }
            return .text(found.map { d in let p = d.plan; return "\(d.rawValue) (\(d.title), \(p.group.rawValue.lowercased())): \(f(p.seconds)) s\(p.words.isEmpty ? "" : "; words: " + p.words.map { "\($0.0) [\($0.1.replacingOccurrences(of: "\n", with: " / "))]" }.joined(separator: ", "))\(p.colours.isEmpty ? "" : "; colours \(p.colours.joined(separator: " "))")\(p.photos > 0 ? "; shows up to \(p.photos) photo\(p.photos == 1 ? "" : "s")" : "")\(d.fillsFrame ? "; fills the frame" : "")" }.joined(separator: "\n"))
        }
        if name == "find_sounds" {
            let kind = a.str("kind") ?? "both", l = SoundLibrary.find(a.str("query") ?? "", effects: kind != "music", music: kind != "effects")
            return .text(l.isEmpty ? "Nothing matches. Try a group, a mood or a simpler word." : l.map { "- \($0.title) (\($0.group)\($0.seconds.map { ", \(clockText($0))" } ?? "")): \($0.words)" }.joined(separator: "\n"))
        }
        if name == "list_projects" { return .text(Library.list().map { "\($0.name): \($0.url.path) (\($0.minutes))" }.joined(separator: "\n").ifEmpty("No projects yet.")) }
        let path = try only ?? (a.need("project") as NSString).expandingTildeInPath
        guard Library.isProject(URL(fileURLWithPath: path)) else { throw ManiaicError("Project files end in .maniaic.") }
        let url = URL(fileURLWithPath: path)
        if name == "create_project" { return try await create(url, a) }
        if name == "undo" {
            guard let last = past[path]?.last else { throw ManiaicError("Nothing to undo.") }
            guard (try? Data(contentsOf: url)) == last.after else { throw ManiaicError("The project was changed outside these tools since then, so undoing would lose that work. Undo it in MANIAIC instead.") }
            try last.before.write(to: url, options: .atomic); past[path]?.removeLast(); return .text("Undone.")
        }
        guard let before = try? Data(contentsOf: url) else { throw ManiaicError("There's no project at \(path).") }
        var p = try Project.load(url)
        let was = p
        let reply = try await run(name, a, &p)
        if tool.writes { p.syncNests() }
        for k in p.cuts { if let bad = p.clips.first(where: { x in x.nest != nil && !p.mayUse(x, in: k.id) && (k.segments.contains { $0.source == x.id } || k.items.contains { $0.source == x.id }) }) { throw ManiaicError("\(bad.name) can't go inside itself.") } }
        if tool.writes, p != was {
            if let now = try? Data(contentsOf: url), now != before { throw ManiaicError("The project changed while this was running, so nothing was saved. Look again and retry.") }
            try p.save(to: url)
            past[path, default: []].append((before, try Data(contentsOf: url))); if past[path]!.count > 50 { past[path]!.removeFirst() }
        }
        return reply
    }

    private func create(_ url: URL, _ a: Args) async throws -> Reply {
        guard !FileManager.default.fileExists(atPath: url.path) else { throw ManiaicError("A project already exists there. Choose another name.") }
        var p = Project(); p.brief.keep = a.str("keep") ?? ""
        for m in a.strs("media") { p.clips.append(try await Analysis.analyze(URL(fileURLWithPath: (m as NSString).expandingTildeInPath), locale: Locale(identifier: a.str("language") ?? "en_US"))) }
        guard !p.clips.isEmpty else { throw ManiaicError("Give at least one recording.") }
        let lines = Script.sentences(p.clips)
        let reading = try? await Jev.current()?.read(lines, brief: p.brief)   // without Jev, the rules decide alone
        p.cuts = Planner.rules(lines, brief: p.brief, reading: reading).map { CutBuilder.build($0, project: p, sentences: lines) }
        for c in p.clips { p.faces[c.id] = await FaceScan.scan(c) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try p.save(to: url)
        return .text(overview(p))
    }

    private func index(_ p: Project, _ a: Args) throws -> Int {
        if let onlyCut { guard let i = p.cuts.firstIndex(where: { $0.id == onlyCut }) else { throw ManiaicError("That cut is gone.") }; return i }
        if a.str("cut") == nil, let id = openCut.flatMap({ try? String(contentsOf: $0, encoding: .utf8) }).flatMap(UUID.init), let i = p.cuts.firstIndex(where: { $0.id == id }) { return i }
        let w = (a.str("cut") ?? "story").lowercased()
        guard let i = p.cuts.firstIndex(where: { $0.name?.lowercased() == w }) ?? p.cuts.firstIndex(where: { $0.name == nil && $0.kind.rawValue == w }) else { throw ManiaicError("There's no cut called “\(w)”. Cuts: \(p.cuts.map { $0.title.lowercased() }.joined(separator: ", ")).") }
        return i
    }
    private func short(_ id: UUID) -> String { String(id.uuidString.prefix(8)).lowercased() }
    private func find(_ s: String, _ c: Cut) throws -> UUID {
        let w = s.lowercased()
        guard w.count >= 4, let id = (c.segments.map(\.id) + c.items.map(\.id)).first(where: { $0.uuidString.lowercased().hasPrefix(w) }) else { throw ManiaicError("There's no clip or item with id \(s). Call get_timeline again; ids can change after edits.") }
        return id
    }
    private func ids(_ a: Args, _ c: Cut) throws -> [UUID] { let l = a.strs("ids"); if l == ["all"] { return c.segments.map(\.id) }; guard !l.isEmpty else { throw ManiaicError("“ids” is missing.") }; return try l.map { try find($0, c) } }
    private func line(_ n: Int?, _ s: [Sentence]) throws -> Sentence { guard let n, let l = s.first(where: { $0.id == n }) else { throw ManiaicError("There's no line \(n.map(String.init) ?? "with that number").") }; return l }
    private func media(_ name: String, _ p: Project) throws -> SourceClip { guard let c = p.clips.first(where: { $0.name.lowercased() == name.lowercased() }) else { throw ManiaicError("There's no media called \(name). There is: \(p.clips.map(\.name).joined(separator: ", ")).") }; return c }
    /// Finds a run of words in a line.
    private func words(_ text: String, _ l: Sentence, _ c: SourceClip) throws -> Range<Int> {
        let w = text.split(separator: " ").map { Script.norm(String($0)) }.filter { !$0.isEmpty }, have = l.words.map { Script.norm(c.words[$0].text) }
        guard !w.isEmpty, w.count <= have.count, let i = (0...(have.count - w.count)).first(where: { Array(have[$0..<($0 + w.count)]) == w }) else { throw ManiaicError("Line \(l.id) doesn't contain “\(text)”. It reads: \(l.text)") }
        return (l.words.lowerBound + i)..<(l.words.lowerBound + i + w.count)
    }
    private func f(_ d: Double) -> String { String(format: "%.2f", d) }

    private func title(_ t: inout TitleText, _ a: Args) throws {
        if let s = try a.pick("style", TitleText.Style.self) { t = TitleText(t.text, style: s) }
        if let v = a.str("text") { t.text = String(v.prefix(500)) }
        if let v = a.str("font") { t.font = v }
        if let v = a.num("size") { t.size = min(max(v, 0.015), 0.6) }
        if let v = a.str("color") { t.color = v }
        if let v = a.num("depth") { t.depth = v <= 0 ? nil : min(v, 1) }
        if let v = a.num("outline") { t.outline = min(max(v, 0), 1) }
        if let v = a.flag("shadow") { t.shadow = v }
        if let v = a.str("box") { t.box = v == "none" ? nil : v }
        if let v = try a.pick("align", TitleText.Align.self) { t.align = v }
        if let v = a.str("bar") { t.bar = v == "none" ? nil : v }
        if let v = a.str("letters") { guard v == "plain" || LetterStyle(rawValue: v) != nil else { throw ManiaicError("“letters” can be: plain, \(LetterStyle.allCases.map(\.rawValue).joined(separator: ", ")).") }; t.finish = LetterStyle(rawValue: v); if let f = t.finish, f.tinted, a.str("color") == nil, t.color == "#FFFFFF" { t.color = f.colour } }
        if let v = a.str("motion") { guard v == "none" || TextMotion(rawValue: v) != nil else { throw ManiaicError("“motion” can be: none, \(TextMotion.allCases.map(\.rawValue).joined(separator: ", ")).") }; t.motion = TextMotion(rawValue: v) }
    }

    private func design(_ i: inout Item, _ a: Args, _ p: Project) throws {
        guard var g = i.graphic else { return }; let plan = g.design.plan
        if a.d["words"] != nil { let w = a.strs("words"); guard w.count <= max(1, plan.words.count) else { throw ManiaicError("\(plan.title) takes \(plan.words.count == 0 ? "no words" : "\(plan.words.count): \(plan.words.map(\.0).joined(separator: ", "))").") }; for (n, x) in w.enumerated() where g.words.indices.contains(n) { g.words[n] = String(x.prefix(600)) } }
        if a.d["colors"] != nil { let q = a.strs("colors"); for x in q where x.wholeMatch(of: #/#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?/#) == nil { throw ManiaicError("“\(x)” isn't a colour. Write it as #RRGGBB.") }; for (n, x) in q.enumerated() where g.colours.indices.contains(n) { g.colours[n] = x } }
        if let v = a.str("font") { g.font = v }; if let v = a.num("pace") { g.pace = min(4, max(0.25, v)) }
        if a.d["photos"] != nil { guard plan.photos > 0 else { throw ManiaicError("\(plan.title) doesn't show photos.") }; g.photos = try a.strs("photos").map { n in let m = try media(n, p); guard m.hasVideo else { throw ManiaicError("\(m.name) has no picture.") }; return m.id } }
        i.graphic = g; for (k, q) in [("x", Param.x), ("y", .y), ("scale", .scale)] { if let v = a.num(k) { i.look.clearKeys(q); i.look[q] = min(max(v, q.range.lowerBound), q.range.upperBound) } }
    }
    /// Puts a title in the part of the frame it was asked to fill, as big as fits there.
    private func fill(_ i: inout Item, _ a: Args, _ c: Cut, _ p: Project) throws {
        guard let d = a.d["area"] as? [String: Any], var t = i.title else { return }
        let q = Args(d: d), l = min(max(try q.needNum("left"), 0), 1), r = min(max(try q.needNum("right"), 0), 1), b = min(max(try q.needNum("bottom"), 0), 1), u = min(max(try q.needNum("top"), 0), 1)
        guard r - l > 0.02, u - b > 0.02 else { throw ManiaicError("“area” needs right to be more than left and top more than bottom, all from 0 to 1.") }
        let canvas = Compositor.renderSize(c, p, short: 1080), k = max(0.05, i.look.value(.scale, at: i.length / 2)), room = CGSize(width: (r - l) * canvas.width, height: (u - b) * canvas.height)
        t.size = TextPainter.size(t, canvas: canvas, room: CGSize(width: room.width / k, height: room.height / k)); i.title = t
        let all = TextPainter.title(t, canvas: canvas).extent.size, ink = TextPainter.seen(t, canvas: canvas), w = ink.width * k / canvas.width
        for v in [Param.x, .y] { i.look.clearKeys(v) }
        i.look[.x] = (t.align == .left ? l + w / 2 : t.align == .right ? r - w / 2 : (l + r) / 2) - 0.5 - (ink.midX - all.width / 2) * k / canvas.width
        i.look[.y] = (b + u) / 2 - 0.5 - (ink.midY - all.height / 2) * k / canvas.height
    }
    /// Where a title sits, for whoever edits without seeing the picture.
    private func spot(_ i: Item, _ c: Cut, _ p: Project) -> (words: String, off: [String])? {
        guard let t = i.title, let b = Swatch.box(i.id, c, p, at: i.at + i.length / 2, whole: true)?.rect else { return nil }
        let canvas = Compositor.renderSize(c, p, short: 1080), all = TextPainter.title(t, canvas: canvas).extent.size, ink = TextPainter.seen(t, canvas: canvas); guard all.width > 0, all.height > 0 else { return nil }
        let r = CGRect(x: b.minX + ink.minX / all.width * b.width, y: b.minY + ink.minY / all.height * b.height, width: ink.width / all.width * b.width, height: ink.height / all.height * b.height)
        return ("fills \(f(r.minX)) to \(f(r.maxX)) across and \(f(r.minY)) to \(f(r.maxY)) up the frame", [(r.minX < -0.002, "left"), (r.maxX > 1.002, "right"), (r.minY < -0.002, "bottom"), (r.maxY > 1.002, "top")].filter(\.0).map(\.1))
    }

    private func run(_ name: String, _ a: Args, _ p: inout Project) async throws -> Reply {
        let rate = p.rate, lines = Script.sentences(p.clips)
        switch name {
        case "get_project": return .text(overview(p))
        case "add_media":
            var names: [String] = []
            for m in a.strs("media") {
                let u = URL(fileURLWithPath: (m as NSString).expandingTildeInPath)
                if p.clips.contains(where: { $0.path == u.path }) { continue }
                let c = try await Analysis.analyze(u, extra: true); p.clips.append(c); names.append("\(c.name) (\(c.isModel ? model(c) : c.isImage ? "picture" : clockText(c.duration)))")
            }
            return .text("Added: \(names.joined(separator: ", "))")
        case "fix_words":
            let l = try line(a.int("line"), lines), i = p.clips.firstIndex { $0.id == l.source }!
            let r = try words(try a.need("wrong"), l, p.clips[i])
            p.clips[i].correct(r, to: try a.need("right"))
            return .text("Line \(l.id) now reads: \(Script.sentences(p.clips).first { $0.id == l.id }?.text ?? "")")
        case "clean_voice":
            guard let v = try a.pick("level", VoiceCleanup.self) else { throw ManiaicError("“level” is missing.") }
            let who = try a.str("clip").map { [try media($0, p).id] } ?? p.clips.filter { !$0.extra && $0.hasAudio }.map(\.id)
            for id in who { let i = p.clips.firstIndex { $0.id == id }!; p.clips[i].voice = v; if v != .off { _ = try await VoiceCleaner.clean(p.clips[i]) } }
            return .text(v == .off ? "Voice cleanup is off." : "Cleaned the voice in \(who.count) recording\(who.count == 1 ? "" : "s").")
        case "replace_words":
            let n = p.replace(try a.need("find"), with: try a.need("replace")); guard n > 0 else { throw ManiaicError("Nobody says “\(a.str("find") ?? "")”.") }
            return .text("Changed \(n) place\(n == 1 ? "" : "s").")
        case "set_speaker":
            for n in a.ints("lines") { let l = try line(n, lines); p.setSpeaker(a.str("name"), clip: l.source, words: l.words) }
            return .text("Speakers: \(p.speakers.joined(separator: ", ").ifEmpty("none"))")
        case "search_footage":
            await see(&p); let q = try a.need("query"), h = (try? await Jev.current()?.search(q, in: p)) ?? Finder.search(q, in: p)
            return .text(h.map { "- \(p.clip($0.clip)?.name ?? "") \(f($0.span.start))-\(f($0.span.end)) s, \($0.why.rawValue): \($0.text)" }.joined(separator: "\n").ifEmpty("Nothing matches."))
        case "nest_clips", "unnest_clip":
            let i = try index(p, a)
            if name == "nest_clips" { let k = p.cuts[i], new = try p.nest(Set(try ids(a, k)), in: k.id, name: a.str("name")); return .text("They're one clip now, \(short(new)). What's inside is the cut “\(p.cuts.last!.title)”.") }
            let lost = try p.unnest(try find(try a.need("id"), p.cuts[i]), in: p.cuts[i].id); return .text("Its clips are back on the timeline.\(lost.map { " " + $0 } ?? "")")
        case "line_up_cameras":
            let missed = try p.lineUp(try a.strs("media").map { try media($0, p).id })
            return .text("Lined up: \(p.cameras.last!.map { "\(p.clip($0.clip)!.name) (starts at \(f($0.offset)) s)" }.joined(separator: ", ")).\(missed.isEmpty ? "" : " These don't sound like the same moment: \(missed.joined(separator: ", ")).")")
        case "list_plug_ins": return .text(PlugIns.all().map { "- \($0.name) by \($0.maker)" }.joined(separator: "\n").ifEmpty("There are none."))
        case "make_montage":
            let m = try media(try a.need("music"), p), b = try await Beat.find(m); guard m.hasAudio else { throw ManiaicError("\(m.name) has no sound.") }
            guard var k = Cut.montage(p.clips.filter { $0.id != m.id }, music: m, beats: b, every: min(max(a.int("beats") ?? 4, 1), 16), project: p) else { throw ManiaicError("A montage needs some video or pictures, and music longer than a few seconds.") }
            k.name = "Montage"; while p.cuts.contains(where: { $0.name == k.name }) { k.name! += " 2" }
            p.cuts.append(k); return .text("Made “\(k.title)”, \(clockText(k.duration)) long with \(k.segments.count) shots\(b.isEmpty ? ". The music has no steady beat, so shots are evenly timed" : " on the beat").")
        case "save_version": p.versions.append(Version(String(try a.need("name").prefix(60)), cuts: p.cuts)); return .text("Saved.")
        case "restore_version":
            let n = try a.need("name"); guard let v = p.versions.last(where: { $0.name.lowercased() == n.lowercased() }) else { throw ManiaicError("There's no version called “\(n)”. There is: \(p.versions.map(\.name).joined(separator: ", ").ifEmpty("none")).") }
            if let onlyCut { guard let x = v.cuts.first(where: { $0.id == onlyCut }), let i = p.cuts.firstIndex(where: { $0.id == onlyCut }) else { throw ManiaicError("That version doesn't have this cut.") }; p.cuts[i] = x.without(missingFrom: p) } else { p.cuts = v.cuts.map { $0.without(missingFrom: p) } }
            return .text("Back to “\(v.name)”.")
        default: break
        }
        let i = try index(p, a), old = p.cuts[i]
        var c = old, said = "Done."
        switch name {
        case "get_script": return .text(script(c, p, lines))
        case "get_timeline": return .text(timeline(c, p))
        case "edit_script":
            for n in a.ints("cut_lines") { let l = try line(n, lines); c.cutWords(l.source, l.words, project: p, reason: "Cut on request") }
            for n in a.ints("restore_lines") { let l = try line(n, lines); c.putBackWords(l.source, l.words, project: p) }
            if let n = a.int("open_on") { let l = try line(n, lines); if !c.covers(l.source, l.span.mid) { c.putBackWords(l.source, l.words, project: p) }; CutBuilder.open(&c, with: l, project: p, force: true) }
            guard !c.segments.isEmpty else { throw ManiaicError("That would leave nothing in the cut.") }
            said = "The cut is now \(clockText(c.duration)) long."
        case "cut_words":
            let l = try line(a.int("line"), lines); c.cutWords(l.source, try words(try a.need("words"), l, p.clip(l.source)!), project: p, reason: "Cut on request")
        case "split":
            if let q = a.str("id"), case let id = try find(q, c), c.items.contains(where: { $0.id == id }) { guard c.split(item: id, at: try a.needNum("time"), rate: rate) else { throw ManiaicError("That time isn't inside it.") }; break }
            guard c.split(at: try a.needNum("time"), rate: rate) else { throw ManiaicError("There's already a join there, or that's outside the cut.") }
        case "trim":
            let id = try find(try a.need("id"), c), e = Cut.Edge(rawValue: a.str("edge") ?? "") ?? .tail, d = try a.needNum("seconds")
            if let s = c.segments.first(where: { $0.id == id }), let clip = p.clip(s.source) { c.trim(id, edge: e, by: d, clip: clip, rate: rate); said = "It's now \(f(c.segments.first { $0.id == id }!.length)) s long." }
            else { let it = c.items.first { $0.id == id }!; c.trimItem(id, edge: e, by: d, clip: it.source.flatMap(p.clip), rate: rate); said = "It's now \(f(c.items.first { $0.id == id }!.length)) s long." }
        case "move":
            let id = try find(try a.need("id"), c)
            if let from = c.segments.firstIndex(where: { $0.id == id }) { guard let to = a.int("position") else { throw ManiaicError("Main clips need a “position”.") }; c.move(id, toSlot: to - 1 > from ? to : to - 1) }
            else { let it = c.items.first { $0.id == id }!; c.moveItem(id, to: a.num("time") ?? it.at, lane: a.int("lane"), rate: rate) }
        case "delete": c.delete(Set(try ids(a, c)))
        case "duplicate": said = "New ids: \(c.duplicate(Set(try ids(a, c))).map(short).joined(separator: ", "))"
        case "set_clip": for id in try ids(a, c) { try setClip(id, a, &c, p) }
        case "set_ramp":
            let id = try find(try a.need("id"), c); guard c.segments.contains(where: { $0.id == id && $0.freeze == 0 }) else { throw ManiaicError("Only main clips can change speed gradually.") }
            if let v = try a.pick("curve", SpeedCurve.self) { let n = c.setSpeedCurve(id, v, rate: rate); guard !n.isEmpty else { throw ManiaicError("That clip is too short for this.") }; said = "Split into \(n.count) parts: \(n.map(short).joined(separator: ", ")). " }
            else if let m = a.num("middle") { guard c.rampMiddle(id, to: m, rate: rate) else { throw ManiaicError("That clip is too short for this.") } } else { c.setRamp(id, from: try a.needNum("from"), to: try a.needNum("to"), rate: rate) }
            said = (a.str("curve") == nil ? "" : said) + "The cut is now \(clockText(c.duration)) long."
        case "adjust_join":
            let id = try find(try a.need("id"), c), d = try a.needNum("seconds"), was = c
            switch a.str("how") { case "roll": c.roll(id, by: d, project: p); case "slip": c.slip(id, by: d, project: p); case "slide": c.slide(id, by: d, project: p); default: throw ManiaicError("“how” can be: roll, slip, slide.") }
            guard c != was else { throw ManiaicError("There's no spare footage to do that.") }
        case "add_adjustment":
            let at = rate.snap(max(0, try a.needNum("time"))); said = "Added \(short(c.place(Item(kind: .adjust, at: at, length: max(rate.frame, rate.snap(try a.needNum("seconds"))))))). It does nothing until you style it with set_clip."
        case "follow":
            let id = try find(try a.need("id"), c); guard let j = c.items.firstIndex(where: { $0.id == id && !$0.isSound }) else { throw ManiaicError("Only titles, overlays and adjustments can follow something.") }
            let it = c.items[j], path = try await Tracker.follow(CGRect(x: try a.needNum("x"), y: try a.needNum("y"), width: try a.needNum("w"), height: try a.needNum("h")), in: { var k = c; k.items.remove(at: j); return k }(), project: p, cache: cache, from: it.at, to: min(it.end, c.duration))
            c.items[j].ride(path); said = path.last!.time < min(it.end, c.duration) - 0.3 ? "Followed it until \(f(path.last!.time)) s, then lost it." : "It follows all the way."
        case "wear":
            let id = try find(try a.need("id"), c); guard let j = c.items.firstIndex(where: { $0.id == id && $0.look.model != nil }) else { throw ManiaicError("Only a 3D model placed as an overlay can be worn.") }
            if a.str("as") == "none" { c.items[j].look.takeOff(); said = "It's no longer worn."; break }
            if let v = try a.pick("as", Worn.Spot.self) { if c.items[j].look.model?.worn == nil { c.items[j].look.wear(v) } else { c.items[j].look.model?.worn?.spot = v } }
            guard c.items[j].look.model?.worn != nil else { throw ManiaicError("Say how it's worn: \(Worn.Spot.allCases.map(\.rawValue).joined(separator: ", ")).") }
            if let v = a.num("out") { c.items[j].look.model?.worn?.out = min(max(v, -20), 20) }
            try await HeadModel.fetch(); let seen = try await Heads.find(for: c.items[j], in: c, p)
            said = seen > 0.97 ? "It's on their head the whole time." : "It's on their head \(Int((seen * 100).rounded()))% of the time. Where no face can be seen, it's hidden."
        case "use_from_cut":
            let w = try a.need("from_cut").lowercased(); guard let from = p.cuts.first(where: { $0.title.lowercased() == w }) else { throw ManiaicError("There's no cut called “\(w)”.") }
            let ls = try a.ints("lines").sorted().map { try line($0, lines) }; guard let x = ls.first, let y = ls.last, ls.allSatisfy({ $0.source == x.source }) else { throw ManiaicError("Give lines from one recording.") }
            guard c.adopt(x.source, CutBuilder.gap(words: x.words.lowerBound..<y.words.upperBound, clip: p.clip(x.source)!, rate: rate), from: from, rate: rate) else { throw ManiaicError("\(from.title) leaves those lines out.") }
            said = "The cut is now \(clockText(c.duration)) long."
        case "name_speakers": let n = c.nameSpeakers(p, style: { var t = TitleTemplate.all.first { $0.id == "name" }!.title; Brand.load()?.style(&t); return t }()); guard n > 0 else { throw ManiaicError("No new speakers to name. Use set_speaker first.") }; said = "Added \(n) name\(n == 1 ? "" : "s")."
        case "translate_captions":
            let to = try a.need("language"); if let v = a.flag("both") { c.captions.both = v ? true : nil }; if to == "none" { c.captions.language = nil; c.captions.both = nil; break }
            let need = Set(Translator.lines(c, p))
            for x in a.d["translations"] as? [[String: Any]] ?? [] { if let l = x["line"] as? String, let t = x["text"] as? String, need.contains(l), !t.isEmpty { p.translations[to, default: [:]][l] = t } }
            var left = Translator.missing(c, p, to: to)
            if !left.isEmpty, let r = try? await Translator.onDevice(left, from: p.clips.first { !$0.words.isEmpty }?.language, to: to) { p.translations[to, default: [:]].merge(r) { $1 }; left = Translator.missing(c, p, to: to) }
            c.captions.language = to; c.captions.on = true
            said = left.isEmpty ? "Captions are in \(c.captions.both == true ? "both languages" : Languages.name(to))." : "These lines still need translating. Call again with translations for them:\n" + left.joined(separator: "\n")
        case "suggest_broll":
            await see(&p); let l = (try? await Jev.current()?.broll(c, p)) ?? Finder.broll(c, p)
            return .text(l.map { "- \(p.clip($0.clip)?.name ?? "") from \(f($0.from)) s, at \(f($0.at)) for \(f($0.length)) s: \($0.because), in “\($0.line)”" }.joined(separator: "\n").ifEmpty("Nothing in the project's B-roll clearly matches the words."))
        case "cut_to_beat":
            guard let m = c.items.filter({ $0.kind == .audio }).max(by: { $0.length < $1.length }), let clip = m.source.flatMap(p.clip) else { throw ManiaicError("Add music to the cut first.") }
            let every = min(max(a.int("every") ?? 1, 1), 16), b = try await Beat.find(clip).enumerated().filter { $0.offset % every == 0 }.map { m.at + ($0.element - m.start) / m.speed }.filter { $0 > m.at && $0 < m.end }
            guard !b.isEmpty else { throw ManiaicError("\(clip.name) has no steady beat.") }
            if a.flag("marks_only") == true { c.markers += b.map { Marker(time: rate.snap($0), text: "Beat") }; said = "Marked \(b.count) beats." } else { said = "Moved \(c.cutToBeat(b, project: p)) joins onto the beat." }
        case "switch_camera":
            let m = try media(try a.need("media"), p); guard m.hasVideo else { throw ManiaicError("\(m.name) has no picture.") }
            let who = Set(try ids(a, c)); var off: [UUID: Double] = [:]; for s in c.segments where who.contains(s.id) && off[s.source] == nil { if let x = p.clip(s.source).flatMap({ Sync.offset($0, m) }) { off[s.source] = x } }
            guard !off.isEmpty else { throw ManiaicError("\(m.name) doesn't sound like the same moment, so it can't be lined up.") }
            said = "Switched \(c.switchCamera(who, to: m, offsets: off, rate: rate)) clips."
        case "show_camera":
            let m = try media(try a.need("media"), p); guard c.show(m.id, at: try a.needNum("time"), project: p) else { throw ManiaicError("\(m.name) isn't lined up with the clip at that time, or wasn't filming. Use line_up_cameras first.") }
        case "set_plug_in":
            let ch = try a.need("channel").lowercased(), have = c.channels(p), want = try a.need("name")
            guard have.contains(ch) else { throw ManiaicError("There's no channel “\(ch)”. Channels: \(have.joined(separator: ", ")).") }
            var m = c.mixer[ch] ?? Channel(), l = m.plugins ?? []; let at = l.firstIndex { $0.name.lowercased() == want.lowercased() || $0.name.lowercased() == "au" + want.lowercased() }
            if a.flag("remove") == true { guard let at else { throw ManiaicError("\(want) isn't on that channel.") }; l.remove(at: at); said = "Removed it." }
            else {
                guard var x = at.map({ l[$0] }) ?? PlugIns.find(want) else { throw ManiaicError("There's no plug-in called “\(want)”. Use list_plug_ins.") }
                if at == nil { x.id = UUID() }; if let v = a.flag("off") { x.off = v }
                guard let u = PlugIns.unit(x, live: false) else { throw ManiaicError("\(x.name) didn't start.") }
                for (k, v) in a.d["settings"] as? [String: Any] ?? [:] { guard let v = (v as? NSNumber)?.doubleValue, u.set(k, v) else { throw ManiaicError("\(x.name) has no setting “\(k)”. It has: \(u.settings.map(\.name).joined(separator: ", ")).") } }
                x.state = u.state(); if let at { l[at] = x } else { l.append(x) }
                said = "\(x.name) is \(x.off ? "off" : "on") \(ch).\n" + u.settings.map { "- \($0.name): \(f($0.value)) \($0.unit) (\(f($0.least)) to \(f($0.most)))" }.joined(separator: "\n")
            }
            m.plugins = l.isEmpty ? nil : l; c.mixer[ch] = m == Channel() ? nil : m
        case "apply_brand":
            guard let b = Brand.load() else { throw ManiaicError("There's no brand kit yet. The person can make one on MANIAIC's start screen.") }
            var logo: SourceClip?; if let l = b.logo { if let have = p.clips.first(where: { $0.path == l }) { logo = have } else if let n = try? await Analysis.analyze(URL(fileURLWithPath: l), extra: true) { p.clips.append(n); logo = n } }
            c.apply(b, logo: logo, rate: rate)
        case "set_transition":
            let k = a.str("kind") ?? "none", kind = Transition.Kind(rawValue: k)
            guard k == "none" || kind != nil else { throw ManiaicError("“kind” can be: none, \(Transition.Kind.allCases.map(\.rawValue).joined(separator: ", ")).") }
            var made = kind.map { Transition($0, a.num("seconds") ?? $0.length) }
            if let w = a.str("from") { guard let way = Transition.Way(rawValue: w) else { throw ManiaicError("“from” can be: left, right, top, bottom.") }; made?.way = way }
            if let n = a.str("sound"), n != "none", made != nil {
                if n == "auto" { made?.sound = kind?.sound } else if let e = SoundEffect.named(n) { made?.sound = e.title } else if let t = LibraryTrack.named(n) { made?.sound = t.title } else { throw ManiaicError("There's no sound called “\(n)”. Look with find_sounds.") }
                made?.soundDB = a.num("sound_volume_db")
            }
            let who = Set(try ids(a, c)); for j in c.segments.indices where who.contains(c.segments[j].id) && (j > 0 || a.strs("ids") != ["all"]) { c.segments[j].transition = made }
        case "freeze_frame": guard c.freeze(at: try a.needNum("time"), for: try a.needNum("seconds"), rate: rate) else { throw ManiaicError("There's no clip at that time.") }
        case "add_title":
            let made = try a.str("template").map { n in guard let x = TitleTemplate.all.first(where: { $0.id == n }) else { throw ManiaicError("There's no title template “\(n)”.") }; return x }
            var t = made?.title ?? TitleText(""); try title(&t, a); guard !t.text.isEmpty else { throw ManiaicError("“text” is missing.") }
            var it = Item(kind: .title, at: rate.snap(max(0, try a.needNum("time"))), length: max(rate.frame, rate.snap(min(try a.needNum("seconds"), 3600)))); it.title = t; it.fadeIn = 0.25; it.fadeOut = 0.25
            it.look[.x] = a.num("x") ?? made?.x ?? (t.style == .lowerThird ? -0.2 : 0); it.look[.y] = a.num("y") ?? (made.map { $0.title.style != .lowerThird } == true ? made!.y : t.style == .lowerThird ? TitleText.lowerThirdHeight(c.captions) : 0)
            try fill(&it, a, c, p)
            said = "Added title \(short(c.place(it)))."
        case "add_design":
            let want = try a.need("design"); guard let d = Design(rawValue: want) ?? Design.allCases.first(where: { $0.title.lowercased() == want.lowercased() }) else { throw ManiaicError("There's no design called “\(want)”. Look with find_designs.") }
            var it = Item.graphic(Graphic(d), at: rate.snap(max(0, try a.needNum("time"))), canvas: Compositor.renderSize(c, p, short: 1080)); it.length = max(rate.frame, rate.snap(min(max(0.2, a.num("seconds") ?? d.plan.seconds), 3600)))
            try design(&it, a, p); if d.plan.photos > 0, a.d["photos"] == nil { it.graphic?.photos = p.pictures(d.plan.photos) }
            let left = it.graphic!.words == d.plan.words.map(\.1) && !d.plan.words.isEmpty
            said = "Added \(d.title) \(short(c.place(it)))\(left ? ", still with its example words" : "")."
        case "set_design":
            let id = try find(try a.need("id"), c); guard let j = c.items.firstIndex(where: { $0.id == id }), c.items[j].graphic != nil else { throw ManiaicError("That isn't a design.") }
            if let want = a.str("design") { guard let d = Design(rawValue: want) ?? Design.allCases.first(where: { $0.title.lowercased() == want.lowercased() }) else { throw ManiaicError("There's no design called “\(want)”. Look with find_designs.") }; c.items[j].graphic!.become(d) }
            try design(&c.items[j], a, p)
        case "set_title":
            let id = try find(try a.need("id"), c); guard let j = c.items.firstIndex(where: { $0.id == id }), var t = c.items[j].title else { throw ManiaicError("That isn't a title.") }
            try title(&t, a); c.items[j].title = t
            for (k, q) in [("x", Param.x), ("y", .y)] { if let v = a.num(k) { c.items[j].look.clearKeys(q); c.items[j].look[q] = v } }
            try fill(&c.items[j], a, c, p)
        case "add_library_sound":
            let want = try a.need("name"), piece = LibraryTrack.named(want), made = piece == nil ? SoundEffect.named(want) : nil
            guard piece != nil || made != nil else { let near = SoundLibrary.find(want).prefix(8).map(\.title); throw ManiaicError("There's no library sound called “\(want)”. \(near.isEmpty ? "Use find_sounds." : "Close: \(near.joined(separator: ", ")).")") }
            func bring(_ u: URL) async throws -> SourceClip { if let have = p.clips.first(where: { $0.path == u.path }) { return have }; let n = try await Analysis.analyze(u, extra: true); p.clips.append(n); return n }
            let lead = made?.lead ?? 0, volume = min(max(a.num("volume_db") ?? (piece?.isMusic == true ? -12 : -4), -60), 12)
            if let piece, piece.isMusic {
                let at = rate.snap(max(0, a.num("time") ?? 0)), room = c.duration - at; guard room > 0.5 else { throw ManiaicError("That's past the end of the cut.") }
                var m = try await Analysis.analyze(try piece.copy(), extra: true); let fit = a.flag("whole") != true && room >= 5; if fit, let u = try await Refit.fit(m, to: room, named: piece.title) { m = try await bring(u) } else { m = try await bring(URL(fileURLWithPath: m.path)) }
                var it = Item(kind: .audio, source: m.id, at: at, length: max(rate.frame, rate.snap(min(m.duration, room)))); it.volumeDB = volume; it.duck = a.flag("duck") ?? true; it.pinned = true; it.fadeOut = fit ? 0 : 1.5
                said = "Added \(piece.title) by \(piece.by), \(short(c.place(it)))."
            } else {
                let file: URL; if let piece { file = try piece.copy() } else { file = try made!.file() }
                let m = try await bring(file), name = piece?.title ?? made!.title
                if a.flag("every_cut") == true { let n = c.sound(m, atCuts: lead, rate: rate, volume: volume); guard n > 0 else { throw ManiaicError("The main track has no cuts.") }; said = "Added \(name) on \(n) cuts." }
                else {
                    var times = (a.d["at"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }; if times.isEmpty { times = [try a.needNum("time")] }; guard !times.isEmpty, times.count <= 200 else { throw ManiaicError("Give between 1 and 200 times.") }
                    let n = c.sound(m, hitting: times, lead: lead, rate: rate, volume: volume, duck: a.flag("duck") ?? false); guard n > 0 else { throw ManiaicError("Those times are outside the cut.") }; said = "Added \(name) \(n == 1 ? "once" : "\(n) times")."
                }
            }
        case "add_overlay", "add_sound":
            let m = try media(try a.need("media"), p), at = rate.snap(max(0, try a.needNum("time"))), from = min(max(a.num("from") ?? 0, 0), max(0, m.duration - 0.1)), sound = name == "add_sound"
            guard sound ? m.hasAudio : m.hasVideo else { throw ManiaicError("\(m.name) has no \(sound ? "sound" : "picture").") }
            var len = m.isImage ? a.num("seconds") ?? m.held : min(a.num("seconds") ?? m.duration - from, m.duration - from)
            if sound, a.num("seconds") == nil { len = min(len, max(1, c.duration - at)) }
            var it = Item(kind: sound ? .audio : m.isImage ? .image : .video, source: m.id, start: from, at: at, length: max(rate.frame, rate.snap(len)))
            if sound { it.volumeDB = a.num("volume_db") ?? (m.duration > 20 ? -12 : 0); it.duck = a.flag("duck") ?? (m.duration > 20); it.pinned = m.duration > 20; it.fadeIn = a.num("fade_in") ?? 0; it.fadeOut = a.num("fade_out") ?? (m.duration > 20 ? 1.5 : 0) }
            else { it.volumeDB = a.num("volume_db") ?? -60; it.dress(m); it.apply(Placement(rawValue: a.str("layout") ?? "full") ?? .full) }
            said = "Added \(short(c.place(it)))."
        case "set_captions":
            if let v = a.flag("on") { c.captions.on = v } else { c.captions.on = true }
            if let v = try a.pick("style", Captions.Style.self) { c.captions.style = v }
            if let v = a.int("words") { c.captions.words = min(max(v, 0), 8) }; if let v = a.num("shift") { c.captions.shift = v == 0 ? nil : min(max(v, -2), 2) }
            if let v = a.str("font") { guard v == "default" || NSFontManager.shared.availableFontFamilies.contains(v) || NSFont(name: v, size: 12) != nil else { throw ManiaicError("There's no typeface called “\(v)” on this Mac.") }; c.captions.font = v == "default" ? nil : v }
            if let v = a.num("size") { c.captions.size = min(max(v, 0.02), 0.2) }; if let v = a.num("height") { c.captions.height = min(max(v, 0), 1) }
            if let v = a.str("color") { c.captions.color = v }; if let v = a.str("accent") { c.captions.accent = v }; if let v = a.flag("uppercase") { c.captions.uppercase = v }
        case "set_canvas":
            if let v = try a.pick("shape", Canvas.Shape.self) { c.reshape(v, p) }; if let v = a.flag("follow_face") { c.canvas.followFace = v }; if let v = a.flag("hdr") { c.canvas.hdr = v ? true : nil }
            try await scan(&p)
        case "punch_in": try await scan(&p); c.punchIn(min(max(try a.needNum("amount"), 1), 2), project: p)
        case "set_mixer":
            let ch = try a.need("channel").lowercased(), have = c.channels(p)
            guard have.contains(ch) else { throw ManiaicError("There's no channel “\(ch)”. Channels: \(have.joined(separator: ", ")).") }
            var m = c.mixer[ch] ?? Channel()
            func db(_ k: String, _ lo: Double, _ hi: Double) -> Double? { a.num(k).map { min(max($0, lo), hi) } }
            if let v = db("gain_db", -60, 12) { m.gainDB = v }; if let v = db("pan", -1, 1) { m.pan = v }; if let v = db("low", -12, 12) { m.low = v }; if let v = db("mid", -12, 12) { m.mid = v }; if let v = db("high", -12, 12) { m.high = v }; if let v = db("compress", 0, 1) { m.compress = v }; if let v = db("gate", 0, 1) { m.gate = v == 0 ? nil : v }; if let v = db("deess", 0, 1) { m.deess = v == 0 ? nil : v }
            if let v = a.flag("mute") { m.mute = v }; if let v = a.flag("solo") { m.solo = v }
            c.mixer[ch] = m == Channel() ? nil : m
        case "match_loudness":
            guard let t = try a.pick("target", Loudness.Target.self) else { throw ManiaicError("“target” is missing.") }
            let r = try await Loudness.match(c, project: p, cache: cache, target: t); c.gainDB = r.gainDB
            said = "Loudness is now about \(String(format: "%.1f", r.lufs)) LUFS." + (r.limited ? " Going louder would distort. Compressing the voice channel first leaves more room." : "")
        case "add_marker": var m = Marker(time: rate.snap(max(0, try a.needNum("time"))), text: a.str("text") ?? ""); m.note = a.str("note"); m.color = a.str("color"); c.markers.append(m)
        case "edit_marker":
            let t = try a.needNum("time"); guard let i = c.markers.indices.min(by: { abs(c.markers[$0].time - t) < abs(c.markers[$1].time - t) }), abs(c.markers[i].time - t) < 1 else { throw ManiaicError("There's no marker near \(f(t)) s.") }
            if a.flag("delete") == true { c.markers.remove(at: i); said = "Deleted the marker."; break }
            if let v = a.str("text") { c.markers[i].text = v }; if let v = a.str("note") { c.markers[i].note = v.isEmpty ? nil : v }; if let v = a.str("color") { c.markers[i].color = v }; if let v = a.num("to") { c.markers[i].time = rate.snap(max(0, v)) }
        case "place_footage":
            let m = try media(try a.need("media"), p); guard let how = try a.pick("how", Cut.Way.self) else { throw ManiaicError("“how” is missing.") }
            let from = max(0, a.num("from") ?? 0), to = min(a.num("to") ?? (m.isImage ? from + m.held : m.duration), m.isImage ? 3600 : m.duration)
            guard to - from > rate.frame / 2 else { throw ManiaicError("“to” must come after “from”, inside the footage.") }
            let s = Cut.piece(m, TimeSpan(from, to), rate: rate)
            switch how {
            case .insert: c.insert([s], at: try a.needNum("time"), rate: rate)
            case .overwrite: c.overwrite([s], at: try a.needNum("time"), rate: rate)
            case .append: c.segments.append(s)
            case .replace: guard c.replace(try find(try a.need("id"), c), with: m, from: from, rate: rate) else { throw ManiaicError("\(m.name) is too short, or isn't the same kind of thing.") }
            case .fit: guard c.fit(m, TimeSpan(from, to), over: TimeSpan(try a.needNum("time"), try a.needNum("until")), rate: rate) else { throw ManiaicError("That would need a speed outside 0.1 to 16 times.") }
            }
            said = "\(how == .replace ? "" : "New id: \(short(how == .fit ? c.segments.first { x in !old.segments.contains { $0.id == x.id } && x.source == m.id }?.id ?? s.id : s.id)). ")The cut is now \(clockText(c.duration)) long."
        case "add_color":
            let k = try p.solid(a.str("color") ?? "#000000"), s = Cut.piece(k, TimeSpan(0, min(max(try a.needNum("seconds"), rate.frame), 3600)), rate: rate), t = try a.needNum("time")
            if a.flag("overwrite") == true { c.overwrite([s], at: t, rate: rate) } else { c.insert([s], at: t, rate: rate) }
            said = "Added \(short(s.id)). The cut is now \(clockText(c.duration)) long."
        case "delete_range":
            let x = try a.needNum("from"), y = try a.needNum("to"); guard y > x else { throw ManiaicError("“to” must come after “from”.") }
            if a.flag("leave_gap") == true { c.lift(x, y, leaving: try p.solid(), rate: rate) } else { c.deleteRange(x, y, rate: rate) }
            guard !c.segments.isEmpty else { throw ManiaicError("That would leave nothing in the cut.") }
            said = "The cut is now \(clockText(c.duration)) long."
        case "lift": let l = Set(try ids(a, c)); c.lift(l, leaving: try p.solid())
        case "trim_to":
            let t = try a.needNum("time")
            switch a.str("side") {
            case "start": guard c.trim(.head, to: t, rate: rate) else { throw ManiaicError("There's already a join there, or that's outside the cut.") }
            case "end": guard c.trim(.tail, to: t, rate: rate) else { throw ManiaicError("There's already a join there, or that's outside the cut.") }
            case "join": guard c.extend(to: rate.snap(t), project: p) else { throw ManiaicError("There's no spare footage to do that.") }
            default: throw ManiaicError("“side” can be: start, end, join.")
            }
            said = "The cut is now \(clockText(c.duration)) long."
        case "set_track":
            let k = try a.need("track").lowercased(), have = ["main"] + Set(c.items.map(\.track)).sorted(); guard have.contains(k) else { throw ManiaicError("There's no track “\(k)”. Tracks: \(have.joined(separator: ", ")).") }
            c.setTrack(k) { if let v = a.flag("locked") { $0.locked = v }; if let v = a.flag("hidden") { $0.hidden = v } }
        case "paste_settings":
            let from = try find(try a.need("from"), c); let w = a.strs("what").compactMap { x -> Cut.Paste? in x == "volume" ? .volume : x == "speed" ? .speed : Look.Part(rawValue: x).map { .look($0) } }
            c.paste(c.settings(of: from)!, w.isEmpty ? Cut.Paste.usual : Set(w), to: Set(try ids(a, c)).subtracting([from]), rate: rate)
        case "auto_color":
            let l = try ids(a, c), r = try await AutoColour.settings(for: l, in: c, project: p, matching: try a.str("match").map { try find($0, c) }); c.apply(r)
            said = l.compactMap { id in r[id].map { v in "\(short(id)): " + v.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue) \(f($0.value))" }.joined(separator: ", ") } }.joined(separator: "\n")
        case "level_clips": let n = c.level(Set(try ids(a, c)), project: p, to: min(max(a.num("target_db") ?? -20, -40), -10)); guard n > 0 else { throw ManiaicError("Those clips have no sound loud enough to measure.") }; said = "Set the volume of \(n) clip\(n == 1 ? "" : "s")."
        case "get_captions": return .text((c.captions.on ? "" : "Captions are off.\n") + CaptionMaker.editable(c, p).enumerated().map { "[\($0 + 1)] \(f($1.start))-\(f($1.end)) \($1.text)" }.joined(separator: "\n").ifEmpty("There's no speech to caption."))
        case "check_words":
            let right = a.strs("right"); if !right.isEmpty { p.knownWords = (p.knownWords ?? []) + right }
            let l = await CaptionMaker.doubts(c, p)
            said = l.map { "- \($0.text) at \(f($0.time)) s\($0.count > 1 ? ", \($0.count) times" : ""): … \($0.before) \($0.text) \($0.after) …\($0.guesses.isEmpty ? "" : " Perhaps \($0.guesses.joined(separator: ", "))")" }.joined(separator: "\n").ifEmpty("Nothing looks wrong.")
        case "edit_captions":
            if a.flag("automatic") == true { c.captions.lines = nil; said = "Captions follow the words as spoken again."; break }
            var l = CaptionMaker.editable(c, p); let n = l.count; var gone: Set<UUID> = []
            for x in (a.d["changes"] as? [[String: Any]] ?? []).map(Args.init) {
                guard let k = x.int("line"), k >= 1, k <= n else { throw ManiaicError("There's no caption line \(x.int("line").map(String.init) ?? "without a number").") }
                if let t = x.str("text") { if t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { gone.insert(l[k - 1].id) } else { l[k - 1].text = t } }
                if let v = x.num("start") { l[k - 1].start = max(0, v) }; if let v = x.num("end") { l[k - 1].end = v }
                guard l[k - 1].end > l[k - 1].start else { throw ManiaicError("Line \(k) would end before it starts.") }
            }
            for x in (a.d["add"] as? [[String: Any]] ?? []).map(Args.init) { let s = max(0, try x.needNum("start")), e = try x.needNum("end"); guard e > s else { throw ManiaicError("A caption must end after it starts.") }; l.append(Subtitle(start: s, end: e, text: try x.need("text"))) }
            c.captions.lines = l.filter { !gone.contains($0.id) }.sorted { $0.start < $1.start }; c.captions.on = true; said = "There are now \(c.captions.lines!.count) caption lines."
        case "import_captions":
            let l = try Subtitles.read(URL(fileURLWithPath: (try a.need("path") as NSString).expandingTildeInPath)); c.captions.lines = l; c.captions.on = true
            said = "Loaded \(l.count) lines, from \(f(l[0].start)) to \(f(l.map(\.end).max()!)) s."
        case "new_timeline":
            let n = p.newTimeline(a.flag("empty") == true ? nil : c, like: c, name: a.str("name").map { String($0.prefix(60)) }); p.cuts.append(n)
            return .text("Added “\(n.title)”\(n.segments.isEmpty ? ", empty" : ", a copy of \(c.title)"). Name it in “cut” to work on it.")
        case "rename_timeline":
            guard c.kind == .own || c.kind == .short else { throw ManiaicError("\(c.title) keeps its name. Only added timelines and shorts can be renamed.") }
            c.name = p.freeName(String(try a.need("name").prefix(60)), except: c.id); said = "It's now called “\(c.title)”."
        case "delete_timeline":
            let w = try a.need("name").lowercased(); guard let j = p.cuts.firstIndex(where: { $0.title.lowercased() == w && ($0.kind == .own || $0.kind == .short) }) else { throw ManiaicError("There's no added timeline or short called “\(w)”.") }
            p.cuts.remove(at: j); return .text("Deleted “\(w)”.")
        case "suggest_finish":
            try await scan(&p); let l = await Ideas.placed(Ideas.rules(c, p), c, p, cache: cache), want = a.strs("add")
            func line(_ i: Idea) -> String { "- \(short(i.id)) \(clockText(i.time(in: c) ?? 0)) \(i.kind.rawValue) “\(i.name)”\(i.kind == .title || i.kind == .transition ? (i.sound ?? i.transition?.sound).map { " with \($0)" } ?? "" : ""): \(i.why)" }
            if want.isEmpty { return .text(l.isEmpty ? "Nothing stands out from the joins and words alone." : l.map(line).joined(separator: "\n")) }
            let picked = try want == ["all"] ? l : want.map { w in guard let i = l.first(where: { short($0.id) == w.lowercased() }) else { throw ManiaicError("There's no suggestion “\(w)” now. Call suggest_finish without “add” to see the list.") }; return i }
            guard !picked.isEmpty else { throw ManiaicError("There's nothing to add.") }
            for i in picked { let k = try await i.clip(p, c); if let k, p.clip(k.id) == nil { p.clips.append(k) }; i.add(to: &c, clip: k, rate: rate) }
            said = "Added:\n" + picked.map(line).joined(separator: "\n")
        case "make_short":
            guard let x = a.int("from_line"), let y = a.int("to_line"), x <= y else { throw ManiaicError("“from_line” must come before “to_line”.") }
            try await scan(&p)
            var n = try Shorts.build(.init(lines: x...y, title: String(try a.need("name").prefix(60)), why: ""), from: c, sentences: lines, project: p)
            while p.cuts.contains(where: { $0.name == n.name }) { n.name! += " 2" }
            p.cuts.append(n); return .text("Made “\(n.title)”, \(clockText(n.duration)) long, vertical with captions.")
        case "review":
            try await scan(&p); c = try await Reviewer.reviewAndFix(c, project: p, cache: cache)
            said = (c.reviewLog + c.notes.map { "\(f($0.time)) s: \($0.text)" }).joined(separator: "\n")
        case "view_frame":
            let img = try await Exporter.still(c, project: p, cache: cache, at: try a.needNum("time"))
            guard let d = NSBitmapImageRep(cgImage: img).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { throw ManiaicError("Couldn't make the picture.") }
            return .picture(d, "image/jpeg")
        case "export":
            let u = URL(fileURLWithPath: (try a.need("path") as NSString).expandingTildeInPath), k = try a.need("format")
            guard !p.clips.contains(where: { $0.path == u.path }) else { throw ManiaicError("That would replace the original footage.") }
            guard a.flag("replace") == true || !FileManager.default.fileExists(atPath: u.path) else { throw ManiaicError("A file already exists there.") }
            var part: TimeSpan?
            if a.num("from") != nil || a.num("to") != nil { let x = TimeSpan(max(0, a.num("from") ?? 0), min(a.num("to") ?? c.fullDuration, c.fullDuration)); guard x.length > rate.frame else { throw ManiaicError("“to” must come after “from”, inside the cut.") }; part = x }
            if let pre = Exporter.Preset(rawValue: k) { try await Exporter.movie(c, project: p, cache: cache, to: u, preset: pre, options: .init(range: part, fps: a.num("fps"), megabytes: a.num("max_mb"), bare: a.flag("overlays_only") == true)) }
            else {
                if let part { c = c.slice(part.start, part.end, rate: rate) }
                var p = p; if ["fcpxml", "premiere", "otio"].contains(k) { (c, p) = try await Exporter.forOthers(c, project: p, cache: cache, beside: u) }
                let t = switch k { case "srt": Exporter.srt(c, project: p); case "vtt": Exporter.vtt(c, project: p); case "fcpxml": Exporter.fcpxml(c, project: p, title: c.title); case "premiere": Exporter.premiereXML(c, project: p, title: c.title); case "otio": try Exporter.otio(c, project: p, title: c.title); default: throw ManiaicError("Unknown format \(k).") }
                try t.write(to: u, atomically: true, encoding: .utf8)
                let o = Exporter.leftOut(c, open: k == "otio"); if k != "srt", k != "vtt", !o.isEmpty { return .text("Saved \(u.path). Other editors won't get: \(o.joined(separator: ", ")).") }
            }
            return .text("Saved \(u.path)")
        default: throw ManiaicError("There's no tool called \(name).")
        }
        let touched = c.finish(from: old, moving: !["move", "trim"].contains(name) || c.segments != old.segments)
        if touched, c == old { throw ManiaicError("That's on a locked track. Unlock it first with set_track.") }
        p.cuts[i] = c
        // Whoever edits without seeing the picture should still know where the words ended up.
        for it in c.items where it.title != nil {
            if let was = old.items.first(where: { $0.id == it.id }), was.title == it.title, was.look == it.look { continue }
            guard let (words, off) = spot(it, c, p) else { continue }
            said += " Title \(short(it.id)) \(words) (0, 0 is the bottom left), letter size \(String(format: "%.3f", it.title?.size ?? 0))." + (off.isEmpty ? "" : " It runs off the \(off.joined(separator: " and ")) edge, so make it smaller, break the line or move it.")
        }
        return .text(said + (touched ? " Locked tracks stayed as they were." : ""))
    }

    private func see(_ p: inout Project) async { for c in p.clips where c.hasVideo && p.sights[c.id] == nil { p.sights[c.id] = await Sights.look(c) } }
    private func scan(_ p: inout Project) async throws { for c in p.clips where c.hasVideo && !c.extra && p.faces[c.id] == nil { p.faces[c.id] = await FaceScan.scan(c) } }

    private func setClip(_ id: UUID, _ a: Args, _ c: inout Cut, _ p: Project) throws {
        let rate = p.rate, clip = (c.segments.first { $0.id == id }?.source ?? c.items.first { $0.id == id }?.source).flatMap(p.clip)
        if let v = a.num("speed") { c.setSpeed(id, v, rate: rate) }
        if let v = a.num("volume_db") { c.setVolume(id, db: v) }
        if let v = a.flag("off") { c.turnOff([id], v) }
        func dress(_ l: inout Look) throws {
            for (k, v) in a.d["settings"] as? [String: Any] ?? [:] { guard let q = Param(rawValue: k), let x = (v as? NSNumber)?.doubleValue else { throw ManiaicError("There's no setting “\(k)”.") }; l.clearKeys(q); l[q] = x }
            for (k, v) in a.d["effects"] as? [String: Any] ?? [:] { guard let e = Effect(rawValue: k), let x = (v as? NSNumber)?.doubleValue else { throw ManiaicError("There's no effect “\(k)”.") }; l[e] = x }
            if let v = try a.pick("filter", Filter.self) { l.filter = v; l.filterAmount = nil }; if let v = a.num("filter_strength") { l.filterAmount = v > 0.995 ? nil : max(0, v) }; if let v = try a.pick("fit", Fit.self) { l.fit = v }; if let v = a.flag("mirrored") { l.mirrored = v }
            if let v = a.num("clean_noise") { l.clean = v <= 0 ? nil : min(max(v, 0.05), 1) }
            if let v = a.num("denoise") { l.denoise = v <= 0 ? nil : min(v, 1) }
            if let m = a.d["color_range"] as? [String: Any] {
                let q = Args(d: m); if let h = q.num("hue"), h < 0 { l.pick = nil } else {
                    var k = l.pick ?? ColourPick(); if let v = q.num("hue") { k.hue = v.truncatingRemainder(dividingBy: 360) }; if let v = q.num("width") { k.width = min(max(v, 2), 180) }; if let v = q.num("min_saturation") { k.minSaturation = min(max(v, 0), 1) }
                    if let v = q.num("dark") { k.dark = min(max(v, 0), 1) }; if let v = q.num("light") { k.light = min(max(v, 0), 1) }; if let v = q.num("soft") { k.soft = min(max(v, 0), 1) }; if let v = q.num("turn") { k.turn = min(max(v, -180), 180) }
                    if let v = q.num("saturation") { k.saturation = min(max(v, 0), 2) }; if let v = q.num("brightness") { k.brightness = min(max(v, -1), 1) }; if let v = q.num("rest") { k.rest = min(max(v, 0), 1) }; l.pick = k
                }
            }
            if let m = a.d["model"] as? [String: Any] {
                guard var k = l.model else { throw ManiaicError("“model” is for 3D models, and \(short(id)) isn't one.") }; let q = Args(d: m)
                if let v = try q.pick("light", ModelLook.Light.self) { k.light = v }; if let v = q.num("brightness") { k.brightness = min(max(v, 0), 4) }; if let v = q.num("light_turn") { k.lightTurn = v.truncatingRemainder(dividingBy: 360) }
                if let v = try q.pick("finish", ModelLook.Finish.self) { k.finish = v }; if let v = q.num("spin") { k.spin = min(max(v, -1440), 1440) }; if let v = q.flag("shadow") { k.shadow = v }
                if let v = q.flag("plays") { k.plays = v }; if let v = q.num("pace") { k.pace = min(max(v, 0.05), 10) }; if let v = q.num("lens") { k.lens = min(max(v, 8), 100) }
                if let v = q.str("animation") { let have = clip?.motions ?? []; guard v.isEmpty || have.contains(v) else { throw ManiaicError("It has no animation “\(v)”. It has: \(have.joined(separator: ", ").ifEmpty("none")).") }; k.animation = v.isEmpty ? nil : v }
                l.model = k
            }
            if let v = a.num("steady") { l.steady = v <= 0 ? nil : min(v, 1) }
            if let v = a.str("background") { if v == "none" { l.backdrop = nil } else if let k = Backdrop.Kind(rawValue: v), k != .color { let c = l.backdrop?.cut; l.backdrop = Backdrop(k); l.backdrop!.cut = c } else if v.hasPrefix("#") { let c = l.backdrop?.cut; l.backdrop = Backdrop(.color); l.backdrop!.color = v; l.backdrop!.cut = c } else { throw ManiaicError("“background” can be none, remove, blur or a colour like #24465A.") } }
            if let v = a.flag("behind_person") { l.behind = v ? l.behind ?? Cutout() : nil }
            if let q = (a.d["cutout"] as? [String: Any]).map({ Args(d: $0) }) {
                func with(_ c: Cutout?) -> Cutout { Cutout(fine: q.flag("fine") ?? c?.fine ?? false, edge: q.num("edge") ?? c?.edge ?? 0, soft: q.num("soft") ?? c?.soft ?? 0) }
                guard l.behind != nil || l.backdrop != nil else { throw ManiaicError("“cutout” goes with “background” or “behind_person”.") }
                if l.behind != nil { l.behind = with(l.behind) }; if l.backdrop != nil { l.backdrop!.cut = with(l.backdrop!.cut) }
            }
            if let v = a.d["parts_off"] {
                guard let names = v as? [String], names.allSatisfy({ Look.Rest(rawValue: $0) != nil }) else { throw ManiaicError("“parts_off” is a list of: \(Look.Rest.allCases.map(\.rawValue).joined(separator: ", ")).") }
                for r in Look.Rest.allCases { l.turn(r, on: !names.contains(r.rawValue)) }
            }
            if let v = a.str("blend") { guard v == "normal" || Blend(rawValue: v) != nil else { throw ManiaicError("“blend” can be: normal, \(Blend.allCases.map(\.rawValue).joined(separator: ", ")).") }; l.blend = Blend(rawValue: v) }
            if let v = a.str("lut") { if v == "none" { l.lut = nil } else { guard let x = LUTs.all().first(where: { $0.name.lowercased() == v.lowercased() }) else { throw ManiaicError("There's no colour table “\(v)”. There is: \(LUTs.all().map(\.name).joined(separator: ", ").ifEmpty("none yet")).") }; l.lut = x } }
            if let v = a.num("lut_strength"), let x = l.lut { l.lut = LUT(x.path, strength: v) }
            if let m = a.d["mask"] as? [String: Any] {
                let q = Args(d: m)
                if q.str("shape") == "none" { l.mask = nil } else {
                    var k = l.mask ?? Mask(); if let v = try q.pick("shape", Mask.Shape.self) { k.shape = v }
                    if let p = q.d["points"] as? [[NSNumber]] {
                        guard var n = Mask.drawn(p.filter { $0.count == 2 }.map { CGPoint(x: $0[0].doubleValue, y: $0[1].doubleValue) }, corners: q.flag("smooth") != true) else { throw ManiaicError("A drawn mask needs three points or more that enclose something, each [x, y] from 0 to 1.") }; n.inverted = k.inverted; k = n
                    } else if k.shape == .drawn, k.points == nil { throw ManiaicError("A drawn mask needs “points”.") }
                    if let v = q.num("x") { k.x = min(max(v, -1), 1) }; if let v = q.num("y") { k.y = min(max(v, -1), 1) }; if let v = q.num("w") { k.w = min(max(v, 0.01), 3) }; if let v = q.num("h") { k.h = min(max(v, 0.01), 3) }
                    if let v = q.num("feather") { k.feather = min(max(v, 0), 1) }; if let v = q.num("rotation") { k.rotation = v }; if let v = q.flag("inverted") { k.inverted = v }; l.mask = k
                }
            }
            if let g = a.d["grade"] as? [String: Any] {
                func wheel(_ k: String) -> Grade.Wheel { let q = Args(d: g[k] as? [String: Any] ?? [:]); return .init(x: q.num("x") ?? 0, y: q.num("y") ?? 0, level: q.num("level") ?? 0) }
                var k = Grade(); k.shadows = wheel("shadows"); k.mids = wheel("mids"); k.highlights = wheel("highlights")
                let c = (g["curve"] as? [[NSNumber]] ?? []).filter { $0.count == 2 }.map { Grade.Point($0[0].doubleValue, $0[1].doubleValue) }; if c.count > 1 { k.curves[.all] = c }
                l.grade = k.isPlain ? nil : k
            }
            if a.flag("clear_keyframes") == true { Param.allCases.forEach { l.clearKeys($0) } }
            let ks = a.d["keyframes"] as? [[String: Any]] ?? []
            for q in Set(ks.compactMap { ($0["param"] as? String).flatMap(Param.init) }) { l.clearKeys(q) }
            for k in ks { guard let q = (k["param"] as? String).flatMap(Param.init), let t = (k["time"] as? NSNumber)?.doubleValue, let v = (k["value"] as? NSNumber)?.doubleValue else { throw ManiaicError("Each keyframe needs param, time and value.") }; l.setKey(q, at: t, v); l.setEase((k["ease"] as? String).flatMap(Ease.init) ?? .smooth, near: t, q) }
        }
        if let i = c.segments.firstIndex(where: { $0.id == id }) {
            try dress(&c.segments[i].look)
            if let v = a.flag("reversed") { c.segments[i].reversed = v }; if let v = a.flag("muted") { c.segments[i].muted = v }
            if let v = a.flag("smooth") { c.segments[i].smooth = v }; if let v = a.num("sound_lead") { c.segments[i].lead = min(max(v, -5), 5) }
            // Longer than this can't be prepared, and then nothing in the cut plays.
            let s = c.segments[i], long = s.span.length
            if a.flag("reversed") == true, long > Segment.longestReverse { throw ManiaicError("Reverse works on clips up to two minutes long. Split this one first.") }
            if s.smooth, a.flag("smooth") == true || a.num("speed") != nil, min(s.speed, s.rampTo ?? s.speed) < 0.95, long > Segment.longestSmooth { throw ManiaicError("Smooth slow motion works on clips up to a minute long. Split this one first.") }
        } else if let i = c.items.firstIndex(where: { $0.id == id }) {
            try dress(&c.items[i].look)
            if let v = a.num("fade_in") { c.items[i].fadeIn = min(max(v, 0), 30) }; if let v = a.num("fade_out") { c.items[i].fadeOut = min(max(v, 0), 30) }; if let v = a.flag("duck") { c.items[i].duck = v }
            c.settle(keep: id)
        }
    }

    // MARK: Telling Claude what's there

    private func clockText(_ s: Double) -> String { String(format: "%d:%04.1f", Int(s) / 60, s - Double(Int(s) / 60 * 60)) }

    private func model(_ c: SourceClip) -> String { "3D model" + ((c.motions ?? []).isEmpty ? "" : " with animations " + c.motions!.map { "“\($0)”" }.joined(separator: " ")) }
    private func overview(_ p: Project) -> String {
        var o = ["Media:"]
        for c in p.clips { o.append("- \(c.name): \(c.nest != nil ? "nested clip" : c.isModel ? model(c) : c.isImage ? "picture" : c.hasVideo ? "video" : "sound"), \(c.isImage ? "" : clockText(c.duration) + ", ")\(c.extra ? "for placing by hand" : c.words.isEmpty ? "no speech" : "\(c.words.count) words")\(c.voice == .off ? "" : ", voice cleanup \(c.voice.rawValue)")") }
        o.append("Cuts:")
        for c in p.cuts { o.append("- \(c.title): \(clockText(c.duration)), \(c.segments.count) clips, \(c.items.count) other items, \(c.kind == .nest ? "inside a nested clip, " : "")shape \(c.canvas.shape.rawValue)\(c.canvas.hdr == true ? " in HDR" : ""), captions \(c.captions.on ? c.captions.style.rawValue : "off"), channels: \(c.channels(p).joined(separator: ", "))") }
        for s in p.cameras { o.append("Cameras of one moment: " + s.compactMap { p.clip($0.clip)?.name }.joined(separator: ", ")) }
        if !p.versions.isEmpty { o.append("Saved versions: " + p.versions.map(\.name).joined(separator: ", ")) }
        if !p.speakers.isEmpty { o.append("Speakers: " + p.speakers.joined(separator: ", ")) }
        return o.joined(separator: "\n")
    }

    private func script(_ cut: Cut, _ p: Project, _ lines: [Sentence]) -> String {
        let c = p.opened(cut)
        return lines.map { l in
            let clip = p.clip(l.source)!, inside = l.words.filter { c.covers(l.source, clip.words[$0].span.mid) }
            let why = c.removals.first { $0.source == l.source && $0.kind != .pause && $0.span.contains(l.span.mid) && c.isOut($0) }
            let warn = why?.risk.map { " May change the meaning: \($0)" } ?? ""
            if inside.isEmpty { return "[\(l.id)] OUT \(l.text)\(why.map { " (\($0.reason))" } ?? "")\(warn)" }
            let at = c.timelineTime(source: l.source, at: clip.words[inside[0]].span.mid).map(f) ?? "?"
            let gone = l.words.filter { !inside.contains($0) }.map { clip.words[$0].text }
            return "[\(l.id)] at \(at) s: \(clip.words[l.words.lowerBound].speaker.map { "(\($0)) " } ?? "")\(l.text)\(gone.isEmpty ? "" : " (cut words: \(gone.joined(separator: " ")))")"
        }.joined(separator: "\n").ifEmpty("There's no speech in this project.")
    }

    private func timeline(_ c: Cut, _ p: Project) -> String {
        func look(_ l: Look) -> String {
            var o = Param.allCases.filter { l[$0] != $0.neutral }.map { "\($0.rawValue) \(f(l[$0]))" }
            if l.filter != .none { o.append("filter \(l.filter.rawValue)\(l.filterAmount.map { " at \(f($0))" } ?? "")") }
            o += l.effects.map { "\($0.key.rawValue) \(f($0.value))" }.sorted()
            o += l.keys.map { "\($0.key.rawValue) animated \($0.value.map { "\(f($0.time))s=\(f($0.value))" }.joined(separator: " "))" }.sorted()
            if l.mirrored { o.append("mirrored") }; if let v = l.lut { o.append("lut \(v.name) \(f(v.strength))") }; if l.grade != nil { o.append("graded") }; if let v = l.blend { o.append("blend \(v.rawValue)") }
            if l.behind != nil { o.append("behind_person") }; if let v = l.backdrop { o.append("background \(v.kind == .color ? v.color : v.kind.rawValue)") }; if let v = l.steady { o.append("steady \(f(v))") }; if let v = l.denoise { o.append("denoise \(f(v))") }; if let v = l.clean { o.append("clean_noise \(f(v))") }; if let v = l.pick { o.append("changes colours near \(Int(v.hue))°") }
            if let m = l.model { o.append("3D: \(m.light.rawValue) light\(m.brightness == 1 ? "" : " at \(f(m.brightness))"), finish \(m.finish.rawValue)\(m.spin == 0 ? "" : ", spin \(f(m.spin))")\(m.plays ? m.animation.map { ", plays “\($0)”" } ?? "" : ", its animation is stopped")\(m.pace == 1 ? "" : " at \(f(m.pace)) speed")\(m.shadow ? "" : ", no shadow")\(m.worn.map { ", worn as \($0.spot.title.lowercased())\($0.out == 0 ? "" : ", \(f($0.out)) cm out")" } ?? "")") }
            if let m = l.mask { o.append("mask \(m.shape.rawValue) at \(f(m.x)),\(f(m.y)) size \(f(m.w))x\(f(m.h))\(m.inverted ? " inverted" : "")") }
            return o.isEmpty ? "" : " {" + o.joined(separator: ", ") + "}"
        }
        var o = ["\(c.title), \(clockText(c.duration)). Main track:"]
        for x in c.placed {
            let s = x.segment, clip = p.clip(s.source)
            var e: [String] = []
            if let r = s.rampTo { e.append("speed \(f(s.speed)) to \(f(r))") } else if s.speed != 1 { e.append("speed \(f(s.speed))") }; if s.smooth { e.append("smooth") }; if c.lead(x.index) != 0 { e.append("sound starts \(f(abs(s.lead))) s \(s.lead > 0 ? "early" : "late")") }; if s.reversed { e.append("reversed") }; if s.freeze > 0 { e.append("still frame") }; if s.muted { e.append("muted") }; if s.volumeDB != 0 { e.append("\(f(s.volumeDB)) dB") }
            if s.off { e.append("off") }
            if let t = s.transition { e.append("\(t.kind.rawValue) in \(f(t.duration)) s\(t.sound.map { " with the sound \($0)" } ?? "")") }
            let said = clip?.words.filter { s.span.contains($0.span.mid) }.prefix(9).map(\.text).joined(separator: " ") ?? ""
            o.append("\(x.index + 1). \(short(s.id)) \(f(x.at))-\(f(x.end)) \(clip?.name ?? "missing")\(said.isEmpty ? "" : " “\(said)”")\(e.isEmpty ? "" : " [\(e.joined(separator: ", "))]")\(look(s.look))")
        }
        if !c.items.isEmpty { o.append("Other items:") }
        for i in c.items.sorted(by: { $0.at < $1.at }) {
            let what = i.title.map { "title “\($0.text)” (\($0.style.rawValue), letter size \(String(format: "%.3f", $0.size))\(spot(i, c, p).map { ", " + $0.words } ?? ""))" } ?? i.graphic.map { g in "design \(g.design.rawValue)\(g.words.isEmpty ? "" : " “\(g.words.map { $0.replacingOccurrences(of: "\n", with: " / ") }.joined(separator: "” “"))”")\((g.photos ?? []).isEmpty ? "" : " showing \(g.photos!.compactMap { p.clip($0)?.name }.joined(separator: ", "))")" } ?? "\(i.kind.rawValue) \(i.source.flatMap(p.clip)?.name ?? "missing")"
            o.append("- \(short(i.id)) \(f(i.at))-\(f(i.end)) \(i.isSound ? "sound" : "overlay") lane \(i.lane): \(what)\(i.source != nil && i.volumeDB != 0 ? " \(f(i.volumeDB)) dB" : "")\(i.duck ? " ducks" : "")\(i.off == true ? " off" : "")\(i.angle == true ? " (camera switch)" : "")\(look(i.look))")
        }
        if !c.markers.isEmpty { o.append("Markers: " + c.markers.map { "\(f($0.time)) \($0.text)\($0.note.map { " (\($0))" } ?? "")" }.joined(separator: "; ")) }
        for (k, t) in c.tracks.sorted(by: { $0.key < $1.key }) { o.append("Track \(k): \([t.locked ? "locked" : nil, t.hidden ? "hidden" : nil].compactMap { $0 }.joined(separator: ", "))") }
        if c.captions.lines != nil { o.append("Captions have been edited by hand.") }
        if c.gainDB != 0 { o.append("Overall gain \(f(c.gainDB)) dB") }
        for (k, m) in c.mixer.sorted(by: { $0.key < $1.key }) { o.append("Mixer \(k): gain \(f(m.gainDB)), pan \(f(m.pan)), eq \(f(m.low))/\(f(m.mid))/\(f(m.high)), compress \(f(m.compress))\(m.gate.map { ", gate \(f($0))" } ?? "")\(m.deess.map { ", de-ess \(f($0))" } ?? "")\(m.mute ? ", muted" : "")\(m.solo ? ", solo" : "")\((m.plugins ?? []).map { ", \($0.name)\($0.off ? " (off)" : "")" }.joined())") }
        return o.joined(separator: "\n")
    }
}

extension String { func ifEmpty(_ s: String) -> String { isEmpty ? s : self } }

/// Ready-made places for an overlay.
public enum Placement: String, CaseIterable, Sendable {
    case full, topRight = "top_right", topLeft = "top_left", bottomRight = "bottom_right", bottomLeft = "bottom_left", leftHalf = "left_half", rightHalf = "right_half"
    public var title: String { switch self { case .full: "Full frame"; case .topRight: "Top right"; case .topLeft: "Top left"; case .bottomRight: "Bottom right"; case .bottomLeft: "Bottom left"; case .leftHalf: "Left half"; case .rightHalf: "Right half" } }
}

extension Item {
    public mutating func apply(_ p: Placement) {
        for q in [Param.scale, .x, .y, .cropLeft, .cropRight] { look.clearKeys(q); look[q] = q.neutral }
        if look.model != nil {   // the whole model always stays inside the frame
            let half = p == .leftHalf || p == .rightHalf, side = p == .full ? 0.0 : p == .leftHalf || p == .topLeft || p == .bottomLeft ? -1 : 1
            look.fit = .fit; look[.scale] = p == .full ? 1 : half ? 0.9 : 0.42; look[.x] = side * (half ? 0.25 : 0.34); look[.y] = p == .topRight || p == .topLeft ? 0.28 : p == .bottomRight || p == .bottomLeft ? -0.28 : 0; return
        }
        look.fit = p == .full ? .fill : p == .leftHalf || p == .rightHalf ? .fill : .fit
        switch p {
        case .full: break
        case .leftHalf: look[.cropLeft] = 0.25; look[.cropRight] = 0.25; look[.x] = -0.25
        case .rightHalf: look[.cropLeft] = 0.25; look[.cropRight] = 0.25; look[.x] = 0.25
        default:
            look[.scale] = 0.32
            look[.x] = p == .topRight || p == .bottomRight ? 0.32 : -0.32; look[.y] = p == .topRight || p == .topLeft ? 0.31 : -0.31
        }
    }
}

extension SourceClip {
    /// Changes how words are spelled, keeping what was heard and when.
    public mutating func correct(_ r: Range<Int>, to text: String) {
        let new = text.split(separator: " ").map(String.init)
        guard !new.isEmpty, r.lowerBound >= 0, r.upperBound <= words.count, !r.isEmpty else { return }
        let old = Array(words[r]), heard = old.map { $0.heard ?? $0.text }
        if new.count == old.count { for (k, i) in r.enumerated() { words[i].text = new[k]; words[i].heard = heard[k] }; return }
        let a = old[0].start, b = old.last!.end, step = (b - a) / Double(new.count)
        words.replaceSubrange(r, with: new.enumerated().map { k, w in var x = Word(w, a + Double(k) * step, a + Double(k + 1) * step); x.speaker = old[0].speaker; x.heard = k < heard.count ? (k == new.count - 1 ? heard[k...].joined(separator: " ") : heard[k]) : ""; return x })
    }
}

extension Cut {
    /// Mixer channels this cut has.
    public func channels(_ p: Project) -> [String] {
        func has(_ i: Item) -> Bool { i.source.flatMap(p.clip)?.hasAudio == true }
        return ["voice"] + Set(items.filter { $0.isSound && has($0) }.map(\.lane)).sorted().map { "sound \($0)" } + Set(items.filter { !$0.isSound && has($0) }.map(\.lane)).sorted().map { "overlay \($0)" }
    }
    public mutating func cutWords(_ clip: UUID, _ words: Range<Int>, project: Project, reason: String = "You cut this") {
        guard let c = project.clip(clip), !words.isEmpty else { return }
        let rate = project.rate, span = CutBuilder.gap(words: words, clip: c, rate: rate)
        // A little wider than the words, for scraps of silence that go with them.
        let near = TimeSpan(max(0, span.start - 0.6), span.end + 0.6), had = held(clip, near)
        remove(source: clip, span: span, rate: rate); dropSlivers(project)
        func inside(_ r: Removal) -> Bool { r.source == clip && r.span.start >= span.start - 0.01 && r.span.end <= span.end + 0.01 }
        let under = removals.filter(inside); removals.removeAll(where: inside)
        var r = Removal(source: clip, span: span, kind: .manual, text: c.words[words].map(\.text).joined(separator: " "), reason: reason, approved: true)
        r.took = had.flatMap { missing(source: clip, span: $0) }.filter { $0.length > rate.frame * 0.5 }; r.under = under.isEmpty ? nil : under; removals.append(r)
    }
    /// The parts of a stretch of footage that are in the cut.
    private func held(_ clip: UUID, _ x: TimeSpan) -> [TimeSpan] { missing(source: clip, span: x).reduce([x]) { l, m in l.flatMap { Cut.subtract(m, from: $0) } } }
    /// Puts back something that was left out. A cut by hand comes back exactly as it was.
    public mutating func putBack(_ r: Removal, span: TimeSpan? = nil, rate: FrameRate) {
        let parts = r.took ?? []; for x in parts.isEmpty ? [span ?? r.span] : parts { restore(source: r.source, span: x, rate: rate) }
        removals.removeAll { $0.id == r.id }; removals += r.under ?? []
    }
    public mutating func putBackWords(_ clip: UUID, _ words: Range<Int>, project: Project) {
        guard let c = project.clip(clip), !words.isEmpty else { return }
        let rate = project.rate, span = CutBuilder.gap(words: words, clip: c, rate: rate)
        for r in removals.reversed() where r.source == clip && r.took?.isEmpty == false && r.span.overlap(span) > 0 {
            if r.span.start >= span.start - 0.01, r.span.end <= span.end + 0.01 { putBack(r, rate: rate); continue }
            for x in r.took! where x.overlap(span) > 0 { restore(source: clip, span: TimeSpan(max(x.start, span.start), min(x.end, span.end)), rate: rate) }
        }
        // Words that weren't cut by hand come with a breath either side, not the dead air around them.
        var i = words.lowerBound
        while i < words.upperBound {
            guard !covers(clip, c.words[i].span.mid) else { i += 1; continue }
            var j = i + 1; while j < words.upperBound, !covers(clip, c.words[j].span.mid) { j += 1 }
            let g = CutBuilder.gap(words: i..<j, clip: c, rate: rate), s = CutBuilder.snug(words: i..<j, clip: c, rate: rate)
            restore(source: clip, span: TimeSpan(s.start - g.start > 0.3 ? s.start : g.start, g.end - s.end > 0.3 ? s.end : g.end), rate: rate); i = j
        }
        removals.removeAll { $0.source == clip && $0.kind != .pause && $0.span.start >= span.start - 0.01 && $0.span.end <= span.end + 0.01 }
    }
}
