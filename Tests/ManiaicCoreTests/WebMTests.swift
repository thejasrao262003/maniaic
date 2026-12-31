import AVFoundation
import Testing
import VideoToolbox
@testable import ManiaicCore

struct WebMTests {
    /// One piece of the file: its name, where it starts, and what's inside.
    struct Piece { var id: Int, at: Int, data: Data }
    static func pieces(_ d: Data, from base: Int = 0) throws -> [Piece] {
        let b = [UInt8](d); var i = 0, out: [Piece] = []
        while i < b.count {
            let at = i; try #require(b[i] != 0); let n = b[i].leadingZeroBitCount + 1; try #require(i + n < b.count); let id = b[i..<i + n].reduce(0) { $0 << 8 | Int($1) }; i += n
            try #require(b[i] != 0); let k = b[i].leadingZeroBitCount + 1; try #require(i + k <= b.count); let size = b[i..<i + k].reduce(0) { $0 << 8 | Int($1) } & ((1 << (7 * k)) - 1); i += k
            try #require(i + size <= b.count, "\(String(id, radix: 16)) runs past the end"); out.append(Piece(id: id, at: base + at, data: Data(b[i..<i + size]))); i += size
        }
        return out
    }
    static func number(_ d: Data) -> Int { d.reduce(0) { $0 << 8 | Int($1) } }
    struct Block { var track: Int, ms: Int, whole: Bool, data: Data, solid: Data? }
    struct Film { var seconds: Double, blocks: [Block], tracks: [[Piece]], jumps: [(ms: Int, at: Int)], clusters: [Int] }
    /// Reads a WebM file the way a browser would, and checks its lists point at the right places.
    static func read(_ u: URL) throws -> Film {
        let all = try pieces(try Data(contentsOf: u)); #expect(all.map(\.id) == [0x1A45DFA3, 0x18538067]); #expect(try pieces(all[0].data).first { $0.id == 0x4282 }?.data == Data("webm".utf8))
        let top = try pieces(all[1].data); var blocks: [Block] = []
        for c in top where c.id == 0x1F43B675 {
            let inside = try pieces(c.data), start = number(inside[0].data); #expect(inside[0].id == 0xE7)
            for p in inside.dropFirst() {
                let g = p.id == 0xA0 ? try pieces(p.data) : [], b = [UInt8](p.id == 0xA0 ? g[0].data : p.data), extra = try g.first { $0.id == 0x75A1 }.map { try pieces(try pieces($0.data)[0].data).last!.data }
                blocks.append(Block(track: Int(b[0] & 127), ms: start + Int(Int16(bitPattern: UInt16(b[1]) << 8 | UInt16(b[2]))), whole: p.id == 0xA0 ? !g.contains { $0.id == 0xFB } : b[3] & 0x80 != 0, data: Data(b[4...]), solid: extra))
            }
        }
        for s in try pieces(top[0].data) where s.id == 0x4DBB { let x = try pieces(s.data), at = number(x[1].data); #expect(top.contains { $0.at == at && $0.id == number(x[0].data) }, "the list of parts") }
        let info = try pieces(try #require(top.first { $0.id == 0x1549A966 }).data), long = Double(bitPattern: UInt64(number(try #require(info.first { $0.id == 0x4489 }).data)))
        let jumps = try pieces(try #require(top.first { $0.id == 0x1C53BB6B }).data).map { c in let x = try pieces(c.data); return (number(x[0].data), number(try pieces(x[1].data)[1].data)) }
        return Film(seconds: long / 1000, blocks: blocks, tracks: try pieces(try #require(top.first { $0.id == 0x1654AE6B }).data).map { try pieces($0.data) }, jumps: jumps, clusters: top.filter { $0.id == 0x1F43B675 }.map(\.at))
    }
    /// macOS can read VP9, only not write it. The brightness and colours at a point, from 0 to 1 across and down, once `n` pictures are read.
    static func look(_ frames: [Data], _ w: Int, _ h: Int, _ points: [(Double, Double)]) throws -> [[Int]] {
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
        var made: CMVideoFormatDescription?; CMVideoFormatDescriptionCreate(allocator: nil, codecType: kCMVideoCodecType_VP9, width: Int32(w), height: Int32(h), extensions: [kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: ["vpcC": Data([1, 0, 0, 0, 0, 40, 0x82, 1, 1, 1, 0, 0])]] as CFDictionary, formatDescriptionOut: &made); let kind = try #require(made)
        var s: VTDecompressionSession?; try #require(VTDecompressionSessionCreate(allocator: nil, formatDescription: kind, decoderSpecification: nil, imageBufferAttributes: [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange] as CFDictionary, outputCallback: nil, decompressionSessionOut: &s) == 0)
        var out: [[Int]] = []
        for f in frames {
            var b: CMBlockBuffer?, sample: CMSampleBuffer?, size = f.count; CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &b)
            _ = f.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: b!, offsetIntoDestination: 0, dataLength: size) }; CMSampleBufferCreateReady(allocator: nil, dataBuffer: b, formatDescription: kind, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
            VTDecompressionSessionDecodeFrame(s!, sampleBuffer: sample!, flags: [], infoFlagsOut: nil) { st, _, i, _, _ in
                guard st == 0, let i else { return }; CVPixelBufferLockBaseAddress(i, .readOnly); defer { CVPixelBufferUnlockBaseAddress(i, .readOnly) }
                let y = CVPixelBufferGetBaseAddressOfPlane(i, 0)!.assumingMemoryBound(to: UInt8.self), c = CVPixelBufferGetBaseAddressOfPlane(i, 1)!.assumingMemoryBound(to: UInt8.self), ys = CVPixelBufferGetBytesPerRowOfPlane(i, 0), cs = CVPixelBufferGetBytesPerRowOfPlane(i, 1)
                out = points.map { p in let x = Int(p.0 * Double(w)), r = Int(p.1 * Double(h)); return [Int(y[r * ys + x]), Int(c[r / 2 * cs + x / 2 * 2]), Int(c[r / 2 * cs + x / 2 * 2 + 1])] }
            }
        }
        VTDecompressionSessionWaitForAsynchronousFrames(s!); return out
    }
    private func close(_ a: [Int], _ b: [Int], _ by: Int = 5) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= by } }

    /// Grey footage with sound and a red square in the middle.
    private func scene(_ d: URL) throws -> (Project, Cut) {
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/open-gop.mov"), c = SourceClip(path: u.path, name: "open-gop.mov", duration: 4, width: 320, height: 180, hasAudio: false)
        // Silence, then a loud tone from 1 second on.
        let w = d.appendingPathComponent("tone.wav"), f = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!, b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 192_000)!; b.frameLength = 192_000
        for k in 0..<2 { for i in 0..<192_000 { b.floatChannelData![k][i] = i < 48000 ? 0 : 0.5 * sin(Float(i) * 2 * .pi * 440 / 48000) } }; try { try AVAudioFile(forWriting: w, settings: f.settings).write(from: b) }()
        let s = SourceClip(path: w.path, name: "tone.wav", duration: 4, width: 0, height: 0, hasVideo: false)
        var cut = Cut(kind: .story, segments: [Segment(source: c.id, start: 0, end: 4)]); var g = Graphic(.square); g.colours = ["#FF0000"]; var i = Item.graphic(g, at: 0, seconds: 4); i.look[.x] = 0; i.look[.y] = 0; cut.place(i)
        cut.place(Item(kind: .audio, source: s.id, start: 0, at: 0, length: 4)); return (Project(clips: [c, s], cuts: [cut]), cut)
    }

    @Test func ordinaryWebM() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("webm-\(UUID())"); defer { try? FileManager.default.removeItem(at: d) }; let (p, cut) = try scene(d), u = d.appendingPathComponent("a.webm")
        try await Exporter.movie(cut, project: p, cache: MediaCache(), to: u, preset: .webm, options: .init(range: TimeSpan(0.5, 3.5))); let f = try Self.read(u), pics = f.blocks.filter { $0.track == 1 }, sound = f.blocks.filter { $0.track == 2 }
        #expect(abs(f.seconds - 3) < 0.001 && f.tracks.count == 2 && pics.count == 90 && pics.map(\.ms) == (0..<90).map { Int((Double($0) * 1000 / 30).rounded()) }, "\(f.seconds) s, \(pics.count) pictures")
        #expect(pics[0].whole && pics.allSatisfy { $0.solid == nil } && f.jumps.map(\.at) == f.clusters && f.jumps[0].ms == 0); #expect(zip(f.blocks, f.blocks.dropFirst()).allSatisfy { $0.ms <= $1.ms }, "everything is in order of time")
        #expect(sound.map(\.ms) == (0..<sound.count).map { $0 * 20 } && abs(sound.count - 150) <= 2, "\(sound.count) packets"); #expect(sound[5].data.count * 3 < sound[100].data.count, "quiet, then a tone: \(sound[5].data.count) and \(sound[100].data.count) bytes")
        let px = try Self.look(pics.prefix(60).map(\.data), 320, 180, [(0.5, 0.5)]); #expect(close(px[0], [63, 102, 240], 6), "red is \(px[0])")
    }
    @Test func seeThroughWebM() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("webm-\(UUID())"); defer { try? FileManager.default.removeItem(at: d) }; let (p, cut) = try scene(d), u = d.appendingPathComponent("a.webm")
        try await Exporter.movie(cut, project: p, cache: MediaCache(), to: u, preset: .webmClear, options: .init(fps: 60, bare: true)); let f = try Self.read(u), pics = f.blocks.filter { $0.track == 1 }
        #expect(pics.count == 240 && pics.allSatisfy { $0.solid != nil } && f.tracks[0].contains { $0.id == 0x55EE }, "\(pics.count) pictures"); #expect(try Self.pieces(try #require(f.tracks[0].first { $0.id == 0xE0 }).data).contains { $0.id == 0x53C0 && $0.data == Data([1]) })
        let corner = (0.05, 0.05), middle = (0.5, 0.5), solid = try Self.look(pics.prefix(100).map { $0.solid! }, 320, 180, [corner, middle]), colour = try Self.look(pics.prefix(100).map(\.data), 320, 180, [middle])
        #expect(solid[0][0] <= 1 && solid[1][0] >= 250 && close(colour[0], [63, 102, 240], 6), "empty \(solid[0][0]), solid \(solid[1][0]), red \(colour[0])")
    }
    /// Over 4 seconds there's a second whole picture to jump to, in the colours and in what's see-through at once.
    @Test func jumpsAndSizes() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("webm-\(UUID())"); defer { try? FileManager.default.removeItem(at: d) }; var (p, cut) = try scene(d); cut.segments.append(Segment(source: p.clips[0].id, start: 0, end: 4)); p.cuts = [cut]; let u = d.appendingPathComponent("a.webm")
        try await Exporter.movie(cut, project: p, cache: MediaCache(), to: u, preset: .webmClear); let f = try Self.read(u); #expect(f.jumps.map(\.ms) == [0, 4000] && f.jumps.map(\.at) == f.clusters && f.blocks.filter { $0.track == 1 }.count == 240, "\(f.jumps)")
        try await Exporter.movie(cut, project: p, cache: MediaCache(), to: u, preset: .webm, options: .init(megabytes: 0.3)); let n = try #require(FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int); #expect(n <= 300_000 && n > 5000, "\(n) bytes")
        #expect(Exporter.Preset.webm.short(for: CGSize(width: 320, height: 180)) == 180 && Exporter.Preset.webm.short(for: CGSize(width: 2160, height: 3840)) == 1080 && Exporter.Preset.hd.short(for: CGSize(width: 320, height: 180)) == 1080)
    }
    /// macOS's own Opus takes 8 dB off a 40 Hz bass note, which is why it isn't used.
    @Test func bassStaysInOpus() throws {
        let o = try OpusSound(bits: 128_000), n = 48000; var packets: [Data] = []
        packets += try o.write((0..<n).flatMap { i in let v = Int16(8000 * sin(Double(i) * 2 * .pi * 40 / 48000)); return [v, v] }, last: true); #expect(packets.count == 51 && o.lead == 312, "\(packets.count) packets, \(o.lead) in front")
        var d = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: 960, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        let from = try #require(AVAudioFormat(streamDescription: &d)), to = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)), c = try #require(AVAudioConverter(from: from, to: to)), out = try #require(AVAudioPCMBuffer(pcmFormat: to, frameCapacity: 60000)); var k = 0, e: NSError?
        c.convert(to: out, error: &e) { _, st in
            guard k < packets.count else { st.pointee = .endOfStream; return nil }; let p = packets[k], b = AVAudioCompressedBuffer(format: from, packetCapacity: 1, maximumPacketSize: 4000); k += 1
            p.withUnsafeBytes { b.data.copyMemory(from: $0.baseAddress!, byteCount: p.count) }; b.byteLength = UInt32(p.count); b.packetCount = 1; b.packetDescriptions![0] = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(p.count)); st.pointee = .haveData; return b
        }
        let x = out.floatChannelData![0], loud = (12000..<36000).map { x[$0] * x[$0] }.reduce(0, +) / 24000; #expect(e == nil && abs(10 * log10(Double(loud) / (pow(8000 / 32768, 2) / 2))) < 0.5, "\(loud)")
    }
    /// Stopping part way ends quickly, and leaves nothing behind.
    @Test func stoppedWebM() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("webm-\(UUID())"); defer { try? FileManager.default.removeItem(at: d) }; var (p, cut) = try scene(d); for _ in 0..<14 { cut.segments.append(Segment(source: p.clips[0].id, start: 0, end: 4)) }; p.cuts = [cut]
        let u = d.appendingPathComponent("a.webm"), before = try FileManager.default.contentsOfDirectory(atPath: d.path), (going, go) = AsyncStream<Double>.makeStream(), q = p, k = cut
        let job = Task { try await Exporter.movie(k, project: q, cache: MediaCache(), to: u, preset: .webmClear) { go.yield($0) } }
        for await x in going where x > 0.02 { #expect(x < 0.9, "it was nearly done: \(x)"); break }
        let t = Date(); job.cancel(); await #expect(throws: (any Error).self) { try await job.value }
        let took = Date().timeIntervalSince(t), after = try FileManager.default.contentsOfDirectory(atPath: d.path); #expect(took < 2 && after == before, "\(took) s, \(after)")
    }
    @Test func soundOnlyHasNoWebM() async throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("webm-\(UUID())"); defer { try? FileManager.default.removeItem(at: d) }; let (p, _) = try scene(d), cut = Cut(kind: .story, segments: [Segment(source: p.clips[1].id, start: 0, end: 4)]), u = d.appendingPathComponent("a.webm")
        await #expect(throws: ManiaicError.self) { try await Exporter.movie(cut, project: p, cache: MediaCache(), to: u, preset: .webm) }; #expect(!FileManager.default.fileExists(atPath: u.path))
    }
}
