import Foundation
import MetalPerformanceShadersGraph

/// Runs a TensorFlow Lite model on this Mac's graphics chip. It knows the operations Google's head models use, and says so when a file needs others.
final class Network: @unchecked Sendable {
    private let graph = MPSGraph(), queue: MTLCommandQueue, input: MPSGraphTensor, outputs: [(String, MPSGraphTensor)]
    /// The size of what it takes. For a picture: height, width, 3.
    let shape: [Int]
    private let lock = NSLock()

    init(_ url: URL) throws {
        guard let dev = MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue() else { throw ManiaicError("This Mac's graphics can't be used.") }
        queue = q
        let f = Flat(try Data(contentsOf: url, options: .mappedIfSafe)); let bad = ManiaicError("\(url.lastPathComponent) isn't a model MANIAIC can use.")
        guard f.d.count > 64, f.d[4..<8].elementsEqual("TFL3".utf8) else { throw bad }
        let model = f.root, codes = model.tables(1).map { max(Int($0.i8(0)), $0.int(3)) }, buffers = model.tables(4)
        guard let main = model.tables(2).first else { throw bad }
        let tensors = main.tables(0), g = graph
        func size(_ i: Int) -> [Int] { tensors[i].ints(0) }
        func ns(_ s: [Int]) -> [NSNumber] { s.map { NSNumber(value: $0) } }
        var made: [Int: MPSGraphTensor] = [:]
        /// Numbers stored in the file. Type 0 is 32-bit floats, 2 is 32-bit whole numbers.
        func stored(_ i: Int) -> Data? { let b = tensors[i].int(2); return b > 0 && b < buffers.count ? buffers[b].bytes(0).flatMap { $0.isEmpty ? nil : $0 } : nil }
        func whole(_ i: Int) throws -> [Int] { guard let d = stored(i), tensors[i].i8(1) == 2 else { throw bad }; return d.withUnsafeBytes { p in (0..<d.count / 4).map { Int(p.loadUnaligned(fromByteOffset: $0 * 4, as: Int32.self)) } } }
        func t(_ i: Int) throws -> MPSGraphTensor {
            if let m = made[i] { return m }
            guard i >= 0, i < tensors.count, let d = stored(i), tensors[i].i8(1) == 0, d.count == size(i).reduce(4, *) else { throw bad }
            let c = g.constant(d, shape: ns(size(i).isEmpty ? [1] : size(i)), dataType: .float32); made[i] = c; return c
        }
        let ins = main.ints(1); guard ins.count == 1, [0, 3].contains(tensors[ins[0]].i8(1)) else { throw bad }
        shape = Array(size(ins[0]).dropFirst()); input = g.placeholder(shape: ns(size(ins[0])), dataType: tensors[ins[0]].i8(1) == 3 ? .uInt8 : .float32, name: nil); made[ins[0]] = input

        for op in main.tables(3) {
            let k = op.int(0); guard k < codes.count else { throw bad }
            let code = codes[k], i = op.ints(1), o = op.ints(2), set = op.table(4); guard !i.isEmpty, o.count == 1 else { throw bad }
            func act(_ x: MPSGraphTensor, _ field: Int) throws -> MPSGraphTensor {
                switch set?.i8(field) ?? 0 {
                case 0: return x
                case 1: return g.reLU(with: x, name: nil)
                case 3: return g.clamp(x, min: g.constant(0, dataType: .float32), max: g.constant(6, dataType: .float32), name: nil)
                default: throw bad
                }
            }
            func conv(_ groups: Int, sx: Int, sy: Int, dx: Int, dy: Int, act a: Int, turn: [NSNumber]) throws -> MPSGraphTensor {
                guard let d = MPSGraphConvolution2DOpDescriptor(strideInX: max(1, set?.int(sx) ?? 1), strideInY: max(1, set?.int(sy) ?? 1), dilationRateInX: max(1, set?.int(dx) ?? 1), dilationRateInY: max(1, set?.int(dy) ?? 1), groups: groups, paddingStyle: (set?.i8(0) ?? 0) == 0 ? .TF_SAME : .TF_VALID, dataLayout: .NHWC, weightsLayout: .HWIO) else { throw bad }
                var x = g.convolution2D(try t(i[0]), weights: g.transpose(try t(i[1]), permutation: turn, name: nil), descriptor: d, name: nil)
                if i.count > 2, i[2] >= 0 { x = g.addition(x, try t(i[2]), name: nil) }
                return try act(x, a)
            }
            var x: MPSGraphTensor
            switch code {
            case 0: x = try act(g.addition(try t(i[0]), try t(i[1]), name: nil), 0)
            case 18: x = try act(g.multiplication(try t(i[0]), try t(i[1]), name: nil), 0)
            case 41: x = try act(g.subtraction(try t(i[0]), try t(i[1]), name: nil), 0)
            case 42: x = try act(g.division(try t(i[0]), try t(i[1]), name: nil), 0)
            case 2: x = g.concatTensors(try i.map(t), dimension: set?.int(0) ?? 0, name: nil)
            case 3: x = try conv(1, sx: 1, sy: 2, dx: 4, dy: 5, act: 3, turn: [1, 2, 3, 0])
            case 4: x = try conv(size(i[1])[3], sx: 1, sy: 2, dx: 5, dy: 6, act: 4, turn: [1, 2, 0, 3])
            case 9:
                guard (set?.i8(1) ?? 0) == 0 else { throw bad }
                x = g.matrixMultiplication(primary: try t(i[0]), secondary: g.transpose(try t(i[1]), permutation: [1, 0], name: nil), name: nil)
                if i.count > 2, i[2] >= 0 { x = g.addition(x, try t(i[2]), name: nil) }
                x = try act(x, 0)
            case 14: x = g.sigmoid(with: try t(i[0]), name: nil)
            case 45:
                guard (2...3).allSatisfy({ (set?.int($0) ?? 0) == 0 }) else { throw bad }
                x = g.sliceTensor(try t(i[0]), starts: ns(try whole(i[1])), ends: ns(try whole(i[2])), strides: ns(try whole(i[3])), startMask: UInt32(set?.int(0) ?? 0), endMask: UInt32(set?.int(1) ?? 0), squeezeMask: UInt32(set?.int(4) ?? 0), name: nil)
            case 107:
                guard let d = stored(i[1]), tensors[i[1]].i8(1) == 2 else { throw bad }
                x = g.gatherND(withUpdatesTensor: try t(i[0]), indicesTensor: g.constant(d, shape: ns(size(i[1])), dataType: .int32), batchDimensions: 0, name: nil)
            case 152: x = g.clamp(try t(i[0]), min: g.constant(0, dataType: .float32), max: g.constant(1, dataType: .float32), name: nil)
            case 22: x = try t(i[0])   // takes the shape of what comes out, below
            case 25: x = g.softMax(with: try t(i[0]), axis: -1, name: nil)
            case 39: x = g.transpose(try t(i[0]), permutation: ns(try whole(i[1])), name: nil)
            case 40: x = g.mean(of: try t(i[0]), axes: ns(try whole(i[1])), name: nil)
            case 47: x = g.exponent(with: try t(i[0]), name: nil)
            case 53: x = g.cast(try t(i[0]), to: .float32, name: "cast")
            case 57: x = g.minimum(try t(i[0]), try t(i[1]), name: nil)
            case 63: x = g.lessThanOrEqualTo(try t(i[0]), try t(i[1]), name: nil)
            case 64: x = g.select(predicate: try t(i[0]), trueTensor: try t(i[1]), falseTensor: try t(i[2]), name: nil)
            case 76: x = g.reciprocalSquareRoot(try t(i[0]), name: nil)
            case 101: x = g.absolute(with: try t(i[0]), name: nil)
            case 126:
                func side(_ n: Int, _ turned: Bool) throws -> MPSGraphTensor { let r = size(i[n]).count; return turned ? g.transposeTensor(try t(i[n]), dimension: r - 1, withDimension: r - 2, name: nil) : try t(i[n]) }
                x = g.matrixMultiplication(primary: try side(0, (set?.i8(0) ?? 0) != 0), secondary: try side(1, (set?.i8(1) ?? 0) != 0), name: nil)
            case 150:
                let v = try t(i[0]); func c(_ v: Double) -> MPSGraphTensor { g.constant(v, dataType: .float32) }
                if (set?.i8(0) ?? 0) != 0 {
                    let inner = g.multiplication(c((2 / Double.pi).squareRoot()), g.addition(v, g.multiplication(c(0.044715), g.multiplication(v, g.multiplication(v, v, name: nil), name: nil), name: nil), name: nil), name: nil)
                    x = g.multiplication(g.multiplication(c(0.5), v, name: nil), g.addition(c(1), g.tanh(with: inner, name: nil), name: nil), name: nil)
                } else { x = g.multiplication(g.multiplication(c(0.5), v, name: nil), g.addition(c(1), g.erf(with: g.multiplication(v, c(0.5.squareRoot()), name: nil), name: nil), name: nil), name: nil) }
            case 158: x = g.sign(with: try t(i[0]), name: nil)
            default: throw ManiaicError("\(url.lastPathComponent) needs an operation (\(code)) that MANIAIC doesn't have yet.")
            }
            if x.shape != ns(size(o[0])) { x = g.reshape(x, shape: ns(size(o[0])), name: nil) }
            made[o[0]] = x
        }
        // The model's own names for what comes out, when the file gives them.
        var names: [Int: String] = [:]; for s in model.tables(7) { for m in s.tables(1) { if let n = m.text(0) { names[m.int(1)] = n } } }
        outputs = try main.ints(2).map { i in guard let m = made[i] else { throw bad }; return (names[i] ?? tensors[i].text(3) ?? "\(i)", m) }
    }

    /// A picture holds red, green and blue bytes, row by row from the top.
    func run<T>(_ numbers: [T]) throws -> [String: [Float]] {
        guard numbers.count == shape.reduce(1, *), MemoryLayout<T>.size == (input.dataType == .uInt8 ? 1 : 4) else { throw ManiaicError("The picture is the wrong size.") }
        lock.lock(); defer { lock.unlock() }
        return autoreleasepool {
            let d = MPSGraphTensorData(device: MPSGraphDevice(mtlDevice: queue.device), data: numbers.withUnsafeBytes { Data($0) }, shape: input.shape!, dataType: input.dataType)
            let r = graph.run(with: queue, feeds: [input: d], targetTensors: outputs.map(\.1), targetOperations: nil)
            var out: [String: [Float]] = [:]
            for (n, t) in outputs { var v = [Float](repeating: 0, count: t.shape!.reduce(1) { $0 * $1.intValue }); v.withUnsafeMutableBytes { r[t]!.mpsndarray().readBytes($0.baseAddress!, strideBytes: nil) }; out[n] = v }
            return out
        }
    }
}

/// Reads FlatBuffers, the way TensorFlow Lite files are stored. Anything that points outside the file reads as empty.
private struct Flat {
    let d: Data
    init(_ d: Data) { self.d = d }
    func get<T: FixedWidthInteger>(_ at: Int, _ k: T.Type) -> T { guard at >= 0, at + MemoryLayout<T>.size <= d.count else { return 0 }; return d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: T.self) } }
    var root: Table { Table(f: self, at: Int(get(0, UInt32.self))) }

    struct Table {
        let f: Flat, at: Int
        private func spot(_ field: Int) -> Int? {
            let v = at - Int(f.get(at, Int32.self)), o = 4 + field * 2; guard v >= 0, o + 2 <= Int(f.get(v, UInt16.self)) else { return nil }
            let r = Int(f.get(v + o, UInt16.self)); return r == 0 ? nil : at + r
        }
        private func list(_ field: Int) -> (at: Int, n: Int)? { spot(field).map { let a = $0 + Int(f.get($0, UInt32.self)); return (a + 4, Int(f.get(a, UInt32.self))) } }
        func i8(_ field: Int) -> Int8 { spot(field).map { f.get($0, Int8.self) } ?? 0 }
        func int(_ field: Int) -> Int { spot(field).map { Int(f.get($0, Int32.self)) } ?? 0 }
        func table(_ field: Int) -> Table? { spot(field).map { Table(f: f, at: $0 + Int(f.get($0, UInt32.self))) } }
        func ints(_ field: Int) -> [Int] { guard let l = list(field), l.n <= f.d.count / 4 else { return [] }; return (0..<l.n).map { Int(f.get(l.at + $0 * 4, Int32.self)) } }
        func tables(_ field: Int) -> [Table] { guard let l = list(field), l.n <= f.d.count / 4 else { return [] }; return (0..<l.n).map { let a = l.at + $0 * 4; return Table(f: f, at: a + Int(f.get(a, UInt32.self))) } }
        func bytes(_ field: Int) -> Data? { guard let l = list(field), l.at + l.n <= f.d.count else { return nil }; return f.d.subdata(in: l.at..<l.at + l.n) }
        func text(_ field: Int) -> String? { bytes(field).flatMap { String(data: $0, encoding: .utf8) } }
    }
}
