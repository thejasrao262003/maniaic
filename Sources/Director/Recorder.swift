import AVFoundation
import ScreenCaptureKit
import SwiftUI
import DirectorCore

/// Records the camera, the screen, or both, with a microphone. Permission is asked for only when recording is set up.
@MainActor final class Recorder: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate, SCRecordingOutputDelegate, SCStreamDelegate {
    enum Source: String, CaseIterable { case camera = "Camera", screen = "Screen", both = "Screen and camera", voice = "Voice only" }
    enum Stage: Equatable { case idle, starting, recording(Date), finishing }
    @Published var source = Source.camera
    @Published var stage = Stage.idle
    @Published var problem: String?
    @Published var cameras: [AVCaptureDevice] = []
    @Published var mics: [AVCaptureDevice] = []
    @Published var camera: String?
    @Published var mic: String?
    let session = AVCaptureSession()
    private let movie = AVCaptureMovieFileOutput(), sound = AVCaptureAudioFileOutput()
    private let queue = DispatchQueue(label: "director.record")
    private var stream: SCStream?, screenOut: SCRecordingOutput?
    private var files: [URL] = [], waiting = 0, cameraStart: Date?, screenStart: Date?
    var needsCamera: Bool { source == .camera || source == .both }

    static let folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Director")

    /// Lists devices. Asks for permission the first time.
    func prepare() async {
        problem = nil
        // Without a usage description macOS ends the app instead of asking.
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else { problem = "Recording works in the built app, not when run from the command line."; return }
        if needsCamera, !(await AVCaptureDevice.requestAccess(for: .video)) { problem = "Director can't use the camera. Allow it in System Settings, Privacy & Security, Camera."; return }
        if !(await AVCaptureDevice.requestAccess(for: .audio)) { problem = "Director can't use the microphone. Allow it in System Settings, Privacy & Security, Microphone."; return }
        cameras = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices
        mics = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
        camera = camera ?? AVCaptureDevice.default(for: .video)?.uniqueID ?? cameras.first?.uniqueID
        mic = mic ?? AVCaptureDevice.default(for: .audio)?.uniqueID ?? mics.first?.uniqueID
        configure()
    }

    func configure() {
        guard stage == .idle else { return }
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput); session.outputs.forEach(session.removeOutput)
        session.sessionPreset = .high
        func add(_ id: String?) { if let d = id.flatMap(AVCaptureDevice.init(uniqueID:)), let i = try? AVCaptureDeviceInput(device: d), session.canAddInput(i) { session.addInput(i) } }
        if needsCamera { add(camera) }
        if source != .screen { add(mic) }   // the screen recording carries its own microphone track
        let out: AVCaptureFileOutput = source == .voice ? sound : movie
        if source != .screen, session.canAddOutput(out) { session.addOutput(out) }
        session.commitConfiguration()
        let s = session, run = needsCamera || source == .voice
        queue.async { if run { if !s.isRunning { s.startRunning() } } else if s.isRunning { s.stopRunning() } }
    }

    func start() async {
        guard stage == .idle else { return }
        problem = nil; stage = .starting; files = []; waiting = 0; cameraStart = nil; screenStart = nil
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"; let name = f.string(from: Date())
            if source == .screen || source == .both {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let d = content.displays.first else { throw DirectorError("No screen was found.") }
                // Leave Director's own windows out of the picture.
                let filter = SCContentFilter(display: d, excludingApplications: content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }, exceptingWindows: [])
                let c = SCStreamConfiguration(); let k = min(Double(filter.pointPixelScale), 2160 / Double(d.height))
                c.width = Int(Double(d.width) * k / 2) * 2; c.height = Int(Double(d.height) * k / 2) * 2
                c.minimumFrameInterval = CMTime(value: 1, timescale: 30); c.captureMicrophone = true; c.microphoneCaptureDeviceID = mic; c.showsCursor = true
                let o = SCRecordingOutputConfiguration(); let u = Self.folder.appendingPathComponent("Screen \(name).mov"); o.outputURL = u; o.outputFileType = .mov
                let s = SCStream(filter: filter, configuration: c, delegate: self), r = SCRecordingOutput(configuration: o, delegate: self)
                try s.addRecordingOutput(r); try await s.startCapture()
                stream = s; screenOut = r; files.append(u); waiting += 1
            }
            if source != .screen {
                guard session.isRunning, !session.inputs.isEmpty else { throw DirectorError("The \(source == .voice ? "microphone" : "camera") isn't ready.") }
                let u = Self.folder.appendingPathComponent(source == .voice ? "Voice \(name).m4a" : "Camera \(name).mov")
                if source == .voice { sound.startRecording(to: u, outputFileType: .m4a, recordingDelegate: self) } else { movie.startRecording(to: u, recordingDelegate: self) }
                files.append(u); waiting += 1
            }
            stage = .recording(Date())
        } catch {
            if let s = stream { try? await s.stopCapture() }; stream = nil; stage = .idle
            problem = (error as? DirectorError)?.message ?? "Recording couldn't start: \(error.localizedDescription) If macOS asked about screen recording, allow it in System Settings and try again."
        }
    }

    /// Finishes the files. The camera's offset is how much later it began than the screen.
    func stop() async -> (files: [URL], offset: Double) {
        guard case .recording = stage else { return ([], 0) }
        stage = .finishing
        if movie.isRecording { movie.stopRecording() }; if sound.isRecording { sound.stopRecording() }
        if let s = stream { try? await s.stopCapture() }
        for _ in 0..<200 where waiting > 0 { try? await Task.sleep(for: .milliseconds(50)) }
        stream = nil; screenOut = nil; stage = .idle
        let good = files.filter { ((try? FileManager.default.attributesOfItem(atPath: $0.path)[.size] as? Int) ?? 0) ?? 0 > 0 }
        if good.count < files.count { problem = "Part of the recording didn't save." }
        return (good, max(0, (cameraStart ?? .distantPast).timeIntervalSince(screenStart ?? cameraStart ?? .distantPast)))
    }
    func close() { let s = session; queue.async { if s.isRunning { s.stopRunning() } } }

    nonisolated func fileOutput(_ o: AVCaptureFileOutput, didStartRecordingTo u: URL, from c: [AVCaptureConnection]) { let t = Date(); Task { @MainActor in self.cameraStart = t } }
    nonisolated func fileOutput(_ o: AVCaptureFileOutput, didFinishRecordingTo u: URL, from c: [AVCaptureConnection], error: Error?) {
        let bad = error.map { ($0 as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool != true ? $0.localizedDescription : "" } ?? ""
        Task { @MainActor in self.waiting -= 1; if !bad.isEmpty { self.problem = bad } }
    }
    nonisolated func recordingOutputDidStartRecording(_ r: SCRecordingOutput) { let t = Date(); Task { @MainActor in self.screenStart = t } }
    nonisolated func recordingOutputDidFinishRecording(_ r: SCRecordingOutput) { Task { @MainActor in self.waiting -= 1 } }
    nonisolated func recordingOutput(_ r: SCRecordingOutput, didFailWithError e: Error) { let s = e.localizedDescription; Task { @MainActor in self.waiting -= 1; self.problem = s } }
    nonisolated func stream(_ s: SCStream, didStopWithError e: Error) { let t = e.localizedDescription; Task { @MainActor in self.problem = "Screen recording stopped: \(t)" } }
}

private struct CameraView: NSViewRepresentable {
    let session: AVCaptureSession
    final class V: NSView {
        let l: AVCaptureVideoPreviewLayer
        init(_ s: AVCaptureSession) { l = AVCaptureVideoPreviewLayer(session: s); super.init(frame: .zero); wantsLayer = true; l.videoGravity = .resizeAspect; layer?.addSublayer(l) }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() { super.layout(); l.frame = bounds }
    }
    func makeNSView(context: Context) -> V { V(session) }
    func updateNSView(_ v: V, context: Context) {}
}

struct RecorderSheet: View {
    @ObservedObject var model: AppModel
    @StateObject private var rec = Recorder()
    @Environment(\.dismiss) private var dismiss
    private var live: Bool { if case .recording = rec.stage { true } else { false } }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Record").font(.system(size: 17, weight: .semibold))
            Tabs(pick: $rec.source).disabled(rec.stage != .idle)
            ZStack {
                Color.black
                if rec.needsCamera { CameraView(session: rec.session) }
                if !rec.needsCamera { Image(systemName: rec.source == .voice ? "waveform" : "display").font(.system(size: 44, weight: .light)).foregroundStyle(Theme.clipTop.ui) }
                if case .recording(let since) = rec.stage {
                    SwiftUI.TimelineView(.periodic(from: since, by: 1)) { c in
                        HStack(spacing: 7) { Circle().fill(Theme.hot.ui).frame(width: 9, height: 9); Text(clock(c.date.timeIntervalSince(since))).monospacedDigit() }.font(.system(size: 13, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 6).background(.black.opacity(0.65), in: Capsule())
                    }.frame(maxHeight: .infinity, alignment: .top).padding(12)
                }
            }.frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 10))
            if let p = rec.problem { Text(p).foregroundStyle(Theme.accent.ui).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 14) {
                if rec.needsCamera, !rec.cameras.isEmpty { Picker("Camera", selection: $rec.camera) { ForEach(rec.cameras, id: \.uniqueID) { Text($0.localizedName).tag(Optional($0.uniqueID)) } } }
                if !rec.mics.isEmpty { Picker("Microphone", selection: $rec.mic) { ForEach(rec.mics, id: \.uniqueID) { Text($0.localizedName).tag(Optional($0.uniqueID)) } } }
            }.disabled(rec.stage != .idle)
            HStack {
                Text("Saved in Movies, Director.").foregroundStyle(Theme.faint.ui)
                Spacer()
                Button("Close") { rec.close(); dismiss() }.buttonStyle(PillButton()).disabled(rec.stage != .idle)
                if live { Button("Stop and edit") { Task { let r = await rec.stop(); guard !r.files.isEmpty else { return }; rec.close(); dismiss(); model.recorded(r.files, offset: r.offset) } }.buttonStyle(PillButton(main: true)) }
                else { Button(rec.stage == .finishing ? "Saving…" : "Start recording") { Task { await rec.start() } }.buttonStyle(PillButton(main: true)).disabled(rec.stage != .idle || rec.mics.isEmpty) }
            }
        }.font(.system(size: 13)).padding(22).frame(width: 600).background(Theme.card.ui).foregroundStyle(Theme.text.ui).interactiveDismissDisabled(rec.stage != .idle)
            .task(id: rec.source) { await rec.prepare() }
            .onChange(of: rec.camera) { rec.configure() }.onChange(of: rec.mic) { rec.configure() }
            .onDisappear { rec.close() }
    }
}
