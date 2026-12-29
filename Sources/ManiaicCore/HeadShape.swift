import Accelerate
import Compression
import CryptoKit
import Foundation
import simd

/// Google's GNM head: a landmark model that finds 663 points on a face, a shape model that says what head they belong to, and a small one that names the expression. Apache 2.0, github.com/google/GNM.
/// They're fetched from Google's own page the first time they're needed, and nothing is ever sent.
public enum HeadModel {
    struct Part { let name: String, url: String, sha: String, size: Int }
    static let parts = [
        Part(name: "landmarks.tflite", url: "https://huggingface.co/google/glr-v4/resolve/e7139c988ea7c1c6f0fc481fc0a5d7198f0f217a/v4_0/tflite/glr_head_small/model.tflite", sha: "3bc19356b095dd4973e9781c771eb0838787f7dc5c3e1544b56c7670d01cb174", size: 33_359_088),
        Part(name: "landmarks.json", url: "https://huggingface.co/google/glr-v4/resolve/e7139c988ea7c1c6f0fc481fc0a5d7198f0f217a/v4_0/tflite/glr_head_small/metadata.json", sha: "6e3426d4e9d84eeef0fc6fd29b00ed01ce7ea57d7da85e729a00c16bf41102b2", size: 74_506),
        Part(name: "head.npz", url: "https://huggingface.co/google/gnm-v4/resolve/8d61589a34a9d2edbaf29a36bf280421f3aab632/v4_0/gnm_head.npz", sha: "89bfb586614cf9baf7afbbe552877d6e96ea9d1877117fb8d01ebca0b0a2fc44", size: 53_838_789),
        Part(name: "expressions.tflite", url: "https://huggingface.co/google/gnm-expression-mapper-v4/resolve/90363294a9c1d3cefc2e983c6ab9e75ae34d178f/v4_0/tflite/gnm_head_pca_to_openxr/model.tflite", sha: "3ad858ea7c74dc6f01af3a76f442717d99de555d19616254a2271d0b5df97ea1", size: 2_707_332),
    ]
    static var folder: URL { Library.support.appendingPathComponent("Models/GNM") }
    static func file(_ n: String) -> URL { folder.appendingPathComponent(n) }
    public static var ready: Bool { parts.allSatisfy { ((try? FileManager.default.attributesOfItem(atPath: file($0.name).path))?[.size] as? Int) == $0.size } }
    /// Megabytes still to fetch.
    public static var size: Int { parts.map(\.size).reduce(0, +) / 1_000_000 }

    public static func fetch(progress: (@Sendable (Double) -> Void)? = nil) async throws {
        guard !ready else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let all = Double(parts.map(\.size).reduce(0, +)); var had = 0.0
        for p in parts {
            defer { had += Double(p.size) }
            if ((try? FileManager.default.attributesOfItem(atPath: file(p.name).path))?[.size] as? Int) == p.size { continue }
            let base = had, watch = Watch { progress?((base + $0 * Double(p.size)) / all) }
            let (tmp, r) = try await URLSession.shared.download(from: URL(string: p.url)!, delegate: watch); defer { try? FileManager.default.removeItem(at: tmp) }
            guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw ManiaicError("Google's face model couldn't be downloaded. Try again later.") }
            guard SHA256.hash(data: try Data(contentsOf: tmp, options: .mappedIfSafe)).map({ String(format: "%02x", $0) }).joined() == p.sha else { throw ManiaicError("The face model that arrived isn't the one MANIAIC expects, so it wasn't kept.") }
            try? FileManager.default.removeItem(at: file(p.name)); try FileManager.default.moveItem(at: tmp, to: file(p.name))
        }
    }
    private final class Watch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let f: @Sendable (Double) -> Void; private var look: NSKeyValueObservation?
        init(_ f: @escaping @Sendable (Double) -> Void) { self.f = f }
        func urlSession(_ s: URLSession, didCreateTask t: URLSessionTask) { look = t.progress.observe(\.fractionCompleted) { [f] p, _ in f(p.fractionCompleted) } }
    }
}

/// Reads .npz files: a zip with one array in each entry.
struct Arrays {
    private let d: Data
    private var at: [String: (offset: Int, packed: Int, size: Int, method: Int)] = [:]
    static let bad = ManiaicError("The face model on this Mac is damaged. Delete the Models folder in MANIAIC's support folder and try again.")

    init(_ url: URL) throws {
        d = try Data(contentsOf: url, options: .mappedIfSafe)
        guard d.count > 22, let end = (max(0, d.count - 65557)...d.count - 22).last(where: { Self.n(d, $0, 4) == 0x0605_4b50 }) else { throw Self.bad }
        var p = Self.n(d, end + 16, 4)
        for _ in 0..<Self.n(d, end + 10, 2) {
            guard p + 46 <= d.count, Self.n(d, p, 4) == 0x0201_4b50 else { throw Self.bad }
            let l = Self.n(d, p + 28, 2), name = String(decoding: d[p + 46..<min(d.count, p + 46 + l)], as: UTF8.self), local = Self.n(d, p + 42, 4)
            guard local + 30 <= d.count else { throw Self.bad }
            at[name] = (local + 30 + Self.n(d, local + 26, 2) + Self.n(d, local + 28, 2), Self.n(d, p + 20, 4), Self.n(d, p + 24, 4), Self.n(d, p + 10, 2))
            p += 46 + l + Self.n(d, p + 30, 2) + Self.n(d, p + 32, 2)
        }
    }
    private static func n(_ d: Data, _ i: Int, _ w: Int) -> Int { (0..<w).reduce(0) { $0 | Int(d[i + $1]) << (8 * $1) } }

    /// The array's shape and its bytes.
    func raw(_ name: String, _ kind: String) throws -> ([Int], Data) {
        guard let e = at[name + ".npy"], e.offset + e.packed <= d.count, e.size < 1 << 28 else { throw Self.bad }
        var o = Data(d[e.offset..<e.offset + e.packed])
        if e.method == 8 {
            var full = Data(count: e.size); let got = full.withUnsafeMutableBytes { a in o.withUnsafeBytes { compression_decode_buffer(a.baseAddress!.assumingMemoryBound(to: UInt8.self), e.size, $0.baseAddress!.assumingMemoryBound(to: UInt8.self), e.packed, nil, COMPRESSION_ZLIB) } }
            guard got == e.size else { throw Self.bad }; o = full
        } else if e.method != 0 { throw Self.bad }
        guard o.count > 12, o[0] == 0x93 else { throw Self.bad }
        let long = o[6] > 1, l = Self.n(o, 8, long ? 4 : 2), s = long ? 12 : 10; guard s + l <= o.count else { throw Self.bad }
        let head = String(decoding: o[s..<s + l], as: UTF8.self)
        guard head.contains("'\(kind)"), head.contains("'fortran_order': False"), let a = head.range(of: "'shape': ("), let b = head.range(of: ")", range: a.upperBound..<head.endIndex) else { throw Self.bad }
        return (head[a.upperBound..<b.lowerBound].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }, o.subdata(in: s + l..<o.count))
    }
    func floats(_ name: String, _ shape: [Int?]) throws -> [Float] { try read(name, "<f4", shape) }
    func ints(_ name: String, _ shape: [Int?]) throws -> [Int32] { try read(name, "<i4", shape) }
    private func read<T>(_ name: String, _ kind: String, _ want: [Int?]) throws -> [T] {
        let (s, b) = try raw(name, kind); guard s.count == want.count, zip(s, want).allSatisfy({ $1 == nil || $0 == $1 }), b.count == s.reduce(4, *) else { throw Self.bad }
        return b.withUnsafeBytes { p in [T](unsafeUninitializedCapacity: b.count / 4) { to, n in UnsafeMutableRawBufferPointer(to).copyMemory(from: p); n = b.count / 4 } }
    }
    func words(_ name: String) throws -> [String] {
        let (s, b) = try raw(name, "<U"); guard s.count == 1, s[0] > 0 else { throw Self.bad }; let w = b.count / s[0]
        return (0..<s[0]).map { i in String(String.UnicodeScalarView(stride(from: 0, to: w, by: 4).compactMap { let v = Self.n(b, i * w + $0, 4); return v == 0 ? nil : Unicode.Scalar(UInt32(v)) })) }
    }
}

/// What a head can look like, in metres: y is up and z is forward. Fits it to points seen in a picture.
final class HeadShape: @unchecked Sendable {
    static let points = 663
    private static let who = 253, face = 383
    /// Which of the landmark model's points belong to the face rather than the tongue.
    let use: [Int]
    private let base: [Double], ident: [Double], expr: [Double]   // at the landmarks, in camera directions: x right, y down, z away
    private let all: Arrays, vertices: Int

    init() throws {
        all = try Arrays(HeadModel.file("head.npz"))
        guard let j = try JSONSerialization.jsonObject(with: Data(contentsOf: HeadModel.file("landmarks.json"))) as? [String: Any], let s = (j["signatures"] as? [[String: Any]])?.first, let t = (s["tasks"] as? [[String: Any]])?.first, let l = (t["landmarks"] as? [String: Any])?["landmark_indices"] as? [Int] else { throw Arrays.bad }
        let t0 = try all.floats("template_vertex_positions", [nil, 3]), n = t0.count / 3; vertices = n
        let names = try all.words("vertex_group_names"), groups = try all.floats("vertex_groups", [names.count, n]); guard let tongue = names.firstIndex(of: "tongue"), l.allSatisfy({ $0 >= 0 && $0 < n }) else { throw Arrays.bad }
        let use = l.indices.filter { groups[tongue * n + l[$0]] < 0.5 }, at = use.map { l[$0] }; guard at.count == Self.points else { throw Arrays.bad }
        func pick(_ a: [Float], _ k: Int) -> [Double] {
            var o = [Double](repeating: 0, count: k * at.count * 3)
            for i in 0..<k { for (j, v) in at.enumerated() { let q = (i * n + v) * 3, r = (i * at.count + j) * 3; o[r] = Double(a[q]); o[r + 1] = -Double(a[q + 1]); o[r + 2] = -Double(a[q + 2]) } }
            return o
        }
        self.use = use; base = pick(t0, 1); ident = pick(try all.floats("vertex_identity_basis", [Self.who, n, 3]), Self.who); expr = pick(try all.floats("expression_basis", [Self.face, n, 3]), Self.face)
    }

    struct Fit { var who = [Double](repeating: 0, count: HeadShape.who), face = [Double](repeating: 0, count: HeadShape.face), turn = matrix_identity_double3x3, at = SIMD3<Double>(0, 0, 1), error = Double.infinity }

    /// Points as they'd be before the head is placed in front of the camera.
    private func shape(_ f: Fit) -> [Double] {
        var x = base; let n = x.count
        ident.withUnsafeBufferPointer { b in for k in 0..<Self.who where f.who[k] != 0 { cblas(n, f.who[k], b.baseAddress! + k * n, &x) } }
        expr.withUnsafeBufferPointer { b in for k in 0..<Self.face where f.face[k] != 0 { cblas(n, f.face[k], b.baseAddress! + k * n, &x) } }
        return x
    }
    private func cblas(_ n: Int, _ a: Double, _ x: UnsafePointer<Double>, _ y: inout [Double]) { var a = a; y.withUnsafeMutableBufferPointer { vDSP_vsmaD(x, 1, &a, $0.baseAddress!, 1, $0.baseAddress!, 1, vDSP_Length(n)) } }

    /// Finds where the head is without knowing anything yet: tries it facing ahead and turned to each side.
    func place(_ p: [SIMD2<Double>], _ sigma: [Double], focal: Double, centre: SIMD2<Double>, who: [Double]) -> Fit {
        var lo = p[0], hi = p[0]; for q in p { lo = simd_min(lo, q); hi = simd_max(hi, q) }
        let mid = (lo + hi) / 2, away = focal * 0.19 / max(1, hi.y - lo.y)
        var x = Fit(); x.who = who; let s = shape(x); var c = SIMD3<Double>.zero; for i in p.indices { c += SIMD3(s[i * 3], s[i * 3 + 1], s[i * 3 + 2]) }; c /= Double(p.count)
        var best = x
        for yaw in [0.0, 0.7, -0.7] {
            var f = x; f.turn = simd_double3x3(simd_quatd(angle: yaw, axis: SIMD3(0, 1, 0))); f.at = SIMD3((mid.x - centre.x) / focal * away, (mid.y - centre.y) / focal * away, away) - f.turn * c
            f = solve(p, sigma, f, focal: focal, centre: centre, face: false, who: false, times: 12); if f.error < best.error { best = f }
        }
        return best
    }

    /// Moves, turns and reshapes the head until its points land on the ones seen. Points the model is unsure of, or that don't agree with the rest, count for less.
    func solve(_ p: [SIMD2<Double>], _ sigma: [Double], _ start: Fit, focal: Double, centre: SIMD2<Double>, face: Bool, who: Bool, times: Int) -> Fit {
        var f = start; let n = p.count, m = 6 + (face ? Self.face : 0) + (who ? Self.who : 0), rows = n * 2, ridge = 1.2
        var a = [Double](repeating: 0, count: m * rows), b = [Double](repeating: 0, count: rows), h = [Double](repeating: 0, count: m * m), g = [Double](repeating: 0, count: m)
        func seen(_ x: [Double], _ i: Int) -> SIMD3<Double> { f.turn * SIMD3(x[i * 3], x[i * 3 + 1], x[i * 3 + 2]) }
        for _ in 0..<times {
            let x = shape(f), r0 = SIMD3(f.turn[0][0], f.turn[1][0], f.turn[2][0]), r1 = SIMD3(f.turn[0][1], f.turn[1][1], f.turn[2][1]), r2 = SIMD3(f.turn[0][2], f.turn[1][2], f.turn[2][2])
            // Each point's two rows, as directions in the head's own space: what a small move of the point does to where it's seen.
            var u = [SIMD3<Double>](repeating: .zero, count: n), v = u
            for i in 0..<n {
                let q = seen(x, i), y = q + f.at, z = max(0.05, y.z), e = p[i] - (focal * SIMD2(y.x, y.y) / z + centre), w0 = 1 / max(sigma[i], 1), w = w0 * min(1, 6 / max(1e-6, simd_length(e) * w0)).squareRoot()
                let ju = SIMD3(focal / z, 0, -focal * y.x / (z * z)) * w, jv = SIMD3(0, focal / z, -focal * y.y / (z * z)) * w
                b[i * 2] = e.x * w; b[i * 2 + 1] = e.y * w
                let tu = simd_cross(q, ju), tv = simd_cross(q, jv)
                for k in 0..<3 { a[k * rows + i * 2] = tu[k]; a[k * rows + i * 2 + 1] = tv[k]; a[(k + 3) * rows + i * 2] = ju[k]; a[(k + 3) * rows + i * 2 + 1] = jv[k] }
                u[i] = ju.x * r0 + ju.y * r1 + ju.z * r2; v[i] = jv.x * r0 + jv.y * r1 + jv.z * r2
            }
            func fill(_ basis: [Double], _ count: Int, _ from: Int) {
                basis.withUnsafeBufferPointer { q in a.withUnsafeMutableBufferPointer { o in
                    for k in 0..<count { var s = q.baseAddress! + k * n * 3, t = o.baseAddress! + (from + k) * rows; for i in 0..<n { let (x, y, z) = (s[0], s[1], s[2]); t[0] = u[i].x * x + u[i].y * y + u[i].z * z; t[1] = v[i].x * x + v[i].y * y + v[i].z * z; s += 3; t += 2 } }
                } }
            }
            if face { fill(expr, Self.face, 6) }; if who { fill(ident, Self.who, 6 + (face ? Self.face : 0)) }
            // The normal equations. `a` is stored by column, so as rows it's already turned over.
            var turned = [Double](repeating: 0, count: a.count); vDSP_mtransD(a, 1, &turned, 1, vDSP_Length(rows), vDSP_Length(m))
            vDSP_mmulD(a, 1, turned, 1, &h, 1, vDSP_Length(m), vDSP_Length(m), vDSP_Length(rows)); vDSP_mmulD(a, 1, b, 1, &g, 1, vDSP_Length(m), 1, vDSP_Length(rows))
            for k in 0..<m { h[k * m + k] += k < 6 ? 1e-9 : ridge * ridge; if k >= 6 { g[k] -= ridge * ridge * (face && k < 6 + Self.face ? f.face[k - 6] : f.who[k - 6 - (face ? Self.face : 0)]) } }
            guard Self.solve(&h, &g, m) else { return start }
            let turn = SIMD3(g[0], g[1], g[2]), angle = simd_length(turn); if angle > 1e-12 { f.turn = simd_double3x3(simd_quatd(angle: angle, axis: turn / angle)) * f.turn }
            f.at += SIMD3(g[3], g[4], g[5]); if f.at.z < 0.1 { f.at.z = 0.1 }
            if face { for k in 0..<Self.face { f.face[k] += g[6 + k] } }; if who { let o = 6 + (face ? Self.face : 0); for k in 0..<Self.who { f.who[k] += g[o + k] } }
        }
        let x = shape(f); var e = p.indices.map { i in let y = seen(x, i) + f.at; return simd_length(p[i] - (focal * SIMD2(y.x, y.y) / max(0.05, y.z) + centre)) }; e.sort(); f.error = e[e.count / 2]
        return f
    }

    /// Solves h·x = g in place, for a matrix that's the same across its diagonal.
    private static func solve(_ h: inout [Double], _ g: inout [Double], _ m: Int) -> Bool {
        h.withUnsafeMutableBufferPointer { hb in g.withUnsafeMutableBufferPointer { gb in
            let l = hb.baseAddress!, x = gb.baseAddress!
            for i in 0..<m {
                for j in 0..<i { var d = 0.0; vDSP_dotprD(l + i * m, 1, l + j * m, 1, &d, vDSP_Length(j)); l[i * m + j] = (l[i * m + j] - d) / l[j * m + j] }
                var d = 0.0; vDSP_dotprD(l + i * m, 1, l + i * m, 1, &d, vDSP_Length(i)); let v = l[i * m + i] - d; guard v > 0 else { return false }; l[i * m + i] = v.squareRoot()
            }
            for i in 0..<m { var d = 0.0; vDSP_dotprD(l + i * m, 1, x, 1, &d, vDSP_Length(i)); x[i] = (x[i] - d) / l[i * m + i] }
            for i in stride(from: m - 1, through: 0, by: -1) { x[i] /= l[i * m + i]; var a = -x[i]; vDSP_vsmaD(l + i * m, 1, &a, x, 1, x, 1, vDSP_Length(i)) }
            return true
        } }
    }

    /// The outside of one person's head, resting, and the places things are worn.
    func cast(_ who: [Double], focal: Double) throws -> HeadCast {
        let n = vertices; var v = try all.floats("template_vertex_positions", [n, 3]); let basis = try all.floats("vertex_identity_basis", [Self.who, n, 3])
        basis.withUnsafeBufferPointer { b in for k in 0..<Self.who { var a = Float(who[k]); v.withUnsafeMutableBufferPointer { vDSP_vsma(b.baseAddress! + k * n * 3, 1, &a, $0.baseAddress!, 1, $0.baseAddress!, 1, vDSP_Length(n * 3)) } } }
        let names = try all.words("vertex_group_names"), groups = try all.floats("vertex_groups", [names.count, n])
        func group(_ s: String) throws -> [Bool] { guard let g = names.firstIndex(of: s) else { throw Arrays.bad }; return (0..<n).map { groups[g * n + $0] > 0.5 } }
        let skin = try group("skin_exterior"), eyes = try group("eyes"), ears = try group("ears"), tri = try all.ints("triangles", [nil, 3])
        var to = [Int32](repeating: -1, count: n), points: [SIMD3<Float>] = [], faces: [Int32] = []
        for t in stride(from: 0, to: tri.count, by: 3) where (0..<3).allSatisfy({ let i = Int(tri[t + $0]); return skin[i] || eyes[i] }) {
            for k in 0..<3 { let i = Int(tri[t + k]); if to[i] < 0 { to[i] = Int32(points.count); points.append(SIMD3(v[i * 3], v[i * 3 + 1], v[i * 3 + 2])) }; faces.append(to[i]) }
        }
        let j0 = try all.floats("template_joint_positions", [4, 3]), jb = try all.floats("joint_identity_basis", [Self.who, 4, 3])
        func joint(_ j: Int) -> SIMD3<Float> { var p = SIMD3(j0[j * 3], j0[j * 3 + 1], j0[j * 3 + 2]); for k in 0..<Self.who { let q = (k * 4 + j) * 3; p += Float(who[k]) * SIMD3(jb[q], jb[q + 1], jb[q + 2]) }; return p }
        let eye = (joint(2) + joint(3)) / 2, bare = (0..<n).filter { skin[$0] && !ears[$0] }.map { SIMD3(v[$0 * 3], v[$0 * 3 + 1], v[$0 * 3 + 2]) }
        let brow = bare.filter { abs($0.y - eye.y) < 0.01 }, line = bare.filter { abs($0.x - eye.x) < 0.012 }, front = line.filter { $0.z > eye.z }
        guard let half = brow.map({ abs($0.x - eye.x) }).max(), let bridge = front.filter({ abs($0.y - eye.y) < 0.012 }).map(\.z).max(), let crown = bare.max(by: { $0.y < $1.y }), let nose = front.max(by: { $0.z < $1.z }), let back = bare.filter({ $0.y > eye.y - 0.02 }).map(\.z).min() else { throw Arrays.bad }
        // The chin is the lowest point of the face that still faces forward.
        let chin = front.filter { $0.z > nose.z - 0.055 && $0.y < nose.y - 0.03 }.map(\.y).min() ?? eye.y - 0.11
        return HeadCast(focal: focal, who: who, points: points, faces: faces, eyes: eye, bridge: bridge, half: half, crown: crown.y, nose: nose, chin: chin, back: back)
    }
}

/// One person's head: its shape in metres, and where its parts are.
struct HeadCast: Codable, Sendable {
    /// In shares of the picture's longer side.
    var focal: Double
    var who: [Double]
    var points: [SIMD3<Float>], faces: [Int32]
    var eyes: SIMD3<Float>, bridge: Float, half: Float, crown: Float, nose: SIMD3<Float>, chin: Float, back: Float
    var glow = Glow()
}

/// The light someone was filmed in, so what they wear can be lit the same way.
struct Glow: Codable, Sendable {
    static let wide = 24, high = 14
    /// The picture, tiny and blurred: rows from the top, in linear red, green and blue.
    var picture = [Float](repeating: 0.18, count: Glow.wide * Glow.high * 3)
    /// Which side the light comes from, in radians from straight ahead. Negative is the left of the picture.
    var side: Float = 0
}
