import AppKit
import CoreImage
import Metal
import ModelIO
import SceneKit
import SceneKit.ModelIO

/// How a 3D model is lit, what it's made of, and how it moves by itself.
public struct ModelLook: Codable, Hashable, Sendable {
    public enum Light: String, Codable, CaseIterable, Sendable {
        case studio, soft, sunset, neon, dark
        public var title: String { self == .dark ? "Dramatic" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }
    public enum Finish: String, Codable, CaseIterable, Sendable {
        case original, clay, chrome, gold, glass
        public var title: String { self == .original ? "Its own" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }
    public var light = Light.studio
    public var brightness = 1.0
    /// Moves the lights around the model, in degrees.
    public var lightTurn = 0.0
    public var finish = Finish.original
    /// Degrees it turns every second by itself.
    public var spin = 0.0
    public var shadow = true
    /// Plays the animation that came with it, over and over.
    public var plays = true
    /// Which of its animations, by name. Nil plays the ones that belong together.
    public var animation: String?
    /// 2 plays its animation twice as fast.
    public var pace = 1.0
    /// How strong the perspective is: the camera's view in degrees.
    public var lens = 32.0
    /// Seconds already played, when the clip was split.
    var from = 0.0
    public init() {}
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func n(_ k: CodingKeys, _ r: ClosedRange<Double>, _ v: Double) throws -> Double { let x = try c.decodeIfPresent(Double.self, forKey: k) ?? v; return x.isFinite ? min(max(x, r.lowerBound), r.upperBound) : v }
        light = try c.decodeIfPresent(Light.self, forKey: .light) ?? .studio; finish = try c.decodeIfPresent(Finish.self, forKey: .finish) ?? .original
        brightness = try n(.brightness, 0...4, 1); lightTurn = try n(.lightTurn, -180...180, 0); spin = try n(.spin, -720...720, 0); pace = try n(.pace, 0...8, 1); lens = try n(.lens, 8...100, 32); from = try n(.from, -1e6...1e6, 0)
        animation = try c.decodeIfPresent(String.self, forKey: .animation)
        shadow = try c.decodeIfPresent(Bool.self, forKey: .shadow) ?? true; plays = try c.decodeIfPresent(Bool.self, forKey: .plays) ?? true
    }
}

extension SourceClip {
    /// A 3D model. It behaves like a picture that can be turned.
    public var isModel: Bool { isImage && Model.reads(url) }
}
extension Look {
    /// How a model looks when it's first placed: seen from slightly above, playing its own animation, or turning slowly if it has none.
    public static func model(spins: Bool) -> Look { var l = Look(); l.model = ModelLook(); l[.tip] = 12; if spins { l.model!.spin = 30 }; return l }
}
extension SourceClip {
    /// The look this starts with on the timeline.
    public var firstLook: Look { isModel ? .model(spins: motions?.isEmpty != false) : Look() }
    /// Seconds a picture or model stays when nobody says how long.
    public var held: Double { isModel ? min(max(4, duration), 60) : 4 }
}
extension Item {
    /// Gives a model its first look. Anything else is left as it is.
    public mutating func dress(_ c: SourceClip) { if c.isModel { look = c.firstLook } }
}

/// A 3D model that can be drawn from any side at any moment. The same moment always gives the same picture, so exports match the preview.
public final class Model: @unchecked Sendable {
    /// Read directly.
    static let plain: Set<String> = ["glb", "gltf", "usdz", "usd", "usdc", "usda", "obj", "stl", "ply", "abc", "dae"]
    public static let types = plain.union(Blender.types)
    public static func reads(_ u: URL) -> Bool { types.contains(u.pathExtension.lowercased()) }
    /// Pixels a side the model's square counts as, for laying it out next to footage.
    static let side = 1080
    /// How much of its square a model fills at normal size. The rest is room for its shadow.
    static let fills = 0.84

    /// Seconds its own animation lasts, or 0.
    public private(set) var length = 0.0
    /// The names of its animations.
    public var motions: [String] { gltf?.clips.filter { $0.length > 0 }.map(\.name) ?? (length > 0 ? ["Animation"] : []) }
    private let scene = SCNScene(), renderer: SCNRenderer, camera = SCNNode()
    /// Tilts everything, floor included, so tipping a model forward looks down on it.
    private let tip = SCNNode(), turn = SCNNode(), body = SCNNode(), floor = SCNNode(), sun = SCNNode()
    private var gltf: GLTF?, players: [SCNAnimationPlayer] = [], own: [(SCNGeometry, [SCNMaterial])] = [], worn = ModelLook.Finish.original
    private let lock = NSLock(), queue: MTLCommandQueue
    private var last: (key: String, image: CIImage)?

    private static let device = MTLCreateSystemDefaultDevice()

    /// Reads a model, asking Blender to translate it first if that's what it takes. Can take a while, so it stays off the threads everything else shares.
    public static func load(_ url: URL) async throws -> Model {
        try await withCheckedThrowingContinuation { c in DispatchQueue.global(qos: .userInitiated).async { c.resume(with: Result {
            do { return try Model(try Blender.readable(url), name: url.lastPathComponent) } catch is Hollow {
                guard Blender.path() != nil else { throw ManiaicError("macOS can't read part of \(url.lastPathComponent). Export it from Blender as glTF (.glb) and add that.") }
                return try Model(try Blender.readable(url, always: true), name: url.lastPathComponent)
            }
        }) } }
    }

    /// macOS lost the faces of a mesh while reading the file, which happens to USD files with shape keys.
    private struct Hollow: Error {}

    init(_ url: URL, name: String) throws {
        guard let dev = Self.device, let q = dev.makeCommandQueue() else { throw ManiaicError("This Mac can't draw 3D models.") }
        queue = q; renderer = SCNRenderer(device: dev, options: nil)
        let kind = url.pathExtension.lowercased()
        switch kind {
        case "glb", "gltf": let g = try GLTF.open(url); gltf = g; length = g.together.map { g.clips[$0].length }.max() ?? 0; body.addChildNode(g.root)
        case "obj", "stl", "ply", "abc":
            let a = MDLAsset(url: url); a.loadTextures()
            let s = SCNScene(mdlAsset: a); for n in s.rootNode.childNodes { body.addChildNode(n) }
            if kind == "stl" || kind == "ply" { body.simdOrientation = simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)) }   // these keep Blender's upright Z
            Self.tidy(body)
            if kind == "obj" { Self.paint(body, url) }
        default:
            guard let s = try? SCNScene(url: url, options: [.animationImportPolicy: SCNSceneSource.AnimationImportPolicy.playUsingSceneTimeBase]) else { throw ManiaicError("\(name) can't be read as a 3D model.") }
            for n in s.rootNode.childNodes { body.addChildNode(n) }
            // macOS can turn these upright itself, but then anything animated loses its place.
            var hollow = false; body.enumerateHierarchy { n, _ in if let g = n.geometry, g.elements.isEmpty, !(g.sources.first?.vectorCount ?? 0 == 0) { hollow = true } }
            if hollow, kind != "dae" { throw Hollow() }
            if kind != "dae", MDLAsset(url: url).upAxis.z > 0.5 { body.simdOrientation = simd_quatf(angle: -.pi / 2, axis: SIMD3(1, 0, 0)) }
            Self.tidy(body)
        }
        // Its own lamps and cameras would fight with the ones here.
        body.enumerateHierarchy { n, _ in n.light = nil; n.camera = nil; if n.geometry is SCNFloor { n.geometry = nil } }
        scene.rootNode.addChildNode(tip); tip.addChildNode(turn); tip.addChildNode(floor); turn.addChildNode(body)
        camera.camera = SCNCamera(); scene.rootNode.addChildNode(camera); scene.rootNode.addChildNode(sun)
        renderer.scene = scene; renderer.pointOfView = camera; renderer.isJitteringEnabled = false; renderer.autoenablesDefaultLighting = false
        body.enumerateHierarchy { n, _ in
            if let g = n.geometry { own.append((g, g.materials)); n.castsShadow = true }
            for k in n.animationKeys { if let p = n.animationPlayer(forKey: k) { p.animation.usesSceneTimeBase = true; p.animation.repeatCount = 0; p.animation.isRemovedOnCompletion = false; p.animation.fillsForward = true; p.play(); players.append(p); length = max(length, p.animation.timeOffset + p.animation.duration) } }
        }
        guard !own.isEmpty else { throw ManiaicError("\(name) has nothing in it to show. Check that the objects aren't hidden in Blender.") }
        try frame(name)
        light()
    }

    /// OBJ, STL and USD files often come without the settings that make a surface look real.
    private static func tidy(_ r: SCNNode) {
        r.enumerateHierarchy { n, _ in for m in n.geometry?.materials ?? [] where m.lightingModel != .physicallyBased && m.lightingModel != .constant {
            m.lightingModel = .physicallyBased; m.metalness.contents = 0; if !(m.roughness.contents is NSImage) { m.roughness.contents = 0.45 }
        } }
        // Blender writes clear glass to USD as something that can't be seen at all.
        r.enumerateHierarchy { n, _ in for m in n.geometry?.materials ?? [] { if let k = m.transparent.contents as? NSNumber, k.doubleValue < 0.05 { m.transparent.contents = nil; let c = m.diffuse.contents; glass(m, c.flatMap { CFGetTypeID($0 as CFTypeRef) == CGColor.typeID ? ($0 as! CGColor) : ($0 as? NSColor)?.cgColor } ?? CGColor(gray: 1, alpha: 1)) } } }
    }

    /// Reads the .mtl file beside an OBJ. macOS takes its ambient colour for a glow, which turns everything white.
    private static func paint(_ r: SCNNode, _ url: URL) {
        guard let t = try? String(contentsOf: url, encoding: .utf8) else { return }
        let folder = url.deletingLastPathComponent(); var all: [String: [String: String]] = [:], now = ""
        for l in t.split(whereSeparator: \.isNewline).prefix(200) where l.hasPrefix("mtllib ") {
            let u = folder.appendingPathComponent(l.dropFirst(7).trimmingCharacters(in: .whitespaces)).standardizedFileURL
            guard u.path.hasPrefix(folder.standardizedFileURL.path + "/"), let m = try? String(contentsOf: u, encoding: .utf8) else { continue }
            for x in m.split(whereSeparator: \.isNewline) { let p = x.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1).map(String.init); guard p.count == 2 else { continue }; if p[0] == "newmtl" { now = p[1] } else { all[now, default: [:]][p[0]] = p[1] } }
        }
        r.enumerateHierarchy { n, _ in for m in n.geometry?.materials ?? [] {
            m.emission.contents = NSColor.black
            guard let d = m.name.flatMap({ all[$0] }) else { continue }
            func three(_ k: String) -> [Float]? { let v = (d[k] ?? "").split(separator: " ").compactMap { Float($0) }; return v.count >= 3 ? v : nil }
            func one(_ k: String) -> Double? { d[k].flatMap { Double($0.trimmingCharacters(in: .whitespaces)) } }
            if let c = three("Kd") { m.diffuse.contents = GLTF.colour(c) }; if let c = three("Ke") { m.emission.contents = GLTF.colour(c.map { min($0, 1) }) }
            // Blender turns roughness into this shine number, and this turns it back.
            m.roughness.contents = one("Pr") ?? one("Ns").map { 1 - (min(max($0, 0), 1000) / 1000).squareRoot() } ?? 0.5; m.metalness.contents = one("Pm") ?? 0
            if let f = d["map_Kd"].map({ folder.appendingPathComponent($0.trimmingCharacters(in: .whitespaces)).standardizedFileURL }), f.path.hasPrefix(folder.standardizedFileURL.path + "/"), let i = NSImage(contentsOf: f) { m.diffuse.contents = i; m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat }
            if let a = one("d"), a < 0.99 { m.transparency = CGFloat(a); m.blendMode = .alpha }
        } }
    }

    /// Clear at the middle, brighter towards the edges, with reflections on top. There's no scene behind it to bend, so what's behind shows through straight.
    static func glass(_ m: SCNMaterial, _ tint: CGColor) {
        let c = tint.converted(to: CGColorSpace(name: CGColorSpace.linearSRGB)!, intent: .defaultIntent, options: nil)?.components ?? [1, 1, 1]
        m.lightingModel = .physicallyBased; m.diffuse.contents = NSColor.black; m.multiply.contents = NSColor.white; m.metalness.contents = 0; m.transparency = 1; m.transparencyMode = .aOne; m.blendMode = .alpha; m.isDoubleSided = false; m.writesToDepthBuffer = true
        m.shaderModifiers = [.fragment: String(format: """
        #pragma transparent
        #pragma body
        float edge = 0.14 + 0.6 * pow(1.0 - saturate(dot(normalize(_surface.normal), normalize(_surface.view))), 3.0);
        float3 shine = _output.color.rgb;
        _output.color = float4(shine + float3(%.4f, %.4f, %.4f) * edge * 0.75, saturate(edge + max(shine.r, max(shine.g, shine.b)) * 0.8));
        """, Double(c[0]), Double(c.count > 2 ? c[1] : c[0]), Double(c.count > 2 ? c[2] : c[0]))]
    }

    /// Centres the model and scales it to a ball one unit in radius, through its whole animation, so turning it never pushes it out of its square.
    private func frame(_ name: String) throws {
        var all: [SIMD3<Float>] = [], low = Float.infinity
        let shapes = Self.shapes(body), up = simd_float4x4(body.simdOrientation)
        for k in 0..<(length > 0 ? 12 : 1) {
            pose(length * Double(k) / 12)
            if gltf == nil, length > 0 { renderer.sceneTime = length * Double(k) / 12; renderer.update(atTime: length * Double(k) / 12) }
            /// glTF parts are moved by hand. The others are moved by SceneKit, which keeps where they are now apart from where they started.
            func place(_ n: SCNNode) -> simd_float4x4 { gltf != nil || length == 0 ? n.simdWorldTransform : n.presentation.simdWorldTransform }
            let home = up * place(body).inverse
            for s in shapes {
                let bones = s.bones.map { zip($0, s.binds).map { home * place($0) * $1 } }, m = home * place(s.node)
                for (i, p) in s.points.enumerated() {
                    var q = SIMD4<Float>.zero
                    if let bones { for c in 0..<4 { q += bones[min(s.joints[i][c], bones.count - 1)] * SIMD4(p, 1) * s.weights[i][c] } } else { q = m * SIMD4(p, 1) }
                    if q.x.isFinite, q.y.isFinite, q.z.isFinite { all.append(SIMD3(q.x, q.y, q.z)); low = min(low, q.y) }
                }
            }
        }
        guard let first = all.first else { throw ManiaicError("\(name) has nothing in it to show.") }
        // The middle of the box around it, moved a little at a time towards the farthest point: close to the smallest ball that holds it all.
        var lo = first, hi = first; for p in all { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        var c = (lo + hi) / 2
        for k in 1...60 { let far = all.max { simd_distance_squared($0, c) < simd_distance_squared($1, c) }!; c += (far - c) / Float(k + 8) * 0.5 }
        let r = all.map { simd_distance($0, c) }.max()!; guard r.isFinite, r > 0 else { throw ManiaicError("\(name) has nothing in it to show.") }
        body.simdScale = SIMD3(repeating: 1 / r); body.simdPosition = -c / r; floor.simdPosition = SIMD3(0, (low - c.y) / r - 0.002, 0)
        pose(0)
    }

    private struct Shape { let node: SCNNode, points: [SIMD3<Float>], bones: [SCNNode]?, binds: [simd_float4x4], joints: [SIMD4<Int>], weights: [SIMD4<Float>] }
    /// About two thousand points from every mesh, with the bones that move them.
    private static func shapes(_ r: SCNNode) -> [Shape] {
        func read(_ s: SCNGeometrySource, _ i: Int) -> SIMD4<Float> {
            var o = SIMD4<Float>.zero; let at = s.dataOffset + i * s.dataStride, w = s.bytesPerComponent; guard at + min(4, s.componentsPerVector) * w <= s.data.count else { return o }
            s.data.withUnsafeBytes { p in for c in 0..<min(4, s.componentsPerVector) { let q = at + c * w; o[c] = s.usesFloatComponents ? (w == 4 ? p.loadUnaligned(fromByteOffset: q, as: Float.self) : w == 8 ? Float(p.loadUnaligned(fromByteOffset: q, as: Double.self)) : Float(p.loadUnaligned(fromByteOffset: q, as: Float16.self))) : w == 1 ? Float(p[q]) : w == 2 ? Float(p.loadUnaligned(fromByteOffset: q, as: UInt16.self)) : Float(p.loadUnaligned(fromByteOffset: q, as: UInt32.self)) } }
            return o
        }
        var out: [Shape] = []
        r.enumerateHierarchy { n, _ in
            guard let g = n.geometry, let v = g.sources(for: .vertex).first, v.vectorCount > 0 else { return }
            var pick = Array(stride(from: 0, to: v.vectorCount, by: max(1, v.vectorCount / 2000)))
            if pick.count < v.vectorCount {   // the points that stick out most always count
                let ways: [SIMD3<Float>] = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [1, 1, 0], [1, -1, 0], [1, 0, 1], [1, 0, -1], [0, 1, 1], [0, 1, -1], [1, 1, 1], [1, 1, -1], [1, -1, 1], [-1, 1, 1]]
                var top = ways.map { _ in (-Float.infinity, 0) }, low = ways.map { _ in (Float.infinity, 0) }
                for i in 0..<v.vectorCount { let q = read(v, i), p = SIMD3(q.x, q.y, q.z); for (k, w) in ways.enumerated() { let d = simd_dot(p, w); if d > top[k].0 { top[k] = (d, i) }; if d < low[k].0 { low[k] = (d, i) } } }
                pick += (top + low).map(\.1)
            }
            let pts = pick.map { let q = read(v, $0); return SIMD3(q.x, q.y, q.z) }
            if let s = n.skinner, let binds = s.boneInverseBindTransforms, s.boneWeights.vectorCount >= v.vectorCount, s.boneIndices.vectorCount >= v.vectorCount {
                let base = simd_float4x4(s.baseGeometryBindTransform)
                out.append(Shape(node: n, points: pts, bones: s.bones, binds: binds.map { simd_float4x4($0.scnMatrix4Value) * base }, joints: pick.map { let j = read(s.boneIndices, $0); return SIMD4(Int(j.x), Int(j.y), Int(j.z), Int(j.w)) }, weights: pick.map { read(s.boneWeights, $0) }))
            } else { out.append(Shape(node: n, points: pts, bones: nil, binds: [], joints: [], weights: [])) }
        }
        return out
    }

    private func light() {
        let l = SCNLight(); l.type = .directional; l.castsShadow = true; l.shadowMode = .forward; l.shadowSampleCount = 32; l.shadowRadius = 9; l.shadowMapSize = CGSize(width: 2048, height: 2048)
        l.automaticallyAdjustsShadowProjection = false; l.orthographicScale = 1.7; l.zNear = 0.1; l.zFar = 8; l.shadowBias = 2; sun.light = l
        // Only the shadow on the ground is drawn, never the ground.
        let p = SCNCylinder(radius: 1.12, height: 0.001), m = SCNMaterial(); p.radialSegmentCount = 96; m.lightingModel = .shadowOnly; m.isDoubleSided = false; p.materials = [m]
        // A long shadow fades out before the edge of the square cuts it off.
        m.shaderModifiers = [.fragment: """
        #pragma transparent
        #pragma body
        float out = length((scn_node.inverseModelViewTransform * float4(_surface.position, 1.0)).xz);
        _output.color *= 1.0 - smoothstep(0.72, 1.1, out);
        """]
        let n = SCNNode(geometry: p); n.castsShadow = false; floor.addChildNode(n)
    }

    /// The animations a look asks for, and how long they last.
    private func plan(_ l: ModelLook) -> (Set<Int>, Double) {
        guard let g = gltf else { return ([], length) }
        if let w = l.animation, let k = g.clips.firstIndex(where: { $0.name == w && $0.length > 0 }) { return ([k], g.clips[k].length) }
        return (g.together, length)
    }
    private func pose(_ t: Double, _ on: Set<Int>? = nil) { if let g = gltf { g.pose(at: t, on ?? g.together) } }

    // MARK: Drawing

    /// The model on a clear square, `side` pixels across. `yaw` and `pitch` are in degrees.
    func image(at t: Double, yaw: Double, pitch: Double, _ look: ModelLook, side: Int) -> CIImage? {
        lock.lock(); defer { lock.unlock() }
        let now = t + look.from, (on, long) = plan(look), own = look.plays && long > 0 ? max(0, now * look.pace).truncatingRemainder(dividingBy: long) : 0
        let round = yaw + look.spin * now, px = min(max(side, 16), 4096)
        let key = String(format: "%.4f %.4f %.4f %d %.3f %.3f %.3f %@ %@ %d %@", round.truncatingRemainder(dividingBy: 360), pitch, own, px, look.brightness, look.lightTurn, look.lens, look.light.rawValue, look.finish.rawValue, look.shadow ? 1 : 0, look.animation ?? "")
        if let last, last.key == key { return last.image }
        SCNTransaction.begin(); SCNTransaction.disableActions = true
        pose(own, on); wear(look.finish)
        tip.simdOrientation = simd_quatf(angle: Float(pitch * .pi / 180), axis: SIMD3(1, 0, 0)); turn.simdOrientation = simd_quatf(angle: Float(round * .pi / 180), axis: SIMD3(0, 1, 0))
        let fov = min(max(look.lens, 8), 100), away = 1 / (sin(fov / 2 * .pi / 180) * Self.fills)
        camera.simdPosition = SIMD3(0, 0, Float(away)); camera.camera!.fieldOfView = fov; camera.camera!.zNear = max(0.01, away - 1.6); camera.camera!.zFar = away + 1.6
        let s = Lights.of(look.light), a = look.lightTurn * .pi / 180
        scene.lightingEnvironment.contents = s.around; scene.lightingEnvironment.intensity = s.fill * look.brightness; scene.lightingEnvironment.contentsTransform = SCNMatrix4MakeTranslation(CGFloat(look.lightTurn / 360), 0, 0); scene.lightingEnvironment.wrapS = .repeat
        let from = simd_normalize(SIMD3<Float>(Float(sin(a + s.side)) * 0.6, 1.25, Float(cos(a + s.side)) * 0.6))
        sun.simdPosition = from * 4; sun.simdLook(at: .zero, up: SIMD3(0, 0, -1), localFront: SIMD3(0, 0, -1))
        sun.light!.intensity = s.sun * look.brightness; sun.light!.color = s.tone; sun.light!.shadowColor = NSColor(white: 0, alpha: s.shade)
        floor.isHidden = !look.shadow || pitch < -0.5
        SCNTransaction.commit(); SCNTransaction.flush()
        guard let i = draw(px, own) else { return nil }
        last = (key, i); return i
    }

    private func wear(_ f: ModelLook.Finish) {
        guard f != worn else { return }; worn = f
        guard f != .original else { for (g, m) in own { g.materials = m }; return }
        let m = SCNMaterial(); m.lightingModel = .physicallyBased; m.isDoubleSided = true
        func set(_ c: NSColor, _ metal: Double, _ rough: Double) { m.diffuse.contents = c; m.metalness.contents = metal; m.roughness.contents = rough }
        switch f {
        case .clay: set(NSColor(srgbRed: 0.86, green: 0.83, blue: 0.79, alpha: 1), 0, 0.85)
        case .chrome: set(NSColor(white: 0.95, alpha: 1), 1, 0.06)
        case .gold: set(NSColor(srgbRed: 1, green: 0.78, blue: 0.34, alpha: 1), 1, 0.2)
        case .glass: m.roughness.contents = 0.03; Self.glass(m, CGColor(srgbRed: 0.8, green: 0.92, blue: 1, alpha: 1))
        case .original: break
        }
        for (g, was) in own {
            g.materials = was.map { w in guard w.normal.contents != nil, f != .glass, let c = m.copy() as? SCNMaterial else { return m }; c.normal.contents = w.normal.contents; c.normal.intensity = w.normal.intensity; c.normal.mappingChannel = w.normal.mappingChannel; c.normal.contentsTransform = w.normal.contentsTransform; c.normal.wrapS = w.normal.wrapS; c.normal.wrapT = w.normal.wrapT; return c }
        }
    }

    private var smooth: MTLTexture?, near: MTLTexture?
    private func draw(_ px: Int, _ t: Double) -> CIImage? {
        let dev = queue.device
        func make(_ f: MTLPixelFormat, _ samples: Int, _ keep: Bool) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: px, height: px, mipmapped: false)
            d.textureType = samples > 1 ? .type2DMultisample : .type2D; d.sampleCount = samples; d.usage = keep ? [.renderTarget, .shaderRead] : .renderTarget; d.storageMode = .private
            return dev.makeTexture(descriptor: d)
        }
        if smooth?.width != px { smooth = make(.rgba16Float, 4, false); near = make(.depth32Float, 4, false) }
        // Each picture gets its own texture, as Core Image may still be reading the one before.
        guard let smooth, let near, let out = make(.rgba16Float, 1, true), let b = queue.makeCommandBuffer() else { return nil }
        let p = MTLRenderPassDescriptor()
        p.colorAttachments[0].texture = smooth; p.colorAttachments[0].resolveTexture = out; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].storeAction = .multisampleResolve; p.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        p.depthAttachment.texture = near; p.depthAttachment.loadAction = .clear; p.depthAttachment.storeAction = .dontCare; p.depthAttachment.clearDepth = renderer.usesReverseZ ? 0 : 1
        renderer.sceneTime = t
        renderer.render(atTime: t, viewport: CGRect(x: 0, y: 0, width: px, height: px), commandBuffer: b, passDescriptor: p)
        b.commit(); b.waitUntilCompleted()
        guard b.status == .completed else { return nil }
        // Metal counts rows from the top, Core Image from the bottom.
        return CIImage(mtlTexture: out, options: [.colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!])?.oriented(.downMirrored)
    }

    /// A small picture of it for the panels, on clear.
    public func poster(_ side: Int = 512, yaw: Double = -28, pitch: Double = 14) -> CGImage? {
        image(at: 0, yaw: yaw, pitch: pitch, ModelLook(), side: side).flatMap { Renderer.ctx.createCGImage($0, from: $0.extent) }
    }
}

/// The light around a model: soft boxes painted on the inside of a ball, which shiny surfaces reflect.
private struct Lights {
    let around: CGImage, fill: Double, sun: Double, side: Double, tone: NSColor, shade: Double
    private static let kept: [ModelLook.Light: Lights] = Dictionary(uniqueKeysWithValues: ModelLook.Light.allCases.map { ($0, make($0)) })
    static func of(_ l: ModelLook.Light) -> Lights { kept[l]! }

    /// Each box: where it is around and up (degrees), how wide and tall, how soft, and its colour and strength.
    private typealias Box = (at: Double, up: Double, w: Double, h: Double, soft: Double, r: Double, g: Double, b: Double)
    private static func make(_ l: ModelLook.Light) -> Lights {
        switch l {
        case .studio: Lights(around: paint([(-55, 35, 38, 50, 10, 5, 5, 5.2), (70, 20, 22, 60, 8, 2.6, 2.7, 3), (0, 88, 90, 22, 14, 3, 3, 3), (180, 25, 60, 30, 14, 2.4, 2.4, 2.6)], top: (0.5, 0.52, 0.56), low: (0.13, 0.13, 0.14)), fill: 0.55, sun: 420, side: -0.7, tone: .white, shade: 0.5)
        case .soft: Lights(around: paint([(0, 80, 140, 40, 40, 2, 2, 2)], top: (1.05, 1.06, 1.1), low: (0.55, 0.54, 0.52)), fill: 0.62, sun: 180, side: -0.3, tone: .white, shade: 0.34)
        case .sunset: Lights(around: paint([(-75, 9, 26, 16, 9, 22, 9.5, 3), (-75, 14, 110, 26, 30, 2.2, 0.9, 0.5), (110, 30, 80, 50, 40, 0.3, 0.4, 0.9)], top: (0.22, 0.27, 0.55), low: (0.2, 0.11, 0.09)), fill: 0.7, sun: 560, side: -1.25, tone: NSColor(srgbRed: 1, green: 0.72, blue: 0.45, alpha: 1), shade: 0.55)
        case .neon: Lights(around: paint([(-80, 10, 26, 110, 8, 9, 0.5, 5.5), (80, 10, 26, 110, 8, 0.3, 4.2, 9.5), (180, 60, 60, 20, 12, 2.2, 0.6, 5)], top: (0.05, 0.04, 0.12), low: (0.05, 0.03, 0.09)), fill: 0.7, sun: 90, side: 0, tone: NSColor(srgbRed: 0.8, green: 0.75, blue: 1, alpha: 1), shade: 0.6)
        case .dark: Lights(around: paint([(-115, 30, 24, 70, 7, 10, 10, 10.5), (125, 15, 12, 90, 6, 4, 4.2, 4.6)], top: (0.03, 0.03, 0.035), low: (0.015, 0.015, 0.015)), fill: 0.7, sun: 260, side: -1.5, tone: .white, shade: 0.7)
        }
    }

    private static func paint(_ boxes: [Box], top: (Double, Double, Double), low: (Double, Double, Double)) -> CGImage {
        let w = 512, h = 256; var p = [Float](repeating: 1, count: w * h * 4)
        func edge(_ d: Double, _ half: Double, _ soft: Double) -> Double { let x = min(max((half + soft - d) / (2 * soft), 0), 1); return x * x * (3 - 2 * x) }
        for y in 0..<h {
            let up = 90 - (Double(y) + 0.5) / Double(h) * 180, k = min(max((up + 25) / 70, 0), 1), s = k * k * (3 - 2 * k)
            for x in 0..<w {
                let round = (Double(x) + 0.5) / Double(w) * 360 - 180
                var c = (low.0 + (top.0 - low.0) * s, low.1 + (top.1 - low.1) * s, low.2 + (top.2 - low.2) * s)
                for b in boxes { var d = abs(round - b.at); d = min(d, 360 - d) * cos(up * .pi / 180); let a = edge(d, b.w / 2, b.soft) * edge(abs(up - b.up), b.h / 2, b.soft); c.0 += b.r * a; c.1 += b.g * a; c.2 += b.b * a }
                let i = (y * w + x) * 4; p[i] = Float(c.0); p[i + 1] = Float(c.1); p[i + 2] = Float(c.2)
            }
        }
        let d = p.withUnsafeBytes { Data($0) }
        return CGImage(width: w, height: h, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: w * 16, space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: CGDataProvider(data: d as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
}

/// Blender's own files, and the formats only Blender can read here. Blender does the translating, if it's on this Mac.
public enum Blender {
    static let types: Set<String> = ["blend", "fbx"]
    /// Where Blender is, if it's here.
    public static func path() -> String? {
        if let p = ProcessInfo.processInfo.environment["MANIAIC_BLENDER"] { return FileManager.default.isExecutableFile(atPath: p) ? p : nil }
        let apps = [NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.blenderfoundation.blender"), URL(fileURLWithPath: "/Applications/Blender.app"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Blender.app")]
        return apps.compactMap { $0?.appendingPathComponent("Contents/MacOS/Blender").path }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The file itself, or a GLB that Blender makes from it. Made again only when the file changes.
    static func readable(_ url: URL, always: Bool = false) throws -> URL {
        let kind = url.pathExtension.lowercased(); guard always || types.contains(kind) else { return url }
        guard let app = path() else { throw ManiaicError("Opening \(kind == "blend" ? "a .blend file" : "an FBX file") needs Blender on this Mac. It's free from blender.org. Or export the model from Blender as glTF (.glb) and add that.") }
        let out = try Derived.url(SourceClip(path: url.path, name: url.lastPathComponent, duration: 0), "model 4", "glb")
        if FileManager.default.fileExists(atPath: out.path) { return out }
        let tmp = Analysis.tempFile("glb"); defer { try? FileManager.default.removeItem(at: tmp) }
        // Paths go in as arguments, never as part of the program. Scripts inside the file don't run.
        let program = """
        import bpy, sys
        src, out = sys.argv[sys.argv.index('--') + 1:][:2]
        if src.lower().endswith('.fbx'):
            for o in list(bpy.data.objects): bpy.data.objects.remove(o)
            (bpy.ops.wm.fbx_import if hasattr(bpy.ops.wm, 'fbx_import') else bpy.ops.import_scene.fbx)(filepath=src)
            # An FBX holds every motion once for each object. Each object plays the one named after it, and the film ends when they do.
            end = 1
            for o in bpy.data.objects:
                for d in (o, getattr(o.data, 'shape_keys', None)):
                    a = d and d.animation_data
                    if not a or not a.action: continue
                    if not a.action.name.split('|')[-1].startswith(o.name):
                        own = [x for x in bpy.data.actions if x.name.startswith(o.name + '|') and x.name.split('|')[-1].startswith(o.name)]
                        if own:
                            a.action = own[0]
                            if hasattr(a, 'action_slot') and not a.action_slot and len(a.action_suitable_slots): a.action_slot = a.action_suitable_slots[0]
                    end = max(end, int(a.action.frame_range[1] + 0.5))
            bpy.context.scene.frame_start, bpy.context.scene.frame_end = 1, end
        elif not src.lower().endswith('.blend'):
            for o in list(bpy.data.objects): bpy.data.objects.remove(o)
            bpy.ops.wm.usd_import(filepath=src)
            try:
                from pxr import Usd
                bpy.context.scene.render.fps = max(1, round(Usd.Stage.Open(src).GetTimeCodesPerSecond()))
            except Exception: pass
        else:
            bpy.ops.wm.open_mainfile(filepath=src, load_ui=False, use_scripts=False)
        keys = any(getattr(o.data, 'shape_keys', None) for o in bpy.context.scene.objects)
        bpy.ops.export_scene.gltf(filepath=out, export_format='GLB', export_apply=not keys, export_yup=True, use_renderable=True, export_animation_mode='SCENE', export_cameras=False, export_lights=False)
        """
        let p = Process(); p.executableURL = URL(fileURLWithPath: app)
        p.arguments = ["--background", "--factory-startup", "--disable-autoexec", "-noaudio", "--python-exit-code", "3", "--python-expr", program, "--", url.path, tmp.path]
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0); p.terminationHandler = { _ in done.signal() }
        try p.run()
        guard done.wait(timeout: .now() + 300) == .success else { p.terminate(); throw ManiaicError("Blender took more than five minutes with \(url.lastPathComponent). Export it from Blender as glTF (.glb) and add that.") }
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: tmp.path) else { throw ManiaicError("Blender couldn't open \(url.lastPathComponent). It may have been saved by a newer version of Blender.") }
        try? FileManager.default.moveItem(at: tmp, to: out)
        return out
    }
}
