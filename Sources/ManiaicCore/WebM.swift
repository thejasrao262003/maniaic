import AVFoundation

/// Libraries that come with MANIAIC because macOS has nothing like them.
enum Bundled {
    /// Where one is: inside the app, or beside the code while it's being worked on.
    static func find(_ name: String, in folder: String) -> URL? {
        let exe = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
        var all = [exe.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Frameworks/" + name)]
        #if DEBUG
        all.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Vendor/\(folder)/" + name).standardizedFileURL)
        #endif
        if let r = exe.path.range(of: "/.build/") { all.append(URL(fileURLWithPath: String(exe.path[..<r.lowerBound])).appendingPathComponent("Vendor/\(folder)/" + name)) }
        return all.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// The library's functions.
struct WebMCalls: @unchecked Sendable {
    typealias Version = @convention(c) () -> Int32
    typealias Open = @convention(c) (Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32) -> OpaquePointer?
    typealias Close = @convention(c) (OpaquePointer?) -> Void
    typealias Plain = @convention(c) (OpaquePointer, UnsafePointer<UInt8>, Int32, UnsafePointer<UInt8>, Int32) -> Void
    typealias Clear = @convention(c) (OpaquePointer, OpaquePointer, UnsafePointer<UInt8>, Int32) -> Void
    typealias Encode = @convention(c) (OpaquePointer, Int64, Int32) -> Int32
    typealias Next = @convention(c) (OpaquePointer, UnsafeMutablePointer<UnsafePointer<UInt8>?>, UnsafeMutablePointer<Int>, UnsafeMutablePointer<Int64>, UnsafeMutablePointer<Int32>) -> Int32
    typealias Listen = @convention(c) (Int32, UnsafeMutablePointer<Int32>) -> OpaquePointer?
    typealias Sound = @convention(c) (OpaquePointer, UnsafePointer<Int16>, UnsafeMutablePointer<UInt8>, Int32) -> Int32
    static let shared = Result { try WebMCalls() }
    let listen: Listen, sound: Sound, hush: Close
    let open: Open, close: Close, plain: Plain, clear: Clear, encode: Encode, next: Next
    init() throws {
        guard let u = Bundled.find("libmaniaicwebm.dylib", in: "webm"), let h = dlopen(u.path, RTLD_NOW | RTLD_LOCAL) else { throw ManiaicError("The WebM library is missing from this copy of MANIAIC.") }
        let wrong = ManiaicError("The WebM library in this copy of MANIAIC is the wrong version.")
        func f<T>(_ n: String, _: T.Type) throws -> T { guard let p = dlsym(h, n) else { throw wrong }; return unsafeBitCast(p, to: T.self) }
        guard try f("mvp9_version", Version.self)() == 1 else { throw wrong }
        open = try f("mvp9_open", Open.self); close = try f("mvp9_close", Close.self); plain = try f("mvp9_nv12", Plain.self); clear = try f("mvp9_bgra", Clear.self); encode = try f("mvp9_encode", Encode.self); next = try f("mvp9_next", Next.self)
        listen = try f("mopus_open", Listen.self); sound = try f("mopus_encode", Sound.self); hush = try f("mopus_close", Close.self)
    }
}

/// Writes pictures as VP9, with Google's libvpx.
final class VP9 {
    struct Frame { var data: Data; var n: Int; var whole: Bool }
    private let c: WebMCalls, film: OpaquePointer

    /// `kbps` nil keeps an even quality, from 0 (best) to 63.
    init(_ size: CGSize, rate: FrameRate, kbps: Int?, quality: Int, speed: Int) throws {
        c = try WebMCalls.shared.get()
        guard let f = c.open(Int32(size.width), Int32(size.height), Int32(rate.num), Int32(rate.den), Int32(kbps.map { max(1, $0) } ?? 0), Int32(quality), Int32(speed), Int32(min(16, ProcessInfo.processInfo.activeProcessorCount))) else { throw ManiaicError("Couldn't start writing WebM at \(Int(size.width)) × \(Int(size.height)).") }
        film = f
    }
    deinit { c.close(film) }

    /// Takes in a picture. With `solid`, that film gets how see-through each point is.
    func put(_ b: CVPixelBuffer, solid: VP9? = nil) {
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        if let solid { c.clear(film, solid.film, CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self), Int32(CVPixelBufferGetBytesPerRow(b))) }
        else { c.plain(film, CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self), Int32(CVPixelBufferGetBytesPerRowOfPlane(b, 0)), CVPixelBufferGetBaseAddressOfPlane(b, 1)!.assumingMemoryBound(to: UInt8.self), Int32(CVPixelBufferGetBytesPerRowOfPlane(b, 1))) }
    }
    /// Writes the picture taken in last. Nil says there are no more. Finished frames come out some pictures later.
    func write(_ n: Int?, whole: Bool = false) throws -> [Frame] {
        var out: [Frame] = []
        while true {
            guard c.encode(film, Int64(n ?? -1), whole ? 1 : 0) == 0 else { throw ManiaicError("The WebM library couldn't write a picture.") }
            var p: UnsafePointer<UInt8>?, size = 0, at: Int64 = 0, key: Int32 = 0, some = false
            while c.next(film, &p, &size, &at, &key) == 1 { if let p { out.append(Frame(data: Data(bytes: p, count: size), n: Int(at), whole: key == 1)); some = true } }
            if n != nil || !some { return out }
        }
    }
}

/// Writes sound as Opus, with Xiph's libopus. macOS has an encoder too, but it's made for calls and takes the deep bass out of music.
final class OpusSound {
    static let step = 960, rate = 48000.0
    /// The silence it puts in front, in samples. Players skip it.
    let lead: Int
    private let c: WebMCalls, voice: OpaquePointer
    private var wait: [Int16] = [], room = [UInt8](repeating: 0, count: 4000)
    init(bits: Int) throws {
        c = try WebMCalls.shared.get(); var n: Int32 = 0
        guard let v = c.listen(Int32(bits), &n) else { throw ManiaicError("Couldn't start writing the sound.") }; voice = v; lead = Int(n)
    }
    deinit { c.hush(voice) }
    /// Left and right samples in turn. Returns the packets that are ready, 20 ms each. `last` empties it.
    func write(_ s: [Int16], last: Bool = false) throws -> [Data] {
        wait += s; let one = Self.step * 2
        if last { wait += [Int16](repeating: 0, count: lead * 2); wait += [Int16](repeating: 0, count: (one - wait.count % one) % one) }
        var out: [Data] = [], from = 0
        while from + one <= wait.count {
            let n = wait.withUnsafeBufferPointer { c.sound(voice, $0.baseAddress! + from, &room, Int32(room.count)) }
            guard n > 0 else { throw ManiaicError("The WebM library couldn't write the sound.") }; out.append(Data(room[0..<Int(n)])); from += one
        }
        wait.removeFirst(from); return out
    }
}

/// The WebM file itself: a header, then stretches of pictures and sound, then a list of places to jump to.
final class WebMFile {
    private let file: FileHandle, clear: Bool
    private var body = 0, info = 0, long = 0, tracks = 0, at = 0
    private var bits = Data(), start = 0, marks: [(Int, Int)] = []

    private static func id(_ v: UInt32) -> Data { var b = withUnsafeBytes(of: v.bigEndian, Array.init); while b.first == 0 { b.removeFirst() }; return Data(b) }
    private static func size(_ n: Int, wide: Bool = false) -> Data {
        var k = 1; if wide { k = 8 } else { while n >= (1 << (7 * k)) - 1 { k += 1 } }
        return Data((0..<k).map { i in UInt8(truncatingIfNeeded: n >> (8 * (k - 1 - i))) | (i == 0 ? UInt8(1 << (8 - k)) : 0) })
    }
    private static func number(_ n: Int) -> Data { var b = withUnsafeBytes(of: UInt64(n).bigEndian, Array.init); while b.count > 1, b.first == 0 { b.removeFirst() }; return Data(b) }
    private static func real(_ d: Double) -> Data { withUnsafeBytes(of: d.bitPattern.bigEndian) { Data($0) } }
    private static func part(_ i: UInt32, _ d: Data) -> Data { id(i) + size(d.count) + d }
    private static func part(_ i: UInt32, _ n: Int) -> Data { part(i, number(n)) }
    private static func part(_ i: UInt32, _ s: String) -> Data { part(i, Data(s.utf8)) }
    private static func part(_ i: UInt32, _ d: Double) -> Data { part(i, real(d)) }

    /// `lead` is the silence Opus puts in front, in samples. Nil when there's no sound.
    init(_ url: URL, size: CGSize, frame: Double, clear: Bool, lead: Int?) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw ManiaicError("Couldn't write the file.") }
        file = try FileHandle(forWritingTo: url); self.clear = clear
        try put(Self.part(0x1A45DFA3, Self.part(0x4286, 1) + Self.part(0x42F7, 1) + Self.part(0x42F2, 4) + Self.part(0x42F3, 8) + Self.part(0x4282, "webm") + Self.part(0x4287, 4) + Self.part(0x4285, 2)))
        try put(Self.id(0x18538067) + Data([0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])); body = at
        try put(Self.part(0xEC, Data(count: Self.room - 2)))   // room for the list of parts, filled in at the end
        info = at; let head = Self.part(0x2AD7B1, 1_000_000) + Self.part(0x4D80, "MANIAIC") + Self.part(0x5741, "MANIAIC"), top = Self.id(0x1549A966) + Self.size(head.count + 11)
        long = at + top.count + head.count + 3; try put(top + head + Self.part(0x4489, 0.0))
        tracks = at
        let colour = Self.part(0x55B0, Self.part(0x55B1, 1) + Self.part(0x55B9, 1) + Self.part(0x55BA, 1) + Self.part(0x55BB, 1))
        let video = Self.part(0xB0, Int(size.width)) + Self.part(0xBA, Int(size.height)) + (clear ? Self.part(0x53C0, 1) : Data()) + colour
        var all = Self.part(0xAE, Self.part(0xD7, 1) + Self.part(0x73C5, 1) + Self.part(0x9C, 0) + Self.part(0x83, 1) + Self.part(0x86, "V_VP9") + Self.part(0x23E383, Int((frame * 1e9).rounded())) + (clear ? Self.part(0x55EE, 1) : Data()) + Self.part(0xE0, video))
        if let lead {
            let own = Data("OpusHead".utf8) + Data([1, 2, UInt8(lead & 255), UInt8(lead >> 8), 0x80, 0xBB, 0, 0, 0, 0, 0])
            all += Self.part(0xAE, Self.part(0xD7, 2) + Self.part(0x73C5, 2) + Self.part(0x9C, 0) + Self.part(0x83, 2) + Self.part(0x86, "A_OPUS") + Self.part(0x63A2, own) + Self.part(0x56AA, Int(Double(lead) / 48000 * 1e9)) + Self.part(0x56BB, 80_000_000) + Self.part(0xE1, Self.part(0xB5, 48000.0) + Self.part(0x9F, 2)))
        }
        try put(Self.part(0x1654AE6B, all))
    }
    private static let room = 96
    private func put(_ d: Data) throws { try file.write(contentsOf: d); at += d.count }

    /// Milliseconds from the start. They have to come in order.
    func picture(_ d: Data, solid: Data?, at ms: Int, after: Int?) throws {
        if after == nil { try flush(); start = ms; marks.append((ms, at - body)) }
        let lead = block(1, ms, after == nil && solid == nil ? 0x80 : 0)
        guard let solid else { bits += Self.part(0xA3, lead + d); return }
        let extra = Self.part(0x75A1, Self.part(0xA6, Self.part(0xEE, 1) + Self.part(0xA5, solid)))
        // How far back the picture before it is, as a negative number.
        let back = after.map { Self.part(0xFB, withUnsafeBytes(of: Int16(clamping: $0 - ms).bigEndian) { Data($0) }) } ?? Data()
        bits += Self.part(0xA0, Self.part(0xA1, lead + d) + back + extra)
    }
    func sound(_ d: Data, at ms: Int) throws { bits += Self.part(0xA3, block(2, ms, 0x80) + d) }
    private func block(_ track: UInt8, _ ms: Int, _ flags: UInt8) -> Data { Data([0x80 | track]) + withUnsafeBytes(of: Int16(clamping: ms - start).bigEndian) { Data($0) } + Data([flags]) }
    private func flush() throws { guard !bits.isEmpty else { return }; try put(Self.part(0x1F43B675, Self.part(0xE7, start) + bits)); bits = Data() }

    func finish(_ seconds: Double) throws {
        try flush(); let cues = at
        try put(Self.part(0x1C53BB6B, marks.reduce(into: Data()) { $0 += Self.part(0xBB, Self.part(0xB3, $1.0) + Self.part(0xB7, Self.part(0xF7, 1) + Self.part(0xF1, $1.1))) }))
        func seek(_ i: UInt32, _ p: Int) -> Data { Self.part(0x4DBB, Self.part(0x53AB, Self.id(i)) + Self.part(0x53AC, p - body)) }
        var list = Self.part(0x114D9B74, seek(0x1549A966, info) + seek(0x1654AE6B, tracks) + seek(0x1C53BB6B, cues)); list += Self.part(0xEC, Data(count: Self.room - list.count - 2))
        try file.seek(toOffset: UInt64(body - 8)); try file.write(contentsOf: Self.size(at - body, wide: true) + list)
        try file.seek(toOffset: UInt64(long)); try file.write(contentsOf: Self.real(seconds * 1000)); try file.close()
    }
}

extension Exporter {
    /// `picture` in bits a second. Nil keeps an even quality.
    static func webm(_ p: Playable, part: CMTimeRange, clear: Bool, picture: Int?, sound: Int, to url: URL, quality: Int = 30, speed: Int = 4, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let vc = p.videoComposition else { throw ManiaicError("This cut has no picture.") }
        let frame = vc.frameDuration.seconds, rate = FrameRate(approx: 1 / frame), whole = max(1, Int((4 / frame).rounded())), length = part.duration.seconds
        func reader(_ o: AVAssetReaderOutput) throws -> AVAssetReader { let r = try AVAssetReader(asset: p.composition); r.timeRange = part; o.alwaysCopiesSampleData = false; r.add(o); guard r.startReading() else { throw r.error ?? ManiaicError("Couldn't read the cut.") }; return r }
        let film = AVAssetReaderVideoCompositionOutput(videoTracks: try await p.composition.loadTracks(withMediaType: .video), videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: clear ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]); film.videoComposition = vc
        let seen = try reader(film); defer { seen.cancelReading() }
        let tracks = try await p.composition.loadTracks(withMediaType: .audio)
        var heard: (AVAssetReader, AVAssetReaderOutput, OpusSound)?
        if !tracks.isEmpty, sound > 0 { let o = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: Analysis.pcm(OpusSound.rate, 2)); o.audioMix = p.audioMix; o.audioTimePitchAlgorithm = .spectral; heard = (try reader(o), o, try OpusSound(bits: sound)) }
        defer { heard?.0.cancelReading() }

        nonisolated(unsafe) let colour = try VP9(vc.renderSize, rate: rate, kbps: picture.map { $0 / 1000 * (clear ? 4 : 5) / 5 }, quality: quality, speed: speed)
        // Edges show every mistake in how solid they are, so that film gets better quality. It's mostly flat, so it stays small.
        nonisolated(unsafe) let solid = clear ? try VP9(vc.renderSize, rate: rate, kbps: picture.map { $0 / 5000 }, quality: max(4, quality / 3), speed: speed) : nil
        let file = try WebMFile(url, size: vc.renderSize, frame: frame, clear: clear, lead: heard?.2.lead)
        var pictures: [VP9.Frame] = [], solids: [VP9.Frame] = [], packets: [Data] = [], sent = 0, before: Int?, quiet = heard == nil
        func ms(_ n: Int) -> Int { Int((Double(n) * frame * 1000).rounded()) }
        /// Writes what's ready, in order of time.
        func pass(_ last: Bool) throws {
            var i = 0, k = 0
            while true {
                let v = i < pictures.count && (solid == nil || i < solids.count) ? ms(pictures[i].n) : nil, a = k < packets.count ? sent * 20 : nil
                if let v, a.map({ v <= $0 }) ?? (quiet || last) {
                    if solid != nil, solids[i].n != pictures[i].n || solids[i].whole != pictures[i].whole { throw ManiaicError("The see-through part of the picture fell out of step.") }
                    try file.picture(pictures[i].data, solid: solid == nil ? nil : solids[i].data, at: v, after: pictures[i].whole ? nil : before); before = v; i += 1
                } else if a != nil, v != nil || last { try file.sound(packets[k], at: sent * 20); sent += 1; k += 1 }
                else { break }
            }
            pictures.removeFirst(i); if solid != nil { solids.removeFirst(i) }; packets.removeFirst(k)
        }
        func encode(_ n: Int?, _ key: Bool) throws {
            nonisolated(unsafe) var out: [Result<[VP9.Frame], Error>] = [.success([]), .success([])]
            if let solid { out.withUnsafeMutableBufferPointer { b in nonisolated(unsafe) let b = b; DispatchQueue.concurrentPerform(iterations: 2) { i in b[i] = Result { try (i == 0 ? colour : solid).write(n, whole: key) } } } }
            else { out[0] = Result { try colour.write(n, whole: key) } }
            pictures += try out[0].get(); solids += try out[1].get()
        }
        var count = 0
        while let b = film.copyNextSampleBuffer() {
            try Task.checkCancellation(); guard let px = CMSampleBufferGetImageBuffer(b) else { continue }
            let t = (CMSampleBufferGetPresentationTimeStamp(b) - part.start).seconds, n = max(count, Int((t / frame).rounded()))
            colour.put(px, solid: solid); try encode(n, n % whole == 0 || count == 0); count = n + 1
            // Sound is read as far as the picture has got.
            if let (r, o, opus) = heard { while !quiet, Double(sent + packets.count) * 0.02 < t + 0.5 { if let s = o.copyNextSampleBuffer() { packets += try opus.write(Analysis.int16(s)) } else { guard r.status == .completed else { throw r.error ?? ManiaicError("Couldn't read the sound.") }; packets += try opus.write([], last: true); quiet = true } } }
            try pass(false); progress(min(1, t / length))
        }
        try Task.checkCancellation(); guard seen.status == .completed, count > 0 else { throw seen.error ?? ManiaicError("The export stopped early.") }
        try encode(nil, false); try pass(true); try file.finish(length)
    }
}
