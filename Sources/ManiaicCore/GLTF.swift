import Foundation
import ImageIO
import SceneKit
import simd

/// Reads glTF 2.0 (.glb and .gltf), the format Blender exports by default. macOS has no reader of its own.
/// Covers meshes, materials, textures, skeletons, shape keys and animation.
final class GLTF {
    let root = SCNNode()
    /// Its animations, in the file's order, and how long each lasts.
    private(set) var clips: [(name: String, length: Double)] = []

    /// Its shape keys that have names.
    private(set) var shapes: [(SCNMorpher, Int, String)] = []

    private typealias Obj = [String: Any]
    private let json: Obj, folder: URL
    private var buffers: [Data] = [], nodes: [SCNNode] = [], images: [Int: CGImage] = [:], materials: [Int: SCNMaterial] = [:]
    private var channels: [Channel] = []

    fileprivate struct Channel {
        enum What { case move, turn, size, shape }
        var clip: Int, node: SCNNode, what: What, times: [Float], values: [Float], width: Int, step: Bool, cubic: Bool
        /// Meshes that take the shape key weights.
        var morphs: [SCNMorpher] = []
    }

    static func open(_ url: URL) throws -> GLTF {
        do { return try GLTF(url) } catch let e as ManiaicError { throw e } catch { throw ManiaicError("\(url.lastPathComponent) can't be read as a 3D model. \(error.localizedDescription)") }
    }

    private init(_ url: URL) throws {
        folder = url.deletingLastPathComponent()
        let d = try Data(contentsOf: url, options: .mappedIfSafe)
        func bad(_ s: String) -> ManiaicError { ManiaicError("\(url.lastPathComponent) \(s)") }
        var text = d, inside: Data?
        if d.count > 20, d.word(0) == 0x46546C67 {   // "glTF"
            guard d.word(4) == 2 else { throw bad("is an old kind of glTF. Export it again from a current version of Blender.") }
            var at = 12; text = Data()
            while at + 8 <= d.count {
                let n = Int(d.word(at)), kind = d.word(at + 4); guard n >= 0, at + 8 + n <= d.count else { throw bad("is cut short. Export it again.") }
                let part = d.subdata(in: (d.startIndex + at + 8)..<(d.startIndex + at + 8 + n))
                if kind == 0x4E4F534A { text = part } else if kind == 0x004E4942, inside == nil { inside = part }
                at += 8 + n
            }
        }
        guard let j = try JSONSerialization.jsonObject(with: text) as? Obj else { throw bad("isn't a glTF file.") }
        json = j
        let need = Set(j["extensionsRequired"] as? [String] ?? [])
        if need.contains("KHR_draco_mesh_compression") || need.contains("EXT_meshopt_compression") { throw bad("is compressed in a way MANIAIC can't read. In Blender's export window, switch off Compression.") }
        if need.contains("KHR_texture_basisu") { throw bad("has KTX2 pictures, which MANIAIC can't read. Export it with PNG or JPEG pictures.") }
        for b in list("buffers") {
            if let u = b["uri"] as? String { buffers.append(try Self.fetch(u, folder)) } else { guard let inside else { throw bad("is missing its data.") }; buffers.append(inside) }
        }
        nodes = list("nodes").map { n in
            let s = SCNNode(); s.name = n["name"] as? String
            if let m = floats(n["matrix"]), m.count == 16 { s.simdTransform = simd_float4x4(SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]), SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15])) }
            if let t = floats(n["translation"]), t.count == 3 { s.simdPosition = SIMD3(t[0], t[1], t[2]) }
            if let r = floats(n["rotation"]), r.count == 4 { s.simdOrientation = simd_quatf(ix: r[0], iy: r[1], iz: r[2], r: r[3]) }
            if let k = floats(n["scale"]), k.count == 3 { s.simdScale = SIMD3(k[0], k[1], k[2]) }
            return s
        }
        var hasParent: Set<Int> = []
        for (i, n) in list("nodes").enumerated() { for c in n["children"] as? [Int] ?? [] where nodes.indices.contains(c) && c != i && hasParent.insert(c).inserted { nodes[i].addChildNode(nodes[c]) } }
        let scenes = list("scenes"), first = json["scene"] as? Int ?? 0
        let tops = scenes.indices.contains(first) ? scenes[first]["nodes"] as? [Int] ?? [] : nodes.indices.filter { !hasParent.contains($0) }
        for t in tops where nodes.indices.contains(t) { root.addChildNode(nodes[t]) }
        var morphs: [Int: [SCNMorpher]] = [:]
        for (i, n) in list("nodes").enumerated() { if let m = n["mesh"] as? Int, nodes[i].isUnder(root) { morphs[i] = try mesh(m, on: i, skin: n["skin"] as? Int, weights: floats(n["weights"])) } }
        try animations(morphs)
    }

    // MARK: Data

    private func list(_ k: String) -> [Obj] { json[k] as? [Obj] ?? [] }
    private func floats(_ v: Any?) -> [Float]? { (v as? [NSNumber])?.map(\.floatValue) }
    private static func fetch(_ uri: String, _ folder: URL) throws -> Data {
        if uri.hasPrefix("data:") { guard let c = uri.firstIndex(of: ","), let d = Data(base64Encoded: String(uri[uri.index(after: c)...])) else { throw ManiaicError("Part of this model can't be read.") }; return d }
        // Only files beside the model. A model from the internet shouldn't be able to point anywhere else.
        let name = uri.removingPercentEncoding ?? uri, u = folder.appendingPathComponent(name).standardizedFileURL
        guard !name.contains("://"), u.path.hasPrefix(folder.standardizedFileURL.path + "/") else { throw ManiaicError("This model points to a file outside its own folder, so it wasn't opened.") }
        guard let d = try? Data(contentsOf: u) else { throw ManiaicError("This model needs \(name), which isn't beside it. Exporting as .glb keeps everything in one file.") }
        return d
    }

    /// Any accessor as floats, with whole numbers scaled when the file says so.
    private func read(_ i: Int?) throws -> (v: [Float], width: Int, count: Int) {
        let all = list("accessors")
        guard let i, all.indices.contains(i) else { throw ManiaicError("Part of this model is missing.") }
        let a = all[i], n = a["count"] as? Int ?? 0, kind = a["componentType"] as? Int ?? 5126, unit = a["normalized"] as? Bool ?? false
        let w = ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT2": 4, "MAT3": 9, "MAT4": 16][a["type"] as? String ?? ""] ?? 1
        guard n >= 0, n < 200_000_000 else { throw ManiaicError("Part of this model is damaged.") }
        var out = [Float](repeating: 0, count: n * w)
        if let v = a["bufferView"] as? Int { try pour(v, a["byteOffset"] as? Int ?? 0, kind, unit, w, n) { k, x in out[k] = x } }
        if let s = a["sparse"] as? Obj, let c = s["count"] as? Int, let ii = s["indices"] as? Obj, let vv = s["values"] as? Obj, let iv = ii["bufferView"] as? Int, let v = vv["bufferView"] as? Int {
            var at = [Int](repeating: 0, count: max(0, c))
            try pour(iv, ii["byteOffset"] as? Int ?? 0, ii["componentType"] as? Int ?? 5125, false, 1, c) { k, x in at[k] = Int(x) }
            try pour(v, vv["byteOffset"] as? Int ?? 0, kind, unit, w, c) { k, x in let p = at[k / w] * w + k % w; if out.indices.contains(p) { out[p] = x } }
        }
        return (out, w, n)
    }
    private func pour(_ view: Int, _ from: Int, _ kind: Int, _ unit: Bool, _ w: Int, _ n: Int, _ put: (Int, Float) -> Void) throws {
        let (d, base, stride) = try raw(view), size = [5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4][kind] ?? 4, step = stride ?? size * w
        guard n > 0 else { return }
        guard from >= 0, step > 0, base + from + (n - 1) * step + size * w <= d.count else { throw ManiaicError("Part of this model is damaged.") }
        d.withUnsafeBytes { p in
            for k in 0..<n { for c in 0..<w {
                let o = base + from + k * step + c * size, x: Float
                switch kind {
                case 5120: let v = Float(p.loadUnaligned(fromByteOffset: o, as: Int8.self)); x = unit ? max(v / 127, -1) : v
                case 5121: let v = Float(p.loadUnaligned(fromByteOffset: o, as: UInt8.self)); x = unit ? v / 255 : v
                case 5122: let v = Float(p.loadUnaligned(fromByteOffset: o, as: Int16.self)); x = unit ? max(v / 32767, -1) : v
                case 5123: let v = Float(p.loadUnaligned(fromByteOffset: o, as: UInt16.self)); x = unit ? v / 65535 : v
                case 5125: x = Float(p.loadUnaligned(fromByteOffset: o, as: UInt32.self))
                default: x = p.loadUnaligned(fromByteOffset: o, as: Float.self)
                }
                put(k * w + c, x)
            } }
        }
    }
    private func raw(_ view: Int) throws -> (Data, Int, Int?) {
        let v = list("bufferViews"); guard v.indices.contains(view), let b = v[view]["buffer"] as? Int, buffers.indices.contains(b) else { throw ManiaicError("Part of this model is missing.") }
        return (buffers[b], v[view]["byteOffset"] as? Int ?? 0, v[view]["byteStride"] as? Int)
    }
    /// Triangle corners. Read whole, because a float can't count past 16 million.
    private func corners(_ i: Int) throws -> [UInt32] {
        let a = list("accessors"); guard a.indices.contains(i), let v = a[i]["bufferView"] as? Int, let n = a[i]["count"] as? Int, n >= 0 else { throw ManiaicError("Part of this model is missing.") }
        let (d, base, _) = try raw(v), o = base + (a[i]["byteOffset"] as? Int ?? 0), kind = a[i]["componentType"] as? Int ?? 5125, size = kind == 5121 ? 1 : kind == 5123 ? 2 : 4
        guard o >= 0, o + n * size <= d.count else { throw ManiaicError("Part of this model is damaged.") }
        return d.withUnsafeBytes { p in (0..<n).map { k in kind == 5121 ? UInt32(p[o + k]) : kind == 5123 ? UInt32(p.loadUnaligned(fromByteOffset: o + k * 2, as: UInt16.self)) : p.loadUnaligned(fromByteOffset: o + k * 4, as: UInt32.self) } }
    }

    // MARK: Meshes

    private func mesh(_ m: Int, on i: Int, skin: Int?, weights: [Float]?) throws -> [SCNMorpher] {
        let all = list("meshes"); guard all.indices.contains(m) else { return [] }
        var morphs: [SCNMorpher] = []; let start = weights ?? floats(all[m]["weights"])
        for p in all[m]["primitives"] as? [Obj] ?? [] {
            let at = p["attributes"] as? Obj ?? [:], mode = p["mode"] as? Int ?? 4
            guard (4...6).contains(mode), let pos = at["POSITION"] as? Int else { continue }   // points and lines aren't drawn
            let v = try read(pos); guard v.count > 0, v.width == 3 else { continue }
            var idx = try (p["indices"] as? Int).map(corners) ?? (0..<UInt32(v.count)).map { $0 }
            if mode == 5 { idx = idx.count < 3 ? [] : (0..<(idx.count - 2)).flatMap { $0 % 2 == 0 ? [idx[$0], idx[$0 + 1], idx[$0 + 2]] : [idx[$0 + 1], idx[$0], idx[$0 + 2]] } }
            if mode == 6 { idx = idx.count < 3 ? [] : (1..<(idx.count - 1)).flatMap { [idx[0], idx[$0], idx[$0 + 1]] } }
            idx.removeLast(idx.count % 3)
            guard !idx.isEmpty, idx.allSatisfy({ $0 < v.count }) else { throw ManiaicError("Part of this model is damaged.") }
            var src = [Self.source(v.v, 3, .vertex)]
            let normals = try (at["NORMAL"] as? Int).map { try read($0).v } ?? Self.normals(v.v, idx)
            src.append(Self.source(normals, 3, .normal))
            for k in 0..<4 { if let a = at["TEXCOORD_\(k)"] as? Int { src.append(Self.source(try read(a).v, 2, .texcoord)) } }
            if let a = at["TANGENT"] as? Int { src.append(Self.source(try read(a).v, 4, .tangent)) }
            if let a = at["COLOR_0"] as? Int { let c = try read(a); src.append(Self.source(c.v, c.width, .color)) }
            let e = idx.withUnsafeBytes { SCNGeometryElement(data: Data($0), primitiveType: .triangles, primitiveCount: idx.count / 3, bytesPerIndex: 4) }
            let g = SCNGeometry(sources: src, elements: [e]); g.materials = [try material(p["material"] as? Int)]
            let n = SCNNode(geometry: g); n.name = all[m]["name"] as? String
            nodes[i].addChildNode(n)
            if let t = p["targets"] as? [Obj], !t.isEmpty {
                let mo = SCNMorpher(); mo.calculationMode = .additive; mo.unifiesNormals = false
                mo.targets = try t.map { x in
                    let d = try (x["POSITION"] as? Int).map { try read($0).v } ?? [Float](repeating: 0, count: v.v.count), dn = try (x["NORMAL"] as? Int).map { try read($0).v } ?? [Float](repeating: 0, count: v.v.count)
                    return SCNGeometry(sources: [Self.source(d, 3, .vertex), Self.source(dn, 3, .normal)], elements: [e])
                }
                for (k, w) in (start ?? []).enumerated() where k < mo.targets.count { mo.setWeight(CGFloat(w), forTargetAt: k) }
                n.morpher = mo; morphs.append(mo)
                for (k, w) in (((all[m]["extras"] as? Obj)?["targetNames"] as? [Any]) ?? []).enumerated() where k < mo.targets.count { if let w = w as? String { shapes.append((mo, k, w)) } }
            }
            if let s = skin, let j = at["JOINTS_0"] as? Int, let w = at["WEIGHTS_0"] as? Int { try bind(n, g, s, try read(j).v, try read(w).v, v.v) }
        }
        return morphs
    }

    private func bind(_ n: SCNNode, _ g: SCNGeometry, _ s: Int, _ j: [Float], _ w: [Float], _ v: [Float]) throws {
        let skins = list("skins"); guard skins.indices.contains(s) else { return }
        let joints = (skins[s]["joints"] as? [Int] ?? []).compactMap { nodes.indices.contains($0) ? nodes[$0] : nil }, count = v.count / 3
        guard !joints.isEmpty, j.count == count * 4, w.count == count * 4 else { return }
        var binds = [simd_float4x4](repeating: matrix_identity_float4x4, count: joints.count)
        if let a = skins[s]["inverseBindMatrices"] as? Int { let m = try read(a).v; for k in 0..<min(joints.count, m.count / 16) { let q = Array(m[(k * 16)..<(k * 16 + 16)]); binds[k] = simd_float4x4(SIMD4(q[0], q[1], q[2], q[3]), SIMD4(q[4], q[5], q[6], q[7]), SIMD4(q[8], q[9], q[10], q[11]), SIMD4(q[12], q[13], q[14], q[15])) } }
        var ws = w, js = [UInt16](repeating: 0, count: j.count)
        for k in 0..<count {   // weights that don't add up to one would pull the mesh towards the middle
            let t = ws[k * 4] + ws[k * 4 + 1] + ws[k * 4 + 2] + ws[k * 4 + 3]
            for c in 0..<4 { js[k * 4 + c] = UInt16(min(max(j[k * 4 + c], 0), Float(joints.count - 1))); if t > 0 { ws[k * 4 + c] /= t } else { ws[k * 4 + c] = c == 0 ? 1 : 0 } }
        }
        let bw = Self.source(ws, 4, .boneWeights), bi = js.withUnsafeBytes { SCNGeometrySource(data: Data($0), semantic: .boneIndices, vectorCount: count, usesFloatComponents: false, componentsPerVector: 4, bytesPerComponent: 2, dataOffset: 0, dataStride: 8) }
        let k = SCNSkinner(baseGeometry: g, bones: joints, boneInverseBindTransforms: binds.map { NSValue(scnMatrix4: SCNMatrix4($0)) }, boneWeights: bw, boneIndices: bi)
        k.skeleton = root; n.skinner = k
    }

    private static func source(_ v: [Float], _ w: Int, _ s: SCNGeometrySource.Semantic) -> SCNGeometrySource {
        v.withUnsafeBytes { SCNGeometrySource(data: Data($0), semantic: s, vectorCount: v.count / w, usesFloatComponents: true, componentsPerVector: w, bytesPerComponent: 4, dataOffset: 0, dataStride: w * 4) }
    }
    static func normals(_ v: [Float], _ idx: [UInt32]) -> [Float] {
        var n = [SIMD3<Float>](repeating: .zero, count: v.count / 3)
        func p(_ i: UInt32) -> SIMD3<Float> { let k = Int(i) * 3; return SIMD3(v[k], v[k + 1], v[k + 2]) }
        for t in stride(from: 0, to: idx.count - 2, by: 3) { let a = p(idx[t]), c = simd_cross(p(idx[t + 1]) - a, p(idx[t + 2]) - a); for k in 0..<3 { n[Int(idx[t + k])] += c } }
        return n.flatMap { x -> [Float] in let l = simd_length(x); return l > 0 ? [x.x / l, x.y / l, x.z / l] : [0, 1, 0] }
    }

    // MARK: Materials

    private func material(_ i: Int?) throws -> SCNMaterial {
        if let i, let m = materials[i] { return m }
        let m = SCNMaterial(), all = list("materials"), d = i.flatMap { all.indices.contains($0) ? all[$0] : nil } ?? [:], ext = d["extensions"] as? Obj ?? [:], pbr = d["pbrMetallicRoughness"] as? Obj ?? [:]
        m.name = d["name"] as? String; m.lightingModel = ext["KHR_materials_unlit"] != nil ? .constant : .physicallyBased
        let base = floats(pbr["baseColorFactor"]) ?? [1, 1, 1, 1], alpha = d["alphaMode"] as? String ?? "OPAQUE"
        m.metalness.contents = pbr["metallicFactor"] as? Double ?? 1; m.roughness.contents = pbr["roughnessFactor"] as? Double ?? 1
        if try use(pbr["baseColorTexture"], m.diffuse) { m.multiply.contents = Self.colour(base) } else { m.diffuse.contents = Self.colour(base) }
        // One picture holds both: roughness in green, metalness in blue.
        if try use(pbr["metallicRoughnessTexture"], m.metalness) {
            m.metalness.textureComponents = .blue; m.metalness.intensity = CGFloat(pbr["metallicFactor"] as? Double ?? 1)
            _ = try use(pbr["metallicRoughnessTexture"], m.roughness); m.roughness.textureComponents = .green; m.roughness.intensity = CGFloat(pbr["roughnessFactor"] as? Double ?? 1)
        }
        if try use(d["normalTexture"], m.normal) { m.normal.intensity = CGFloat((d["normalTexture"] as? Obj)?["scale"] as? Double ?? 1) }
        if try use(d["occlusionTexture"], m.ambientOcclusion) { m.ambientOcclusion.textureComponents = .red; m.ambientOcclusion.intensity = CGFloat((d["occlusionTexture"] as? Obj)?["strength"] as? Double ?? 1) }
        let glow = floats(d["emissiveFactor"]) ?? [0, 0, 0], power = (ext["KHR_materials_emissive_strength"] as? Obj)?["emissiveStrength"] as? Double ?? 1
        if glow.contains(where: { $0 > 0 }) { if try !use(d["emissiveTexture"], m.emission) { m.emission.contents = Self.colour(glow + [1]) }; m.emission.intensity = CGFloat(min(power, 20)) }
        // See-through glass is drawn as thin coloured glass, since there's no scene behind it to bend.
        let through = (ext["KHR_materials_transmission"] as? Obj)?["transmissionFactor"] as? Double ?? 0
        if let c = ext["KHR_materials_clearcoat"] as? Obj { m.clearCoat.contents = c["clearcoatFactor"] as? Double ?? 0; m.clearCoatRoughness.contents = c["clearcoatRoughnessFactor"] as? Double ?? 0 }
        m.isDoubleSided = d["doubleSided"] as? Bool ?? false
        switch alpha {
        case "BLEND": m.transparencyMode = .aOne; m.blendMode = .alpha; m.transparency = CGFloat(base.count > 3 ? base[3] : 1); m.writesToDepthBuffer = base.count > 3 && base[3] > 0.99
        case "MASK": m.shaderModifiers = [.fragment: String(format: "if (_output.color.a < %.3f) { discard_fragment(); }", d["alphaCutoff"] as? Double ?? 0.5)]
        default: m.transparencyMode = .aOne; m.blendMode = .replace
        }
        if through > 0.3 { Model.glass(m, Self.colour(base)) }
        if let i { materials[i] = m }
        return m
    }

    private func use(_ info: Any?, _ p: SCNMaterialProperty) throws -> Bool {
        guard let info = info as? Obj, let t = info["index"] as? Int, let img = try image(t) else { return false }
        let tex = list("textures")[t], samplers = list("samplers"), s = (tex["sampler"] as? Int).flatMap { samplers.indices.contains($0) ? samplers[$0] : nil } ?? [:]
        func wrap(_ k: String) -> SCNWrapMode { switch s[k] as? Int { case 33071: .clamp; case 33648: .mirror; default: .repeat } }
        p.contents = img; p.wrapS = wrap("wrapS"); p.wrapT = wrap("wrapT"); p.magnificationFilter = s["magFilter"] as? Int == 9728 ? .nearest : .linear; p.minificationFilter = .linear; p.mipFilter = .linear; p.maxAnisotropy = 8
        p.mappingChannel = info["texCoord"] as? Int ?? 0
        if let x = (info["extensions"] as? Obj)?["KHR_texture_transform"] as? Obj {
            let o = floats(x["offset"]) ?? [0, 0], k = floats(x["scale"]) ?? [1, 1], r = (x["rotation"] as? NSNumber)?.floatValue ?? 0
            if o.count == 2, k.count == 2 { p.contentsTransform = SCNMatrix4(simd_float4x4(SIMD4(cos(r) * k[0], -sin(r) * k[0], 0, 0), SIMD4(sin(r) * k[1], cos(r) * k[1], 0, 0), SIMD4(0, 0, 1, 0), SIMD4(o[0], o[1], 0, 1))) }
            if let c = x["texCoord"] as? Int { p.mappingChannel = c }
        }
        return true
    }

    private func image(_ t: Int) throws -> CGImage? {
        let tex = list("textures"), all = list("images"); guard tex.indices.contains(t) else { return nil }
        let i = ((tex[t]["extensions"] as? Obj)?["EXT_texture_webp"] as? Obj)?["source"] as? Int ?? tex[t]["source"] as? Int
        guard let i, all.indices.contains(i) else { return nil }
        if let m = images[i] { return m }
        var d: Data
        if let u = all[i]["uri"] as? String { d = try Self.fetch(u, folder) } else if let v = all[i]["bufferView"] as? Int {
            let (b, o, _) = try raw(v), n = list("bufferViews")[v]["byteLength"] as? Int ?? 0; guard o >= 0, n >= 0, o + n <= b.count else { return nil }
            d = b.subdata(in: (b.startIndex + o)..<(b.startIndex + o + n))
        } else { return nil }
        // Nothing on screen needs more than 4096 across, and bigger ones fill the graphics memory.
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let m = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 4096] as CFDictionary) else { return nil }
        images[i] = m; return m
    }
    /// glTF colours are stored as amounts of light.
    static func colour(_ c: [Float]) -> CGColor { CGColor(colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!, components: [CGFloat(c[0]), CGFloat(c[1]), CGFloat(c[2]), 1])!.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)! }

    // MARK: Animation

    private func animations(_ morphs: [Int: [SCNMorpher]]) throws {
        for (at, a) in list("animations").enumerated() {
            var length = 0.0; defer { clips.append((a["name"] as? String ?? "Animation \(at + 1)", length)) }
            let samplers = a["samplers"] as? [Obj] ?? []
            for c in a["channels"] as? [Obj] ?? [] {
                guard let k = c["sampler"] as? Int, samplers.indices.contains(k), let t = c["target"] as? Obj, let n = t["node"] as? Int, nodes.indices.contains(n) else { continue }
                let what: Channel.What; switch t["path"] as? String { case "translation": what = .move; case "rotation": what = .turn; case "scale": what = .size; case "weights": what = .shape; default: continue }
                let times = try read(samplers[k]["input"] as? Int).v, out = try read(samplers[k]["output"] as? Int).v, how = samplers[k]["interpolation"] as? String ?? "LINEAR", cubic = how == "CUBICSPLINE"
                guard !times.isEmpty, out.count >= times.count * (cubic ? 3 : 1) else { continue }
                channels.append(Channel(clip: at, node: nodes[n], what: what, times: times, values: out, width: out.count / times.count / (cubic ? 3 : 1), step: how == "STEP", cubic: cubic, morphs: what == .shape ? morphs[n] ?? [] : []))
                length = max(length, Double(times.last!))
            }
        }
    }

    /// Which animations play together. Blender writes one for each object, and those belong together; a character's walk and run move the same parts, so only the first plays.
    lazy var together: Set<Int> = {
        var taken: Set<String> = [], on: Set<Int> = []
        for k in clips.indices { let mine = Set(channels.filter { $0.clip == k }.map { "\(ObjectIdentifier($0.node)) \($0.what)" }); if !mine.isEmpty, mine.isDisjoint(with: taken) { taken.formUnion(mine); on.insert(k) } }
        return on
    }()
    /// Puts every moving part where it is at a moment, in the animations given.
    func pose(at t: Double, _ on: Set<Int>) {
        for c in channels where on.contains(c.clip) {
            let v = c.value(Float(t))
            switch c.what {
            case .move where v.count == 3: c.node.simdPosition = SIMD3(v[0], v[1], v[2])
            case .size where v.count == 3: c.node.simdScale = SIMD3(v[0], v[1], v[2])
            case .turn where v.count == 4: c.node.simdOrientation = simd_quatf(ix: v[0], iy: v[1], iz: v[2], r: v[3]).normalized
            case .shape: for m in c.morphs { for (k, w) in v.enumerated() where k < m.targets.count { m.setWeight(CGFloat(w), forTargetAt: k) } }
            default: break
            }
        }
    }
}

private extension GLTF.Channel {
    func value(_ t: Float) -> [Float] {
        let w = width, n = times.count
        func at(_ k: Int, _ part: Int = 1) -> ArraySlice<Float> { let o = cubic ? (k * 3 + part) * w : k * w; return values[o..<(o + w)] }
        if t <= times[0] { return Array(at(0)) }; if t >= times[n - 1] { return Array(at(n - 1)) }
        var lo = 0, hi = n - 1; while hi - lo > 1 { let m = (lo + hi) / 2; if times[m] <= t { lo = m } else { hi = m } }
        if step { return Array(at(lo)) }
        let d = max(times[hi] - times[lo], 1e-9), f = (t - times[lo]) / d, a = Array(at(lo)), b = Array(at(hi))
        if cubic {
            let f2 = f * f, f3 = f2 * f, o = Array(at(lo, 2)), i = Array(at(hi, 0))
            return (0..<w).map { (2 * f3 - 3 * f2 + 1) * a[$0] + d * (f3 - 2 * f2 + f) * o[$0] + (3 * f2 - 2 * f3) * b[$0] + d * (f3 - f2) * i[$0] }
        }
        if what == .turn, w == 4 { let q = simd_slerp(simd_quatf(ix: a[0], iy: a[1], iz: a[2], r: a[3]), simd_quatf(ix: b[0], iy: b[1], iz: b[2], r: b[3]), f).vector; return [q.x, q.y, q.z, q.w] }
        return (0..<w).map { a[$0] + (b[$0] - a[$0]) * f }
    }
}

private extension SCNNode {
    func isUnder(_ r: SCNNode) -> Bool { var n: SCNNode? = self; while let x = n { if x === r { return true }; n = x.parent }; return false }
}
private extension Data {
    func word(_ o: Int) -> UInt32 { withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt32.self) } }
}
