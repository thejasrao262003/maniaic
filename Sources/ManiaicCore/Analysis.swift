import Accelerate
import AVFoundation
import Speech

public enum Analysis {
    static let imageTypes: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "tiff", "tif", "bmp"]
    public static func isImage(_ url: URL) -> Bool { imageTypes.contains(url.pathExtension.lowercased()) }

    static func pcm(_ rate: Double, _ channels: Int) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
    }
    static func int16(_ sb: CMSampleBuffer) -> [Int16] {
        guard let block = CMSampleBufferGetDataBuffer(sb) else { return [] }
        var data = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(block) / 2)
        let bytes = data.count * 2
        _ = data.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: $0.baseAddress!) }
        return data
    }
    static func sampleBuffer(_ s: [Int16], rate: Double, at: Int) -> CMSampleBuffer? {
        var d = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var fmt: CMAudioFormatDescription?, block: CMBlockBuffer?, out: CMSampleBuffer?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &d, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: s.count * 2, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: s.count * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let block, let fmt else { return nil }
        _ = s.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: s.count * 2) }
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: fmt, sampleCount: s.count, presentationTimeStamp: CMTime(value: Int64(at), timescale: CMTimeScale(rate)), packetDescriptions: nil, sampleBufferOut: &out)
        return out
    }

    public static func probe(_ url: URL) async throws -> SourceClip {
        if Model.reads(url) {
            let m = try await Model.load(url)
            var c = SourceClip(path: url.path, name: url.lastPathComponent, duration: m.length > 0 ? m.length : 5, width: Model.side, height: Model.side, hasVideo: true, hasAudio: false)
            c.isImage = true; c.extra = true; c.motions = m.motions
            return c
        }
        if isImage(url) {
            guard let s = Still(url) else { throw ManiaicError("macOS can't open the picture \(url.lastPathComponent).") }
            var c = SourceClip(path: url.path, name: url.lastPathComponent, duration: s.frames.count > 1 ? s.total : 5, width: Int(s.size.width), height: Int(s.size.height), hasVideo: true, hasAudio: false)
            c.isImage = true; c.extra = true
            return c
        }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let duration: CMTime, videos: [AVAssetTrack], audios: [AVAssetTrack]
        do {
            duration = try await asset.load(.duration)
            videos = try await asset.loadTracks(withMediaType: .video)
            audios = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            throw ManiaicError("macOS can't read \(url.lastPathComponent). Convert it to MP4 or MOV and try again.")
        }
        guard duration.seconds.isFinite, duration.seconds > 0.02, !(videos.isEmpty && audios.isEmpty) else {
            throw ManiaicError("\(url.lastPathComponent) has no video or sound that macOS can play.")
        }
        var clip = SourceClip(path: url.path, name: url.lastPathComponent, duration: duration.seconds, hasVideo: !videos.isEmpty, hasAudio: !audios.isEmpty)
        if let v = videos.first {
            let (size, tf, fps) = try await v.load(.naturalSize, .preferredTransform, .nominalFrameRate)
            let r = CGRect(origin: .zero, size: size).applying(tf)
            clip.width = Int(abs(r.width).rounded()); clip.height = Int(abs(r.height).rounded())
            clip.rate = FrameRate(approx: Double(fps))
        }
        return clip
    }

    /// Reads the sound once: writes a small mono file for transcription and measures loudness.
    public static func extractAudio(_ asset: AVAsset, mix: AVAudioMix? = nil, rate: Double = 16000, channels: Int = 1, to out: URL) async throws -> [Float] {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: pcm(rate, channels))
        output.audioMix = mix
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? ManiaicError("Could not read the sound.") }
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: AVAudioChannelCount(channels), interleaved: true)!
        let window = Int(rate / 100) * channels
        try? FileManager.default.removeItem(at: out)
        let file = try AVAudioFile(forWriting: out, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        var levels: [Float] = [], energy = 0.0, inWindow = 0, written = 0
        func write(_ samples: UnsafeBufferPointer<Int16>) throws {
            guard samples.count > 0, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count / channels)) else { return }
            b.frameLength = AVAudioFrameCount(samples.count / channels)
            b.int16ChannelData![0].update(from: samples.baseAddress!, count: samples.count)
            try file.write(from: b)
            for s in samples {
                let x = Double(s) / 32768; energy += x * x; inWindow += 1
                if inWindow == window { levels.append(Float(max(-90, 10 * log10(energy / Double(window) + 1e-12)))); energy = 0; inWindow = 0 }
            }
            written += samples.count / channels
        }
        while let sb = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            // Sound can start later than the picture. Fill the hole so times stay true.
            let pts = CMSampleBufferGetPresentationTimeStamp(sb).seconds
            if pts.isFinite {
                var gap = Int(pts * rate) - written
                while gap > 80 { let n = min(gap, 16000); try [Int16](repeating: 0, count: n * channels).withUnsafeBufferPointer(write); gap -= n }
            }
            let data = int16(sb)
            try data.withUnsafeBufferPointer(write)
        }
        if reader.status == .failed { throw reader.error ?? ManiaicError("Could not read the sound.") }
        return levels
    }

    /// On-device speech to text with a time range for every word.
    /// The recogniser that spells best is loose about time in unbroken speech, often by a tenth of a second or more. The one made for dictation is much closer, above all on slowed-down sound, so its times are used where both heard the same word.
    public static func transcribe(_ audio: URL, locale: Locale = Locale(identifier: "en_US"), exact: Bool = true, progress: (@Sendable (Double) -> Void)? = nil, stage: (@Sendable (String) -> Void)? = nil) async throws -> [Word] {
        if await TinySpeech.takes(locale), let l = TinySpeech.language(locale) {
            let mb = TinySpeech.megabytes(l), part = mb > 0 ? 0.5 : 0
            if mb > 0 { stage?("Getting the \(Languages.name(locale.identifier)) speech model (\(mb) MB, only once)"); try await TinySpeech.fetch(l) { progress?($0 * part) }; stage?("Writing down what was said") }
            return try await TinySpeech.transcribe(audio, l) { progress?(part + $0 * (1 - part)) }
        }
        guard exact else { return try await spell(audio, locale: locale, progress: progress) }
        async let timed = try? time(audio, locale: locale)
        let words = try await spell(audio, locale: locale, progress: progress)
        return Word.retimed(words, by: await timed ?? [])
    }

    /// Words with close times but plainer spelling. Nothing if this Mac or language doesn't have it.
    static func time(_ audio: URL, locale: Locale) async throws -> [Word] {
        guard let loc = await DictationTranscriber.supportedLocale(equivalentTo: locale) else { return [] }
        let t = DictationTranscriber(locale: loc, contentHints: [], transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        if let r = try await AssetInventory.assetInstallationRequest(supporting: [t]) { try await r.downloadAndInstall() }
        // At full speed it falls behind fast talkers, by up to a third of a second. At half speed it keeps up.
        let slow = tempFile("wav"), k = 0.5; defer { try? FileManager.default.removeItem(at: slow) }
        try slowed(audio, to: slow, by: k)
        let file = try AVAudioFile(forReading: slow), analyzer = SpeechAnalyzer(modules: [t])
        let collect = Task {
            var words: [Word] = []
            for try await r in t.results {
                for run in r.text.runs {
                    guard let x = run.audioTimeRange else { continue }
                    let s = String(r.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    if s.contains(where: { $0.isLetter || $0.isNumber }) { words.append(Word(s, x.start.seconds * k, x.end.seconds * k)) }
                }
            }
            return words
        }
        do {
            if let end = try await analyzer.analyzeSequence(from: file) { try await analyzer.finalizeAndFinish(through: end) }
            else { await analyzer.cancelAndFinishNow() }
        } catch { collect.cancel(); throw error }
        return try await collect.value
    }

    /// Writes a slower copy of a mono 16 kHz file at the same pitch, by laying short overlapping pieces further apart, each moved a little so its waves line up with the one before.
    /// The system's own slowing blurs where words start, enough to undo the point of it.
    static func slowed(_ from: URL, to: URL, by k: Double) throws {
        let file = try AVAudioFile(forReading: from, commonFormat: .pcmFormatFloat32, interleaved: false), format = file.processingFormat
        let piece = 1024, half = piece / 2, reach = 256, edge = piece + reach, total = Int(file.length)
        guard total > 0, let read = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total)) else { throw ManiaicError("Could not read the sound.") }
        try file.read(into: read)
        var x = [Float](repeating: 0, count: edge); x += UnsafeBufferPointer(start: read.floatChannelData![0], count: Int(read.frameLength)); x += [Float](repeating: 0, count: edge * 2)
        let out = try AVAudioFile(forWriting: to, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false], commonFormat: .pcmFormatFloat32, interleaved: false)
        var window = [Float](repeating: 0, count: piece); for i in 0..<piece { window[i] = Float(0.5 - 0.5 * cos(2 * Double.pi * (Double(i) + 0.5) / Double(piece))) }
        // Pieces are placed by their middles, so a sound's time in the copy is exactly its own time divided by k.
        let shift = Double(half) * (1 - k), steps = Int(Double(total) / k) / half + 1, block = 2048
        var tail = [Float](repeating: 0, count: half), at = 0, match = [Float](repeating: 0, count: reach * 2 + 1)
        for first in stride(from: 0, to: steps, by: block) {
            try Task.checkCancellation()
            let n = min(block, steps - first); guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n * half)) else { return }
            b.frameLength = AVAudioFrameCount(n * half); let o = b.floatChannelData![0]
            for i in 0..<n {
                let want = min(x.count - edge - reach, max(reach, edge + Int((Double((first + i) * half) * k - shift).rounded())))
                if first + i == 0 { at = want } else {
                    let next = min(at + half, x.count - half), low = want - reach
                    x.withUnsafeBufferPointer { p in
                        vDSP_conv(p.baseAddress! + low, 1, p.baseAddress! + next, 1, &match, 1, vDSP_Length(match.count), vDSP_Length(half))
                        var e: Float = 0; vDSP_svesq(p.baseAddress! + low, 1, &e, vDSP_Length(half)); var best = -Float.infinity, pick = reach
                        for j in match.indices {
                            let v = match[j] / (max(e, 0) + 1e-6).squareRoot(); if v > best { best = v; pick = j }
                            let gone = p[low + j], new = p[low + j + half]; e += new * new - gone * gone
                        }
                        at = low + pick
                    }
                }
                for j in 0..<half { o[i * half + j] = tail[j] + window[j] * x[at + j]; tail[j] = window[half + j] * x[at + half + j] }
            }
            try out.write(from: b)
        }
    }

    private static func spell(_ audio: URL, locale: Locale, progress: (@Sendable (Double) -> Void)?) async throws -> [Word] {
        guard let loc = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw ManiaicError("This Mac can't transcribe \(locale.identifier) yet.")
        }
        let t = SpeechTranscriber(locale: loc, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        if let r = try await AssetInventory.assetInstallationRequest(supporting: [t]) { try await r.downloadAndInstall() }
        let file = try AVAudioFile(forReading: audio)
        let total = max(0.1, Double(file.length) / file.processingFormat.sampleRate)
        let analyzer = SpeechAnalyzer(modules: [t])
        let collect = Task {
            var words: [Word] = []
            for try await r in t.results {
                for run in r.text.runs {
                    guard let x = run.audioTimeRange else { continue }
                    let s = String(r.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    if s.isEmpty { continue }
                    // Punctuation sometimes arrives on its own; attach it to the word before.
                    if !s.contains(where: { $0.isLetter || $0.isNumber }), !words.isEmpty { words[words.count - 1].text += s; continue }
                    var w = Word(s, x.start.seconds, x.end.seconds); if let c = run.transcriptionConfidence, c < 0.6 { w.sure = c }
                    words.append(w)
                }
                progress?(min(1, (words.last?.end ?? 0) / total))
            }
            return words
        }
        do {
            if let end = try await analyzer.analyzeSequence(from: file) { try await analyzer.finalizeAndFinish(through: end) }
            else { await analyzer.cancelAndFinishNow() }
        } catch { collect.cancel(); throw error }
        return try await collect.value
    }

    public static func analyze(_ url: URL, locale: Locale = Locale(identifier: "en_US"), extra: Bool = false, progress: (@Sendable (String, Double) -> Void)? = nil) async throws -> SourceClip {
        var clip = try await probe(url)
        if extra { clip.extra = true }
        guard clip.hasAudio else { return clip }
        let tmp = tempFile("wav"); defer { try? FileManager.default.removeItem(at: tmp) }
        progress?("Reading the sound", 0.05)
        clip.levels = try await extractAudio(AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]), to: tmp)
        if extra { return clip }
        progress?("Writing down what was said", 0.2)
        if locale.identifier != "en_US" { clip.language = locale.identifier }
        let stage = Stage("Writing down what was said")
        clip.words = try await transcribe(tmp, locale: locale, progress: { progress?(stage.name, 0.2 + 0.8 * $0) }, stage: { stage.name = $0; progress?($0, 0.2) })
        return clip
    }

    private final class Stage: @unchecked Sendable {
        private let lock = NSLock(); private var n: String
        init(_ n: String) { self.n = n }
        var name: String { get { lock.withLock { n } } set { lock.withLock { n = newValue } } }
    }

    public static func tempFile(_ ext: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("maniaic-\(UUID().uuidString).\(ext)")
    }
}
