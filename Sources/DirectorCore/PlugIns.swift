import AudioToolbox
import AVFoundation

/// An Audio Unit on a mixer strip: which one, and how it's set.
public struct PlugIn: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var maker: String
    public var type: UInt32, subtype: UInt32, manufacturer: UInt32
    /// Its settings, in the plug-in's own format.
    public var state: Data?
    public var off = false
    var about: AudioComponentDescription { AudioComponentDescription(componentType: type, componentSubType: subtype, componentManufacturer: manufacturer, componentFlags: 0, componentFlagsMask: 0) }
}

/// Audio Units installed on this Mac.
public enum PlugIns {
    /// One setting of a plug-in, by the name its maker gave it.
    public struct Setting: Sendable { public let name: String, unit: String, value: Double, least: Double, most: Double }

    /// Effects that change sound. One of Apple's sends sound over the network, so it's left out.
    public static func all() -> [PlugIn] {
        [kAudioUnitType_Effect, kAudioUnitType_MusicEffect].flatMap { t in AVAudioUnitComponentManager.shared().components(matching: AudioComponentDescription(componentType: t, componentSubType: 0, componentManufacturer: 0, componentFlags: 0, componentFlagsMask: 0)) }
            .filter { $0.audioComponentDescription.componentSubType != kAudioUnitSubType_NetSend }
            .map { c in let d = c.audioComponentDescription; return PlugIn(name: c.name, maker: c.manufacturerName, type: d.componentType, subtype: d.componentSubType, manufacturer: d.componentManufacturer) }
            .sorted { ($0.maker, $0.name) < ($1.maker, $1.name) }
    }
    public static func find(_ name: String) -> PlugIn? {
        let w = name.lowercased(), a = all()
        return a.first { $0.name.lowercased() == w } ?? a.first { "\($0.maker) \($0.name)".lowercased() == w } ?? a.first { $0.name.lowercased() == "au" + w } ?? { let m = a.filter { $0.name.lowercased().contains(w) }; return m.count == 1 ? m[0] : nil }()
    }

    /// A running plug-in. The audio thread and the window share it, so everything that touches the sound holds the lock.
    public final class Unit: @unchecked Sendable {
        public let au: AUAudioUnit
        private var lock = os_unfair_lock(), owner: ObjectIdentifier?, ready = false, rate = 0.0, most = 0, clock = 0.0, next = -1.0
        private var input: AVAudioPCMBuffer?, output: AVAudioPCMBuffer?, render: AURenderBlock?
        fileprivate var applied: Data?
        private let plain: [String: Any]?

        init(_ p: PlugIn) throws {
            // Someone else's plug-in runs in a process of its own, so if it crashes, Director doesn't.
            au = try AUAudioUnit(componentDescription: p.about, options: p.manufacturer == kAudioUnitManufacturer_Apple ? [] : .loadOutOfProcess)
            plain = au.fullStateForDocument; load(p.state)
        }
        func load(_ d: Data?) {
            guard d != applied else { return }
            if let d, let s = (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any] { au.fullStateForDocument = s }
            else if let plain { au.fullStateForDocument = plain }   // back to how it came
            applied = d
        }
        /// Its settings as they are now, to keep with the project.
        public func state() -> Data? {
            let d = au.fullStateForDocument.flatMap { try? PropertyListSerialization.data(fromPropertyList: $0, format: .binary, options: 0) }
            applied = d; return d
        }
        /// How late the sound comes out, in seconds.
        public var delay: Double { au.latency }
        public var settings: [Setting] {
            (au.parameterTree?.allParameters ?? []).filter { $0.flags.contains(.flag_IsWritable) }.map { Setting(name: $0.displayName, unit: $0.unitName ?? "", value: Double($0.value), least: Double($0.minValue), most: Double($0.maxValue)) }
        }
        /// False when the plug-in has no setting with that name.
        public func set(_ name: String, _ v: Double) -> Bool {
            let w = name.lowercased(); guard v.isFinite, let p = au.parameterTree?.allParameters.first(where: { $0.displayName.lowercased() == w }) else { return false }
            p.value = min(max(AUValue(v), p.minValue), p.maxValue); return true
        }

        func prepare(_ sr: Double, _ n: Int, for who: AnyObject) {
            os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
            owner = ObjectIdentifier(who); next = -1
            if ready, rate == sr, most >= n { au.reset(); return }
            if au.renderResourcesAllocated { au.deallocateRenderResources() }
            ready = false; rate = sr; most = max(n, 512); clock = 0
            guard let f = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2), au.inputBusses.count > 0, au.outputBusses.count > 0 else { return }
            do {
                try au.inputBusses[0].setFormat(f); try au.outputBusses[0].setFormat(f)
                au.inputBusses[0].isEnabled = true; au.maximumFramesToRender = AUAudioFrameCount(most); try au.allocateRenderResources()
                input = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(most)); output = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(most))
                render = au.renderBlock; ready = input != nil && output != nil
            } catch { ready = false }
        }
        /// Sends sound through. When anything is wrong the sound goes on unchanged.
        func run(_ ch: [UnsafeMutablePointer<Float>], _ n: Int, at t: Double, for who: AnyObject) {
            guard os_unfair_lock_trylock(&lock) else { return }; defer { os_unfair_lock_unlock(&lock) }
            guard ready, owner == ObjectIdentifier(who), n > 0, n <= most, let input, let output, let render, let a = input.floatChannelData, let b = output.floatChannelData else { return }
            // After a jump, what's left of the old place shouldn't ring on.
            if t.isFinite { if next >= 0, abs(t - next) > 0.05 { au.reset() }; next = t + Double(n) / rate }
            for c in 0..<2 { memcpy(a[c], ch[min(c, ch.count - 1)], n * 4) }
            input.frameLength = AVAudioFrameCount(n); output.frameLength = AVAudioFrameCount(n)
            var flags = AudioUnitRenderActionFlags(), stamp = AudioTimeStamp(); stamp.mFlags = .sampleTimeValid; stamp.mSampleTime = clock; clock += Double(n)
            let from = UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList)
            let r = render(&flags, &stamp, AUAudioFrameCount(n), 0, output.mutableAudioBufferList) { _, _, count, _, list in
                let l = UnsafeMutableAudioBufferListPointer(list)
                for c in 0..<min(l.count, from.count) { if l[c].mData == nil { l[c].mData = from[c].mData } else { memcpy(l[c].mData, from[c].mData, Int(count) * 4) }; l[c].mDataByteSize = count * 4 }
                return noErr
            }
            guard r == noErr else { return }
            let o = UnsafeMutableAudioBufferListPointer(output.mutableAudioBufferList)
            guard let l = o[0].mData?.assumingMemoryBound(to: Float.self), let rr = o[min(1, o.count - 1)].mData?.assumingMemoryBound(to: Float.self) else { return }
            _ = b
            // One bad number would silence everything after it.
            var sum: Float = 0; for i in 0..<n { sum += abs(l[i]) + abs(rr[i]) }; guard sum.isFinite else { au.reset(); return }
            if ch.count == 1 { for i in 0..<n { ch[0][i] = (l[i] + rr[i]) / 2 } } else { memcpy(ch[0], l, n * 4); memcpy(ch[1], rr, n * 4) }
        }
        deinit { if au.renderResourcesAllocated { au.deallocateRenderResources() } }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var open: [String: Unit] = [:]
    /// The preview's running copy, or a new one. Nil when the plug-in isn't on this Mac.
    public static func unit(_ p: PlugIn, slot: Int = 0, live: Bool = true) -> Unit? {
        guard live else { return try? Unit(p) }
        let key = "\(p.id)|\(slot)"
        lock.lock(); let have = open[key]; lock.unlock()
        if let have { have.load(p.state); return have }
        guard let u = try? Unit(p) else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let other = open[key] { return other }
        open[key] = u; return u
    }
    /// After undo or a change from Claude, gives running copies the settings the project has now.
    public static func follow(_ cut: Cut) {
        for p in cut.mixer.values.flatMap({ $0.plugins ?? [] }) { lock.lock(); let u = open.filter { $0.key.hasPrefix(p.id.uuidString) }.map(\.value); lock.unlock(); u.forEach { $0.load(p.state) } }
    }
    /// The same settings, however they happen to be stored.
    public static func same(_ a: Data?, _ b: Data?) -> Bool {
        if a == b { return true }
        guard let a, let b, let x = (try? PropertyListSerialization.propertyList(from: a, format: nil)) as? NSDictionary, let y = (try? PropertyListSerialization.propertyList(from: b, format: nil)) as? NSDictionary else { return false }
        return x == y
    }
    public static func close(_ id: UUID) { lock.lock(); defer { lock.unlock() }; open = open.filter { !$0.key.hasPrefix(id.uuidString) } }
    /// The preview's copy, by its place on the mixer rather than which piece of sound it works on.
    public static func shown(_ p: PlugIn) -> Unit? {
        lock.lock(); let have = open.filter { $0.key.hasPrefix(p.id.uuidString) }.min { $0.key < $1.key }?.value; lock.unlock()
        return have ?? unit(p)
    }
}
