import AVFoundation
import CryptoKit
import Foundation
import Speech

/// Which engine writes down speech.
public enum SpeechChoice: String, Codable, CaseIterable, Sendable {
    case best, apple, tiny
    public var title: String { switch self { case .best: "Best for each language"; case .apple: "Apple's, where it can"; case .tiny: "TinyASR, where it can" } }
}

/// TinyASR, an open-source speech recogniser that runs on this Mac. Apache 2.0, github.com/dkaraush/tinyasr.
/// Apple's recogniser is the first choice: it's a little better in the big languages, and it hears "um", which the cuts need. This one takes the languages Apple does poorly or not at all.
/// A language's model is fetched from its makers' page the first time it's needed, and nothing is ever sent.
public enum TinySpeech {
    struct Part { let name: String, size: Int, sha: String }
    private static let page = "https://huggingface.co/TelegramMessenger/TinyASR/resolve/0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239/models/"
    static let vad = Part(name: "silero_vad.onnx", size: 1936861, sha: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13")
    /// File, size and checksum as fetched, and the languages it has.
    static let models: [(name: String, size: Int, sha: String, codes: [String])] = [
        ("am", 36730123, "51a75b6df8bdc1b1d220015c5a9849499dfe63b8e1c59b7e9d4fa5777f6bb827", ["am"]),
        ("ar", 31288180, "ab77dcb6a17fd2b4b0d0ecf1534f6b1147ab28dbabcd6e5a4c4340bdd5eeb4e3", ["ar", "ar-EG", "ar-IQ", "ar-MA", "ar-DZ", "ar-TN", "ar-LY", "ar-SD", "ar-YE", "ar-MR"]),
        ("be", 36771925, "550c75a2e67f7d9a8f9a294a30d174ea3d4e6823035ce7905581f034c406f744", ["be"]),
        ("bg-sr-hr-bs-sl-mk", 36792910, "5a0818f88129b4ca15a6e5684901329a056661d9b8b8025d69ac8bb242d9d189", ["bg", "sr", "sr_latn", "hr", "bs", "sl", "mk"]),
        ("bn", 35834382, "acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791", ["bn"]),
        ("el", 35845004, "d3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361", ["el"]),
        ("en-es-it-pt", 32201841, "7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20", ["en", "es", "it", "pt"]),
        ("en-km", 30127841, "3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590", ["km"]),
        ("en-ru-uk", 33400935, "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53", ["ru", "uk"]),
        ("fa", 35815690, "88dce8f9af55e337f325834222808017fe5764a35e5a8ac52375b4779808e71f", ["fa"]),
        ("fr-de", 32274593, "bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226", ["fr", "de"]),
        ("gu-bn-pa-si-or-as", 38290793, "5199fb8981ed019731d7baa1b078043607814b9c10ee76f0ef741a4583d9c83d", ["gu", "pa", "si", "or", "as"]),
        ("he", 37799563, "dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365", ["he"]),
        ("hi-mr-ur", 31845582, "e3e961db0dfb0fc7508b70015280a1e7aae97d5a458840ca08b7d475e59a94ed", ["hi", "mr", "ur"]),
        ("hu-fi-et", 37774766, "1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353", ["hu", "fi", "et"]),
        ("id-ms", 31307736, "5f4dc3a9a59b4ffbac3dfcef3cbd487c1859cb3967f38c1400e7a85230ae7eac", ["id", "ms"]),
        ("ja", 38764152, "a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7", ["ja"]),
        ("ka-hy", 36813389, "28977ea8f4dae34968e1bc8f717dc8c34773fdbad97e5991c4fa369e22e5d73b", ["ka", "hy"]),
        ("kk-ky", 37766858, "9af0bc3bb49824d7c5e02a9f81118b19d5d8984af75479a8ab18e8e0ccc7bd12", ["kk", "ky"]),
        ("ko", 37771646, "90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0", ["ko"]),
        ("ku", 36787158, "142e1985f19571e75761fecd7d40d27d67f6c21090e4245cdebbb28205b08ae8", ["ku-Kurmanji", "ku-Sorani"]),
        ("lt-lv", 36807639, "908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991", ["lt", "lv"]),
        ("mn", 36715471, "4ad0c074a4996f2e7de27a96504b5967fb53dc218b1c701c7c7b34d87f50f295", ["mn"]),
        ("my", 35838550, "d0deec7b8c745e5f66424c3b98e745d300b0c5f881372a040216dfcbdffda7ce", ["my"]),
        ("nl-sv-no-da-is-af", 38278216, "f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234", ["nl", "sv", "no", "no-Nynorsk", "da", "is", "af"]),
        ("pl-cs-sk", 31813763, "66ecf9a7b787e9dc77e8b1eb56357e38f309101ea8c531825b34961f8da891fd", ["pl", "cs", "sk"]),
        ("ro-sq", 36809390, "3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91", ["ro", "sq"]),
        ("ta-te-kn-ml", 38749394, "650a602c38c3472f0edc7aed79419fa059dc1b8887dc2e49e2333503add04853", ["ta", "te", "kn", "ml"]),
        ("tg", 36742394, "362f72d70df36b7c7dfeb78b440165d2c3035468dcb39eed0997aa371ebe2f69", ["tg"]),
        ("th-lo", 36804870, "0293cfe94a3a344c308365e348570427d6436f7bcc737da961d69eedc4c2b7d8", ["th", "lo"]),
        ("tk", 36778359, "17c8a03f92f6a80f3d20536fea81b685b8fe801f7b2226c767cf0f27fb27c967", ["tk"]),
        ("tr-az", 31313496, "8c24de3262e4615cb0734a32be7ebf9e48eaddf60d9a9bfd4f95d16bb0691a78", ["tr", "az"]),
        ("tt-ba", 37754681, "3417ec872ce7cd9fff0935534a01d788d05b66d5c3e1b6c84f2b46d020442052", ["tt", "ba"]),
        ("uz", 34192838, "28593eb4d94907077162a508c3953913e25ee1ae7e1c49888812e86e4a955546", ["uz-Latn", "uz-Cyrl"]),
        ("vi", 36794068, "57435cb0ccc03aabd571b15fe550dcb5474f7abc75d4e7f541aaa7d5cf6d25fe", ["vi"]),
        ("yue", 39728127, "8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e", ["yue"]),
        ("zh", 37248428, "533cd1ccf30fc6f4e0308dfa81f80f0323bacc51a927c1850a24e7a8e176bb59", ["zh-Hans", "zh-Hant"]),
    ]
    /// Languages Apple writes down too, but with two to four times as many wrong words.
    static let better: Set<String> = ["hi", "mr", "ur", "bn", "gu", "pa", "or", "ta", "te", "kn", "ml"]

    public struct Language: Hashable, Sendable { let model: Int, code: String }
    /// The model's own name for a language, such as "hi" for "hi_IN" or "uz-Cyrl" for "uz_Cyrl_UZ".
    public static func language(_ l: Locale) -> Language? {
        guard var c = l.language.languageCode?.identifier else { return nil }
        let script = l.language.script?.identifier, area = l.region?.identifier
        switch c {
        case "nb": c = "no"
        case "nn": c = "no-Nynorsk"
        case "ckb": c = "ku-Sorani"
        case "ku": c = script == "Arab" ? "ku-Sorani" : "ku-Kurmanji"
        case "sr" where l.identifier.contains("Latn"): c = "sr_latn"
        case "zh": c = script == "Hant" ? "zh-Hant" : "zh-Hans"
        case "uz": c = script == "Cyrl" ? "uz-Cyrl" : "uz-Latn"
        default: break
        }
        func find(_ c: String) -> Language? { models.firstIndex { $0.codes.contains(c) }.map { Language(model: $0, code: c) } }
        return area.flatMap { find("\(c)-\($0)") } ?? find(c)
    }
    /// Languages only this engine has, as the app names them.
    static func extra(besides apple: [String]) -> [String] {
        let have = Set(apple.compactMap { Locale(identifier: $0).language.languageCode?.identifier })
        let named = ["no": "nb", "no-Nynorsk": "nn", "ku-Kurmanji": "ku", "ku-Sorani": "ckb", "sr_latn": "sr_Latn", "uz-Latn": "uz", "uz-Cyrl": "uz_Cyrl"]
        return models.flatMap(\.codes).map { named[$0] ?? $0.replacingOccurrences(of: "-", with: "_") }.filter { !have.contains(Locale(identifier: $0).language.languageCode?.identifier ?? "") }
    }

    /// Whether this engine should write down a language.
    public static func takes(_ l: Locale, apple: Bool, _ choice: SpeechChoice) -> Bool {
        guard available, language(l) != nil else { return false }
        guard apple else { return true }
        switch choice { case .apple: return false; case .tiny: return true; case .best: return better.contains(l.language.languageCode?.identifier ?? "") }
    }
    /// What the person chose in Settings.
    public static var chosen: SpeechChoice { Preferences.load(Library.support.appendingPathComponent("preferences.json")).speech ?? .best }
    public static func takes(_ l: Locale) async -> Bool { takes(l, apple: await SpeechTranscriber.supportedLocale(equivalentTo: l) != nil, chosen) }

    /// What to tell someone who picks a language this engine will write down. Nil when Apple's does it.
    public static func note(_ id: String) async -> String? {
        let l = Locale(identifier: id); guard await takes(l), let x = language(l) else { return nil }
        let mb = megabytes(x); return "Written down by TinyASR on this Mac." + (mb > 0 ? " The first time, it downloads \(mb) MB. Your sound isn't sent anywhere." : " Your sound isn't sent anywhere.")
    }

    // MARK: Models

    static var folder: URL { Library.support.appendingPathComponent("Models/TinyASR") }
    static func file(_ m: Int) -> URL { folder.appendingPathComponent(models[m].name + ".tzf") }
    static var vadFile: URL { folder.appendingPathComponent(vad.name) }
    public static func ready(_ l: Language) -> Bool { [file(l.model), vadFile].allSatisfy { FileManager.default.fileExists(atPath: $0.path) } }
    /// Megabytes to fetch before this language can be written down.
    public static func megabytes(_ l: Language) -> Int { ready(l) ? 0 : ((FileManager.default.fileExists(atPath: file(l.model).path) ? 0 : models[l.model].size) + (FileManager.default.fileExists(atPath: vadFile.path) ? 0 : vad.size) + 500_000) / 1_000_000 }

    public static func fetch(_ l: Language, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true); let m = models[l.model]
        let parts = [(vad, vadFile), (Part(name: m.name + ".tzf", size: m.size, sha: m.sha), file(l.model))].filter { !FileManager.default.fileExists(atPath: $0.1.path) }
        let all = Double(parts.map(\.0.size).reduce(0, +)); var had = 0.0
        for (p, to) in parts {
            let base = had; had += Double(p.size)
            let tmp: URL, r: URLResponse
            do { (tmp, r) = try await URLSession.shared.download(from: URL(string: page + p.name + ".gz")!, delegate: Download { progress?((base + $0 * Double(p.size)) / all) }) }
            catch where !(error is CancellationError) && !Task.isCancelled { throw ManiaicError("The speech model for \(Languages.name(l.code)) couldn't be downloaded. Connect to the internet and add the recording again. It's only needed once.") }
            defer { try? FileManager.default.removeItem(at: tmp) }
            guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw ManiaicError("The speech model for \(Languages.name(l.code)) couldn't be downloaded. Try again later.") }
            let packed = try Data(contentsOf: tmp, options: .mappedIfSafe)
            guard SHA256.hash(data: packed).map({ String(format: "%02x", $0) }).joined() == p.sha else { throw ManiaicError("The speech model that arrived isn't the one MANIAIC expects, so it wasn't kept.") }
            try unpack(packed).write(to: to, options: .atomic)
        }
    }
    /// Opens a .gz file: a short header, the packed data and eight bytes at the end.
    static func unpack(_ d: Data) throws -> Data {
        let bad = ManiaicError("The speech model couldn't be unpacked."), b = [UInt8](d.prefix(4096)); guard d.count > 18, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { throw bad }
        var at = 10; let flags = b[3]
        if flags & 4 != 0 { at += 2 + Int(b[10]) + Int(b[11]) << 8 }
        for f: UInt8 in [8, 16] where flags & f != 0 { while at < b.count, b[at] != 0 { at += 1 }; at += 1 }
        if flags & 2 != 0 { at += 2 }
        guard at < b.count, at < d.count - 8 else { throw bad }
        let out = try (Data(d.dropFirst(at).dropLast(8)) as NSData).decompressed(using: .zlib) as Data, end = [UInt8](d.suffix(4))
        guard out.count == Int(end[0]) | Int(end[1]) << 8 | Int(end[2]) << 16 | Int(end[3]) << 24 else { throw bad }
        return out
    }

    // MARK: Listening

    /// Writes down a mono 16 kHz file.
    static func transcribe(_ audio: URL, _ l: Language, progress: (@Sendable (Double) -> Void)? = nil) async throws -> [Word] {
        try await Ear.shared.hear(audio, l, progress: progress)
    }
    /// It marks the moment each word is recognised, which starts a touch late and ends early. This gives words their full length without letting them overlap.
    static func spread(_ w: [Word]) -> [Word] {
        var o = w
        for i in o.indices { o[i].start = max(i > 0 ? o[i - 1].end : 0, w[i].start - 0.03); let next = i + 1 < w.count ? max(o[i].start, w[i + 1].start - 0.03) : .infinity; o[i].end = min(next, max(w[i].end + 0.09, o[i].start + 0.12)) }
        return o
    }

    /// Where the library is: inside the app, or beside the code while it's being worked on.
    static let library: URL? = {
        let exe = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath(), name = "libtinyasr.dylib"
        var all = [exe.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Frameworks/" + name)]
        #if DEBUG
        all.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Vendor/tinyasr/" + name).standardizedFileURL)
        #endif
        if let r = exe.path.range(of: "/.build/") { all.append(URL(fileURLWithPath: String(exe.path[..<r.lowerBound])).appendingPathComponent("Vendor/tinyasr/" + name)) }
        return all.first { FileManager.default.fileExists(atPath: $0.path) }
    }()
    public static var available: Bool { library != nil }
}

private final class Download: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let f: @Sendable (Double) -> Void; private var look: NSKeyValueObservation?
    init(_ f: @escaping @Sendable (Double) -> Void) { self.f = f }
    func urlSession(_ s: URLSession, didCreateTask t: URLSessionTask) { look = t.progress.observe(\.fractionCompleted) { [f] p, _ in f(p.fractionCompleted) } }
}

/// The library's functions, and the model used last, so many recordings in one language load it once.
private actor Ear {
    static let shared = Ear()
    private struct Calls {
        typealias Load = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafeMutablePointer<CChar>, Int) -> OpaquePointer?
        typealias Free = @convention(c) (OpaquePointer?) -> Void
        typealias Threads = @convention(c) (OpaquePointer?, UInt32) -> Void
        typealias New = @convention(c) (OpaquePointer?, UnsafePointer<CChar>, UInt32, UnsafeMutablePointer<CChar>, Int) -> OpaquePointer?
        typealias Push = @convention(c) (OpaquePointer?, UnsafePointer<Float>, Int) -> Void
        typealias Next = @convention(c) (OpaquePointer?) -> UnsafePointer<CChar>?
        typealias Version = @convention(c) () -> UInt32
        let load: Load, free: Free, threads: Threads, new: New, push: Push, finish: Free, next: Next, done: Free
        init() throws {
            guard let u = TinySpeech.library, let h = dlopen(u.path, RTLD_NOW | RTLD_LOCAL) else { throw ManiaicError("The TinyASR library is missing from this copy of MANIAIC.") }
            func f<T>(_ n: String, _: T.Type) throws -> T { guard let p = dlsym(h, "tinyasr_" + n) else { throw ManiaicError("The TinyASR library in this copy of MANIAIC is the wrong version.") }; return unsafeBitCast(p, to: T.self) }
            guard try f("version", Version.self)() == 10 else { throw ManiaicError("The TinyASR library in this copy of MANIAIC is the wrong version.") }
            load = try f("load_file", Load.self); free = try f("free", Free.self); threads = try f("set_threads", Threads.self); new = try f("file_new", New.self)
            push = try f("file_push", Push.self); finish = try f("file_finish", Free.self); next = try f("file_next", Next.self); done = try f("file_free", Free.self)
        }
    }
    private struct Piece: Decodable { let text: String, start: Double, end: Double }
    private var calls: Calls?, model: (OpaquePointer, Int)?

    func hear(_ audio: URL, _ l: TinySpeech.Language, progress: (@Sendable (Double) -> Void)?) throws -> [Word] {
        let c = try calls ?? Calls(); calls = c; var why = [CChar](repeating: 0, count: 512)
        if model?.1 != l.model {
            if let m = model { c.free(m.0); model = nil }
            guard let m = c.load(TinySpeech.file(l.model).path, TinySpeech.vadFile.path, &why, why.count) else {
                // A damaged file would fail every time, so let it be fetched again.
                try? FileManager.default.removeItem(at: TinySpeech.file(l.model)); throw ManiaicError("The speech model couldn't be opened (\(String(cString: why))). Add the recording again to fetch a new copy.")
            }
            var n: Int32 = 0, size = MemoryLayout<Int32>.size; sysctlbyname("hw.perflevel0.physicalcpu", &n, &size, nil, 0); c.threads(m, UInt32(min(4, max(1, n)))); model = (m, l.model)
        }
        guard let t = c.new(model!.0, l.code, 0, &why, why.count) else { throw ManiaicError("This speech model can't be used: \(String(cString: why)).") }
        defer { c.done(t) }
        let file = try AVAudioFile(forReading: audio, commonFormat: .pcmFormatFloat32, interleaved: false), step: AVAudioFrameCount = 16000 * 5
        guard file.processingFormat.sampleRate == 16000, file.processingFormat.channelCount == 1, let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: step) else { throw ManiaicError("Could not read the sound.") }
        // Speech that starts at once would lose its first word, so some silence goes in front.
        let lead = 0.6, quiet = [Float](repeating: 0, count: Int(16000 * lead)); c.push(t, quiet, quiet.count)
        var words: [Word] = []
        func take() throws {
            while let s = c.next(t) {
                for p in try JSONDecoder().decode([Piece].self, from: Data(String(cString: s).utf8)) {
                    let x = p.text.trimmingCharacters(in: .whitespacesAndNewlines); if x.isEmpty { continue }
                    if !x.contains(where: { $0.isLetter || $0.isNumber }), !words.isEmpty { words[words.count - 1].text += x } else { words.append(Word(x, max(0, p.start - lead), max(0, p.end - lead))) }
                }
            }
        }
        while file.framePosition < file.length {
            try Task.checkCancellation(); try file.read(into: b, frameCount: step); guard b.frameLength > 0 else { break }
            c.push(t, b.floatChannelData![0], Int(b.frameLength)); try take(); progress?(Double(file.framePosition) / Double(max(1, file.length)))
        }
        c.finish(t); try take(); return TinySpeech.spread(words)
    }
}
