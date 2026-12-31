import CoreGraphics
import CoreImage
import Foundation

/// How each moving template is drawn. Lengths are shares of the video's shorter side, with 0, 0 in the middle.
extension Board {
    var tall: Bool { H > W * 1.2 }

    func words() {
        let x = bye()
        switch g.design {
        case .slam:
            let ws = w(0).split(whereSeparator: \.isWhitespace).map(String.init); guard !ws.isEmpty else { return }
            let d = min(0.62, max(0.2, (length - 0.7) / Double(ws.count))), n = min(ws.count - 1, Int(t / d)), k = Self.ease((t - Double(n) * d) / 0.16, .out), last = n == ws.count - 1
            text(ws[n].uppercased(), 0.44, 0, 0, n % 2 == 1 || (last && ws.count > 1) ? c(1) : c(0), shadow: true, room: W * 1.8, a: k * (last ? x : 1), s: 1.7 - 0.7 * k + (t - Double(n) * d) * 0.05, rot: (n % 3 == 0 ? -2 : n % 3 == 1 ? 2 : 0) * k)
        case .poster:
            let ls = lines(0).prefix(5), room = min(W * 1.7, 1.5), sizes = ls.map { min(0.42, fit($0.uppercased(), 0.5, room)) }, all = sizes.reduce(0) { $0 + $1 * 0.86 }, z = min(1, H * 1.8 / max(all, 0.01)); var y = all * z / 2
            for (i, l) in ls.enumerated() {
                let s = sizes[i] * z, k = go(Double(i) * 0.16, 0.5), h = s * 0.86; y -= h
                text(l.uppercased(), s, (i % 2 == 0 ? -1 : 1) * (1 - k) * W * 1.6 + (i % 2 == 0 ? 1 : -1) * (1 - x) * W * 1.6, y + h / 2, i % 2 == 0 ? c(0) : c(1), shadow: true, a: min(k * 2, x * 2))
            }
        case .rolling:
            let ls = lines(1), s = 0.17, first = w(0), a = wide(first, s), b = ls.map { wide($0, s) }.max() ?? 0, gap = first.isEmpty ? 0 : s * 0.32, z = min(1, W * 1.75 / max(a + gap + b, 0.01)), q = s * z, left = -(a + gap + b) * z / 2; guard !ls.isEmpty else { return }
            let each = max(0.5, (length - 0.6) / Double(ls.count)), n = min(ls.count - 1, Int(t / each)), k = Self.ease((t - Double(n) * each) / 0.4, .back), box = CGRect(x: -W, y: -q * 0.62, width: W * 2, height: q * 1.24)
            text(first, q, left, 0, c(0), side: .left, shadow: true, a: min(go(0, 0.4), x))
            let at = left + (a + gap) * z
            if n > 0 { text(ls[n - 1], q, at, k * q * 1.3, c(1), side: .left, shadow: true, a: (1 - min(k, 1)) * x, clip: box) }
            text(ls[n], q, at, -(1 - k) * q * 1.3, c(1), side: .left, shadow: true, a: min(1, k * 1.5) * x, clip: box)
            rect(at + wide(ls[n], q) / 2 * min(max(k, 0), 1), -q * 0.62, wide(ls[n], q) * min(max(k, 0), 1), 0.012, c(1), r: 0.006, a: x)
        case .echo:
            let s = fit(w(0).uppercased(), 0.34, W * 1.8), n = Int((H / (s * 0.82)).rounded(.up))
            for i in -n...n { let k = go(0.06 * Double(abs(i)), 0.4), drift = i == 0 ? 0 : (i % 2 == 0 ? 1 : -1) * (t * 0.05 - 0.08); text(w(0).uppercased(), s, drift, Double(i) * s * 0.84 * k, i == 0 ? c(0) : c(1), outline: i == 0 ? 0 : 0.025, a: (i == 0 ? 1 : k * max(0.25, 1 - 0.2 * Double(abs(i)))) * x) }
        case .ticker:
            func band(_ s: String, _ y: Double, _ rot: Double, _ back: String, _ front: String, _ way: Double, _ k: Double) {
                let one = s.uppercased() + "   ✦   ", z = 0.085, len = max(0.1, wide(one, z)), far = W * 1.35 + 0.2, n = Int(far * 2 / len) + 3, d = rot * .pi / 180, slide = (t * 0.22).truncatingRemainder(dividingBy: len)
                let gone = way * (1 - k) * W * 3; rect(gone * cos(d), y - gone * sin(d), far * 2.2, 0.15, back, rot: rot)
                for i in 0..<n { let q = -far + (Double(i) - (way > 0 ? 1 : 0)) * len + way * slide + len / 2; if abs(q) < far + len { let q = q + gone; text(one, z, q * cos(d), y - q * sin(d), front, rot: rot) } }
            }
            band(w(1).isEmpty ? w(0) : w(1), 0, 7, c(2), Board.ink(c(2)), 1, go(0.15, 0.6) * x); band(w(0), 0, -5, c(0), c(1), -1, go(0, 0.6) * x)
        case .split:
            let s = min(fit(w(0), 0.17, W * 1.7), 0.17), z = min(fit(w(1), 0.12, W * 1.7, plain), 0.12), k = go(0.35, 0.6), l = max(wide(w(0), s), wide(w(1), z, plain)) + 0.06
            rect(0, 0, l * go(0, 0.45, .both) * x, 0.008, c(1), r: 0.004)
            text(w(0), s, 0, 0.03 + s * 0.42 - (1 - k * x) * s * 1.2, c(0), clip: CGRect(x: -W, y: 0.006, width: W * 2, height: H)); text(w(1), z, 0, -0.035 - z * 0.42 + (1 - k * x) * z * 1.3, c(0), font: plain, clip: CGRect(x: -W, y: -H, width: W * 2, height: H - 0.006))
        case .marker:
            let ls = lines(0).flatMap { wrap($0, 0.13, W * 1.7) }, s = 0.13
            for (i, l) in ls.enumerated() {
                let y = (Double(ls.count - 1) / 2 - Double(i)) * s * 1.36, k = go(0.12 + Double(i) * 0.28, 0.5, .both), z = wide(l, s) + 0.07, left = -z / 2
                rect(left + z * k / 2 + z * (1 - x) / 2, y, z * k * x, s * 1.16, c(1), r: 0.014); text(l, s, 0, y, c(0), clip: CGRect(x: left + z * (1 - x), y: -H, width: z * k * x, height: H * 2))
            }
        case .drop, .wave:
            let s = fit(w(0), 0.3, W * 1.75), all = wide(w(0), s)
            for (i, (l, at)) in letters(w(0), s).enumerated() where l != " " {
                if g.design == .drop {
                    let k = min(max((t - Double(i) * 0.07) / 0.75, 0), 1), b = k < 0.4 ? 1 - pow(k / 0.4, 2) : k < 0.72 ? 0.26 * (1 - pow((k - 0.56) / 0.16, 2)) : 0.07 * (1 - pow((k - 0.86) / 0.14, 2)), out = Self.ease((length - t - Double(i) * 0.02) / 0.3, .both)
                    text(l, s, at - all / 2, max(0, b) * (H + 0.3) - (1 - out) * 0.25, i % 3 == 1 ? c(1) : c(0), shadow: true, a: min(k * 8, 1) * out, rot: (1 - k) * (i % 2 == 0 ? 25 : -25))
                } else { let k = go(Double(i) * 0.05, 0.45, .back), p = t * 3.4 - Double(i) * 0.55; text(l, s, at - all / 2, sin(p) * 0.032, i % 2 == 0 ? c(0) : c(1), shadow: true, a: min(1, k) * x, s: max(0.01, k), rot: cos(p) * 4) }
            }
        case .decode:
            let ls = lines(0).flatMap { wrap($0.uppercased(), 0.15, W * 1.6, "Menlo Bold") }, z = ls.map { fit($0, 0.16, W * 1.6, "Menlo Bold") }.min() ?? 0.16, set = Array("ABCDEFGHJKLMNPQRSTUVWXYZ0123456789#%&*+=<>"); var n = 0
            for (j, l) in ls.enumerated() {
                let all = wide(l, z, "Menlo Bold"), y = (Double(ls.count - 1) / 2 - Double(j)) * z * 1.35; rect(0, y, all + 0.08, z * 1.28, c(1), a: 0.72 * go(0, 0.2) * x)
                for (i, (q, at)) in letters(l, z, "Menlo Bold").enumerated() where q != " " { let done = 0.25 + Double(n) * 0.09; n += 1; if t > done - 0.7 { let r = set[abs((Int(t * 18) &* 31 &+ i &* 17 &+ j &* 7)) % set.count]; text(t > done ? q : String(r), z, at - all / 2, y, c(0), font: "Menlo Bold", a: (t > done ? 1 : 0.6) * x) } }
            }
        case .badge:
            let k = go(0, 0.5, .back) * x, s = w(0).uppercased() + " • ", ring = 0.15, rounds = max(1, Int((2 * .pi * ring / max(0.01, wide(s, 0.043, plain))).rounded())), all = String(repeating: s, count: rounds), len = wide(all, 0.043, plain); guard k > 0.01 else { return }
            shape("scallop", 0, 0, 0.4, 0.4, c(1), shadow: true, s: k, rot: t * 14) { Outline.star($0, 24, 0.93) }
            for (l, at) in letters(all, 0.043, plain) where l != " " { let q = at / len * 2 * .pi + t * 0.5; text(l, 0.043, sin(q) * ring * k, cos(q) * ring * k, c(0), font: plain, s: k, rot: q * 180 / .pi) }
            text(w(1), 0.13, 0, 0, c(0), room: 0.2, s: k)
        default: break
        }
    }

    func tags() {
        let x = bye(), l = -W + 0.02, k = go(0, 0.45), k2 = go(0.18, 0.45)
        switch g.design {
        case .tagLine:
            rect(l + 0.006, 0, 0.011, 0.16 * go(0, 0.35) * x, c(1), r: 0.0055); let r = CGRect(x: l + 0.03, y: -H, width: W * 2, height: H * 2)
            text(w(0), 0.075, l + 0.045 - (1 - k2 * x) * 0.5, 0.036, c(0), side: .left, shadow: true, room: 0.78, a: k2, clip: r); text(w(1), 0.046, l + 0.045 - (1 - go(0.28, 0.45) * x) * 0.5, -0.045, c(1), font: plain, side: .left, shadow: true, room: 0.78, a: k2, clip: r)
        case .tagBlock:
            let a = min(0.8, wide(w(0), 0.068) + 0.06), b = min(0.8, wide(w(1), 0.042, plain) + 0.05)
            rect(l + a * k * x / 2, 0.035, a * k * x, 0.105, c(0), r: 0.012); text(w(0), 0.068, l + 0.03, 0.035, Board.ink(c(0)), side: .left, room: 0.74, clip: CGRect(x: l, y: -H, width: a * k * x, height: H * 2))
            rect(l + b * k2 * x / 2, -0.055, b * k2 * x, 0.066, c(1), r: 0.01); text(w(1), 0.042, l + 0.025, -0.055, Board.ink(c(1)), font: plain, side: .left, room: 0.75, clip: CGRect(x: l, y: -H, width: b * k2 * x, height: H * 2))
        case .tagTwo:
            let a = min(0.76, wide(w(0).uppercased(), 0.068) + 0.09), b = min(0.72, wide(w(1), 0.042, plain) + 0.08), s = { (r: CGRect) in Outline.slant(r, 0.35) }
            shape("slant", l + 0.03 + b / 2 + 0.05 - (1 - k2 * x) * 1.2, -0.052, b, 0.062, c(1), a: k2, s); text(w(1), 0.042, l + 0.03 + b / 2 + 0.05 - (1 - k2 * x) * 1.2, -0.052, Board.ink(c(1)), font: plain, room: b - 0.05, a: k2)
            shape("slant", l + 0.02 + a / 2 - (1 - k * x) * 1.2, 0.035, a, 0.105, c(0), a: k, s); text(w(0).uppercased(), 0.068, l + 0.02 + a / 2 - (1 - k * x) * 1.2, 0.035, Board.ink(c(0)), room: a - 0.07, a: k)
        case .tagFace:
            let b = max(0.3, min(0.62, max(wide(w(0), 0.056), wide(w(1), 0.038, plain)) + 0.1)), z = go(0, 0.45, .back) * x
            rect(l + 0.085 + (b + 0.05) * k2 * x / 2, 0, (b + 0.05) * k2 * x, 0.13, c(0), r: 0.065); let q = CGRect(x: l + 0.085, y: -H, width: max(0, (b + 0.03) * k2 * x), height: H * 2)
            text(w(0), 0.056, l + 0.19, 0.022, Board.ink(c(0)), side: .left, room: b - 0.09, a: k2, clip: q); text(w(1), 0.038, l + 0.19, -0.036, c(1), font: plain, side: .left, room: b - 0.09, a: k2, clip: q)
            shape("disc", l + 0.09, 0, 0.176, 0.176, c(1), s: z) { CGPath(ellipseIn: $0, transform: nil) }; photo(0, l + 0.09, 0, 0.16, 0.16, r: 0.08, shadow: false, s: z)
        case .tagNews:
            let a = 1.48, m = min(0.4, wide(w(1), 0.05) + 0.06); let q = CGRect(x: -a / 2, y: -H, width: a * k * x, height: H * 2)
            rect(-a / 2 + a * k * x / 2, 0, a * k * x, 0.115, c(1)); text(w(0), 0.066, -a / 2 + 0.03 - (1 - k2) * 0.1, 0, c(2), side: .left, room: a - 0.06, a: k2, clip: q)
            let up = go(0.1, 0.35) * x; rect(-a / 2 + m / 2, 0.058 + 0.036 * up, m, 0.072 * up, c(0)); text(w(1), 0.046, -a / 2 + m / 2, 0.094 - (1 - up) * 0.06, Board.ink(c(0)), room: m - 0.04, a: up, clip: CGRect(x: -W, y: 0.058, width: W * 2, height: H))
            let low = go(0.3, 0.35) * x; rect(0, -0.0575 - 0.028 * low, a, 0.056 * low, c(2)); text(w(2), 0.036, -a / 2 + 0.03, -0.0855 + (1 - low) * 0.05, Board.ink(c(2)), font: plain, side: .left, room: a - 0.06, a: low, clip: CGRect(x: -W, y: -H, width: W * 2, height: H - 0.0575))
        case .tagCorner:
            let z = go(0, 0.45, .back) * x, b = min(0.46, wide(w(0), 0.045, plain))
            shape("pin", l + 0.035, (1 - min(1, z)) * 0.1, 0.05, 0.068, c(1), shadow: true, a: min(1, z), s: max(0.01, z), Outline.pin); text(w(0), 0.045, l + 0.08 - (1 - k2 * x) * 0.2, 0.002, c(0), font: plain, side: .left, shadow: true, room: 0.46, a: k2 * x); rect(l + 0.08 + b * k2 * x / 2, -0.036, b * k2 * x, 0.005, c(1))
        case .tagHandle:
            let b = min(0.56, wide(w(0), 0.062) + 0.1); text(w(1), 0.036, l + 0.035, 0.066 - (1 - k2 * x) * 0.05, c(1), font: plain, side: .left, shadow: true, a: k2 * x)
            rect(l + b * k * x / 2, -0.018, b * k * x, 0.1, c(0), r: 0.05); text(w(0), 0.062, l + 0.05, -0.018, Board.ink(c(0)), side: .left, room: b - 0.09, clip: CGRect(x: l, y: -H, width: max(0, b * k * x - 0.02), height: H * 2))
        default: break
        }
    }

    func pictures() {
        let x = bye(), n = max(1, photos.isEmpty ? g.design.plan.photos : photos.count)
        switch g.design {
        case .cardStack:
            let m = min(n, 8), cw = tall ? W * 1.35 : 0.86, ch = tall ? cw * 1.15 : 0.6, each = max(0.3, (length - 1.2) / Double(m))
            for i in 0..<m { let k = go(Double(i) * each, 0.55), later = min(3, max(0, (t - Double(i + 1) * each) / each)), rot = [-5.0, 4, -2, 6, -4, 3, -6, 2][i]; if k > 0 { photo(i, (1 - k) * (i % 2 == 0 ? -1.6 : 1.6), (1 - k) * -0.4 + later * 0.012 - (1 - x) * (H + 0.6), cw, ch, r: 0.02, border: 0.018, a: 1, s: 1.12 - 0.12 * k - later * 0.02, rot: rot * k + (1 - k) * 30) } }
        case .photoWall:
            let cols = tall ? 3 : 5, rows = tall ? 6 : 4, cw = tall ? W * 0.85 : 0.52, ch = cw * 0.68, gap = 0.03, k = go(0, 1.1, .both)
            let pace = max(0.25, g.pace ?? 1), wall = Board(g, unit: u, size: CGSize(width: W * 2 * u, height: H * 2 * u), at: t / pace, length: length / pace, photos: photos)
            rect(0, 0, W * 2, H * 2, c(0), a: min(1, k * 2) * x)
            for r in 0..<rows { for q in 0..<cols {
                let i = r * cols + q, z = go(0.05 * Double((i * 7) % 12), 0.5), way: Double = r % 2 == 0 ? 1 : -1
                let px: Double = (Double(q) - Double(cols - 1) / 2) * (cw + gap) + way * (t * 0.035 - 0.08), py: Double = (Double(r) - Double(rows - 1) / 2) * (ch + gap)
                wall.photo(i, px, py, cw, ch, r: 0.016, shadow: false, a: z * x, s: 0.8 + 0.2 * z)
            } }
            put(wall.out, wall.out.extent.isEmpty ? 0 : wall.out.extent.midX / u - W, wall.out.extent.isEmpty ? 0 : wall.out.extent.midY / u - H, s: 1.5 - 0.42 * k, rot: -7 * k, tiltX: 18 * k, tiltY: -14 * k)
        case .carousel:
            let m = max(5, min(n, 9)), cw = tall ? 0.62 : 0.66, ch = tall ? 0.82 : 0.48, rad = max(0.75, cw * Double(m) / 5.4), k = go(0, 0.7)
            let turn = t * 34 + (1 - k) * -120
            for (i, a) in (0..<m).map({ ($0, (Double($0) * 360 / Double(m) + turn) * .pi / 180) }).sorted(by: { cos($0.1) < cos($1.1) }) {
                let d = cos(a), far = 1 / (1 + (1 - d) * 0.42), side = sin(a) * 180 / .pi * 0.9; guard d > -0.75 else { continue }
                photo(i, sin(a) * rad * far, 0.02 * d, cw, ch, r: 0.024, a: min(1, (d + 0.75) * 2.2) * k * x, s: far * (0.7 + 0.3 * k), tiltY: max(-78, min(78, -side)))
            }
        case .polaroids:
            let m = min(n, tall ? 4 : 5), cw = tall ? 0.56 : min(0.52, W * 1.8 / Double(m)), ch = cw * 1.18, caps = lines(0)
            for i in 0..<m {
                let k = go(0.1 + Double(i) * 0.28, 0.5), f = Double(i) - Double(m - 1) / 2, px = tall ? (i % 2 == 0 ? -0.17 : 0.17) : f * cw * 0.94, py = tall ? -f * ch * 0.62 : (i % 2 == 0 ? 0.03 : -0.04), rot = [-6.0, 4, -3, 7, -5][i % 5]; guard k > 0 else { continue }
                let y = py + (1 - k) * 0.5 - (1 - x) * (H + 0.8), z = 1.5 - 0.5 * k; photo(i, px, y, cw, ch, r: 0.008, border: 0.024, foot: 0.085, a: min(1, k * 2), s: z, rot: rot)
                if i < caps.count { let q = rot * .pi / 180, d = -ch / 2 + 0.056; text(caps[i], 0.05, px + sin(q) * d * z, y + cos(q) * d * z, c(0), font: g.font ?? "Bradley Hand Bold", room: cw * 0.85, a: min(1, k * 2), s: z, rot: rot) }
            }
        case .filmStrip:
            let fh = tall ? 0.5 : 0.56, fw = tall ? W * 1.7 : fh * 1.45, gap = 0.024, step = (tall ? fh : fw) + gap, k = go(0, 0.6), slide = t * 0.2 + (1 - k) * 2.2 - (1 - x) * -2.2, bw = tall ? fw + 0.18 : W * 2.4, bh = tall ? H * 2.4 : fh + 0.18, m = max(n, 1)
            rect(0, 0, bw, bh, c(0), a: 1); let s = 0.036, far = tall ? H : W, holes = Int(far * 2 / 0.075) + 3, off = slide.truncatingRemainder(dividingBy: 0.075)
            for i in -1..<holes { let q = -far + Double(i) * 0.075 + (tall ? off : -off); for e in [-1.0, 1] { if tall { rect(e * (fw / 2 + 0.045), q, s, s * 1.25, "#F4F1EA", r: 0.008) } else { rect(q, e * (fh / 2 + 0.045), s * 1.25, s, "#F4F1EA", r: 0.008) } } }
            let from = Int((slide - far) / step) - 1; for i in from...(from + Int(far * 2 / step) + 3) { let q = Double(i) * step - slide, j = ((i % m) + m) % m; if tall { photo(j, 0, -q, fw, fh, r: 0.01, shadow: false) } else { photo(j, q, 0, fw, fh, r: 0.01, shadow: false) } }
        case .panels:
            let m = min(max(n, 2), 6), gap = 0.014
            for i in 0..<m { let k = go(Double(i) * 0.12, 0.6), out = 1 - Self.ease((length - t - Double(m - 1 - i) * 0.05) / 0.35, .both), way = i % 2 == 0 ? 1.0 : -1
                if tall { let h = (H * 2 - gap * Double(m - 1)) / Double(m); photo(i, way * ((1 - k) + out) * W * 2.1, H - h / 2 - Double(i) * (h + gap), W * 2, h, r: 0, shadow: false, s: 1) } else { let z = (W * 2 - gap * Double(m - 1)) / Double(m); photo(i, -W + z / 2 + Double(i) * (z + gap), way * ((1 - k) + out) * H * 2.1, z, H * 2, r: 0, shadow: false) } }
        case .floating:
            let k = go(0, 0.8), p = photos.first.map { $0.image.extent.width / max(1, $0.image.extent.height) } ?? 1.6, cw = min(W * 1.5, 0.74 * p), ch = cw / p, y = sin(t * 1.3) * 0.012 + (w(0).isEmpty ? 0 : 0.05)
            photo(0, 0, y - (1 - k) * 0.5, cw, ch, r: 0.028, a: min(1, k * 1.6) * x, s: 0.94 + 0.06 * k + t * 0.006, tiltX: 8 * (1 - k) + 4 + sin(t * 0.9) * 2, tiltY: -24 + 16 * k + sin(t * 0.7) * 7); text(w(0), 0.07, 0, y - ch / 2 - 0.09, c(0), shadow: true, room: W * 1.7, a: go(0.5, 0.4) * x)
        case .beforeAfter:
            let k = 0.5 + 0.5 * Self.ease(t / 0.7, .both) - 0.7 * Self.ease((t - 1.1) / 1.1, .both) + 0.2 * Self.ease((t - 2.5) / 0.8, .both), q = -W + W * 2 * min(max(k, 0), 1)
            photo(1, 0, 0, W * 2, H * 2, r: 0, shadow: false, a: x); photo(0, 0, 0, W * 2, H * 2, r: 0, shadow: false, a: x, clip: CGRect(x: -W, y: -H, width: max(0.001, q + W), height: H * 2))
            rect(q, 0, 0.01, H * 2, c(0), a: x); shape("disc", q, 0, 0.1, 0.1, c(0), shadow: true, a: x) { CGPath(ellipseIn: $0, transform: nil) }; for e in [-1.0, 1] { shape("tri", q + e * 0.022, 0, 0.022, 0.03, "#111113", a: x, rot: e * 90, Outline.triangle) }
            for (i, e) in [-1.0, 1].enumerated() where !w(i).isEmpty { let b = wide(w(i), 0.05) + 0.06; rect(e * (W - b / 2 - 0.05), H - 0.09, b, 0.085, "#000000", r: 0.0425, a: 0.55 * x); text(w(i), 0.05, e * (W - b / 2 - 0.05), H - 0.09, "#FFFFFF", a: x) }
        case .tiles:
            let cols = tall ? 3 : 4, rows = tall ? 5 : 3, cw = W * 2 / Double(cols), ch = H * 2 / Double(rows)
            for r in 0..<rows { for q in 0..<cols { let i = r * cols + q, st = Double(q + r) * 0.09, k = go(st, 0.6), o = Self.ease((length - t - Double(cols + rows - q - r) * 0.03) / 0.3, .both); photo(i, -W + cw * (Double(q) + 0.5), H - ch * (Double(r) + 0.5), cw + 0.002, ch + 0.002, r: 0, shadow: false, a: min(1, k * 3) * o, s: 0.6 + 0.4 * k, tiltY: (1 - k) * -88) } }
        case .phone:
            let k = go(0, 0.7, .back), y = -(1 - k) * 1.2 - (1 - x) * 1.4 + sin(t * 1.2) * 0.006, h = 0.9, z = 0.435, ty = sin(t * 0.8) * 6 - 8 * (1 - min(1, k)); guard k > 0.01 || t > 0.05 else { return }
            let i = sprite("phone|\(photos.first?.key ?? "-")|\(c(0))", z, h, margin: 0.07) { x, r in
                x.setShadow(offset: CGSize(width: 0, height: -0.02 * self.u), blur: 0.06 * self.u, color: CGColor(gray: 0, alpha: 0.55)); x.addPath(CGPath(roundedRect: r, cornerWidth: 0.07 * self.u, cornerHeight: 0.07 * self.u, transform: nil)); x.setFillColor(CGColor(gray: 0.32, alpha: 1)); x.fillPath(); x.setShadow(offset: .zero, blur: 0, color: nil)
                let e = r.insetBy(dx: 0.004 * self.u, dy: 0.004 * self.u); x.addPath(CGPath(roundedRect: e, cornerWidth: 0.066 * self.u, cornerHeight: 0.066 * self.u, transform: nil)); let q = RGBA(self.c(0)); x.setFillColor(CGColor(srgbRed: q.r, green: q.g, blue: q.b, alpha: 1)); x.fillPath()
            }
            put(i, 0, y, tiltY: ty); photo(0, 0, y, z - 0.034, h - 0.034, r: 0.055, shadow: false, tiltY: ty); rect(0, y + h / 2 - 0.047, 0.11, 0.028, "#000000", r: 0.014)
        case .browser:
            let k = go(0, 0.6), y = -(1 - k) * 0.35, z = 1.22, h = 0.76, a = min(1, k * 2) * x, s = 0.95 + 0.05 * k
            shape("window", 0, y, z, h, c(0), shadow: true, a: a, s: s) { CGPath(roundedRect: $0, cornerWidth: 0.022 * self.u, cornerHeight: 0.022 * self.u, transform: nil) }
            for (i, q) in ["#FF5F57", "#FEBC2E", "#28C840"].enumerated() { rect((-z / 2 + 0.036 + Double(i) * 0.032) * s, (y / s + h / 2 - 0.035) * s, 0.02, 0.02, q, r: 0.01, a: a) }
            rect(0, (y / s + h / 2 - 0.035) * s, 0.62, 0.044, "#FFFFFF", r: 0.012, a: a * 0.9); let show = String(w(0).prefix(Int(max(0, (t - 0.5) * 22)))); text(show, 0.026, 0, (y / s + h / 2 - 0.035) * s, "#3A3C44", font: plain, a: a)
            photo(0, 0, (y / s - 0.03) * s, z - 0.02, h - 0.08, r: 0.012, shadow: false, a: a * go(0.35, 0.5), s: s)
        default: break
        }
    }

    /// A number inside some words, and the words around it.
    func number(_ s: String) -> (String, Double, String, Int, Bool)? {
        guard let m = s.firstMatch(of: #/[\d][\d,]*(\.\d+)?/#) else { return nil }
        let d = String(m.0).replacingOccurrences(of: ",", with: ""); return (String(s[..<m.range.lowerBound]), Double(d) ?? 0, String(s[m.range.upperBound...]), m.1.map { $0.count - 1 } ?? 0, m.0.contains(","))
    }
    func shown(_ v: Double, _ places: Int, _ commas: Bool) -> String {
        let s = String(format: "%.\(places)f", v); guard commas else { return s }; let p = s.split(separator: ".", maxSplits: 1); var o = ""; for (i, ch) in p[0].reversed().enumerated() { if i > 0, i % 3 == 0 { o.append(",") }; o.append(ch) }
        return String(o.reversed()) + (p.count > 1 ? "." + p[1] : "")
    }
    func counted(_ s: String, _ k: Double) -> String { number(s).map { $0.0 + shown($0.1 * k, $0.3, $0.4) + $0.2 } ?? s }
    /// "Jan 20" is a name and a number.
    func pair(_ s: String) -> (String, Double, String) { let p = s.split(separator: " "); guard p.count > 1, let l = p.last, let n = number(String(l)) else { return (s, number(s)?.1 ?? 0, "") }; return (p.dropLast().joined(separator: " "), n.1, String(l)) }

    func numbers() {
        let x = bye()
        switch g.design {
        case .counter:
            let k = go(0.1, min(1.8, length * 0.55)), s = fit(w(0), 0.36, W * 1.7), a = go(0, 0.3) * x; text(counted(w(0), k), s, 0, 0.05, c(1), shadow: true, a: a, s: 1 + 0.05 * sin(min(1, k) * .pi)); text(w(1), 0.085, 0, 0.05 - s * 0.5 - 0.075, c(0), font: plain, shadow: true, room: W * 1.7, a: go(0.35, 0.4) * x)
        case .bars:
            let ls = lines(1).prefix(8).map(pair), top = max(1e-9, ls.map(\.1).max() ?? 1), bw = 1.14 / Double(max(ls.count, 1)), k0 = go(0, 0.4), base = -H + 0.17; guard !ls.isEmpty else { return }
            rect(0, 0, W * 2 - 0.02, H * 2 - 0.02, c(2), r: 0.035, a: 0.9 * k0 * x); text(w(0), 0.062, -W + 0.07, H - 0.09, c(1), side: .left, room: 1.1, a: k0 * x); rect(0, base, 1.16, 0.004, c(1), a: 0.35 * k0 * x)
            for (i, l) in ls.enumerated() { let k = go(0.25 + Double(i) * 0.1, 0.7), h = 0.42 * l.1 / top * k * x, px = -0.57 + bw * (Double(i) + 0.5), best = l.1 == top; rect(px, base + h / 2, min(0.16, bw * 0.62), h, c(0), r: 0.012, a: best ? 1 : 0.55); text(l.0, 0.04, px, base - 0.05, c(1), font: plain, room: bw * 0.9, a: 0.8 * k0 * x); text(counted(l.2, k), 0.044, px, base + h + 0.042, c(1), room: bw * 0.95, a: k * x) }
        case .ring:
            let v = min(1, max(0, (number(w(0))?.1 ?? 0) / 100)), k = go(0.1, 1.3, .both), a = go(0, 0.3) * x, arc = { (r: CGRect) -> CGPath in let p = CGMutablePath(); p.addArc(center: CGPoint(x: r.midX, y: r.midY), radius: r.width / 2, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true); return p }
            stroke("arc", 0, 0.05, 0.4, 0.4, c(2), line: 0.045, k: 1, a: a, arc); stroke("arc", 0, 0.05, 0.4, 0.4, c(0), line: 0.045, k: v * k, a: a, arc); text(counted(w(0), k), 0.13, 0, 0.05, c(1), shadow: true, room: 0.3, a: a); text(w(1), 0.055, 0, -0.235, c(1), font: plain, shadow: true, room: 0.54, a: go(0.4, 0.4) * x)
        case .checklist:
            let ls = lines(1).prefix(6), k0 = go(0, 0.4), gap = min(0.15, 0.56 / Double(max(ls.count, 1))), high = 0.2 + gap * Double(ls.count), top = high / 2, y0 = top - 0.22; rect(0, 0, W * 2 - 0.02, high, c(2), r: 0.035, a: 0.9 * k0 * x); text(w(0), 0.068, -W + 0.07, top - 0.09, c(1), side: .left, room: 0.95, a: k0 * x)
            let each = max(0.25, (length - 1.6) / Double(max(ls.count, 1)))
            for (i, l) in ls.enumerated() { let y = y0 - gap * (Double(i) + 0.15), k = go(0.2 + Double(i) * 0.1, 0.4), d = go(0.6 + Double(i) * each, 0.3, .back), z = min(0.07, gap * 0.55); rect(-W + 0.105, y, z, z, c(1), r: z * 0.25, a: 0.16 * k * x); if d > 0.01 { rect(-W + 0.105, y, z * d, z * d, c(0), r: z * 0.25, a: x); stroke("tick", -W + 0.105, y, z * 0.5, z * 0.38, Board.ink(c(0)), line: 0.009, k: go(0.7 + Double(i) * each, 0.25), a: x, Outline.tick) }; text(l, z * 0.82, -W + 0.17 - (1 - k) * 0.06, y, c(1), font: plain, side: .left, room: 0.85, a: k * x) }
        case .steps:
            let ls = lines(0).prefix(5), n = Double(max(ls.count, 1)), across = !tall, span = across ? min(W * 1.7, 0.5 * n) : H * 1.4, each = max(0.4, (length - 1.4) / n), now = min(ls.count - 1, Int(max(0, t - 0.4) / each)), k0 = go(0, 0.4) * x
            func spot(_ i: Double) -> (Double, Double) { let q = (i + 0.5) / n - 0.5; return across ? (q * span, 0.06) : (-W * 0.55, -q * span) }
            let a = spot(0), b = spot(n - 1), f = min(1, max(0, (t - 0.4) / each / max(1, n - 1))); if ls.count > 1 { if across { rect(0, 0.06, b.0 - a.0, 0.012, c(1), a: 0.3 * k0); rect(a.0 + (b.0 - a.0) * f / 2, 0.06, (b.0 - a.0) * f, 0.012, c(0), a: k0) } else { rect(a.0, 0, 0.012, a.1 - b.1, c(1), a: 0.3 * k0); rect(a.0, a.1 - (a.1 - b.1) * f / 2, 0.012, (a.1 - b.1) * f, c(0), a: k0) } }
            for (i, l) in ls.enumerated() { let p = spot(Double(i)), k = go(0.1 + Double(i) * 0.1, 0.45, .back), on = i <= now, z = 0.14 * max(0, k) * (i == now ? 1.12 : 1); rect(p.0, p.1, z, z, on ? c(0) : c(2), r: z / 2, a: x); text("\(i + 1)", 0.075, p.0, p.1, on ? Board.ink(c(0)) : c(1), a: min(1, k) * x); if across { for (j, q) in wrap(l, 0.06, span / n * 0.92, plain, most: 3).enumerated() { text(q, 0.06, p.0, p.1 - 0.14 - Double(j) * 0.072, c(1), font: plain, shadow: true, room: span / n * 0.95, a: (on ? 1 : 0.55) * min(1, k) * x) } } else { text(l, 0.075, p.0 + 0.13, p.1, c(1), font: plain, side: .left, shadow: true, room: W * 1.25, a: (on ? 1 : 0.55) * min(1, k) * x) } }
        case .versus:
            let k = go(0, 0.5), z = go(0.35, 0.4, .back) * x, o = (1 - k) + (1 - x)
            if tall { rect(0, H / 2 + o * H, W * 2, H, c(0)); rect(0, -H / 2 - o * H, W * 2, H, c(1)); text(w(0).uppercased(), 0.24, 0, H / 2 + o * H, Board.ink(c(0)), room: W * 1.6); text(w(1).uppercased(), 0.24, 0, -H / 2 - o * H, Board.ink(c(1)), room: W * 1.6) }
            else { let s = { (r: CGRect) in Outline.lean(r, 0.12, right: true) }, q = { (r: CGRect) in Outline.lean(r, 0.12, right: false) }, m = W * 1.12; shape("leanR", -W + m / 2 - 0.0 - o * W * 1.2, 0, m, H * 2, c(0), s); shape("leanL", W - m / 2 + o * W * 1.2, 0, m, H * 2, c(1), q); text(w(0).uppercased(), 0.22, -W * 0.5 - o * W * 1.2, 0, Board.ink(c(0)), room: W * 0.72); text(w(1).uppercased(), 0.22, W * 0.5 + o * W * 1.2, 0, Board.ink(c(1)), room: W * 0.72) }
            if !w(2).isEmpty { rect(0, 0, 0.24 * max(0, z), 0.24 * max(0, z), c(2), r: 0.12); text(w(2), 0.1, 0, 0, Board.ink(c(2)), room: 0.18, s: max(0.01, z), rot: (1 - min(1, z)) * -90) }
        case .timeline:
            let ls = lines(0).prefix(6), n = Double(max(ls.count, 1)), across = !tall, span = (across ? W : H) * 1.7, run = max(0.8, length - 1.4), k = go(0.1, run, .line)
            if across { rect(-span / 2 + span * k / 2, 0, span * k, 0.01, c(1), a: x) } else { rect(-W * 0.62, span / 2 - span * k / 2, 0.01, span * k, c(1), a: x) }
            for (i, l) in ls.enumerated() {
                let q = (Double(i) + 0.5) / n, p = -span / 2 + span * q, z = go(0.1 + run * q - 0.1, 0.35, .back), part = l.split(separator: " ", maxSplits: 1).map(String.init), head = part.count > 1 ? part[0] : "", rest = part.last ?? ""; guard z > 0.01 else { continue }
                if across { let up = i % 2 == 0 ? 1.0 : -1; rect(p, 0, 0.05 * z, 0.05 * z, c(0), r: 0.025, a: x); rect(p, up * 0.06, 0.005, 0.07 * min(1, z), c(0), a: x); text(head, 0.095, p, up * (head.isEmpty ? 0 : up > 0 ? 0.24 : 0.155), c(0), shadow: true, room: span / n * 1.5, a: min(1, z) * x); for (j, m) in wrap(rest, 0.055, span / n * 1.5, plain, most: 2).enumerated() { text(m, 0.055, p, up > 0 ? 0.155 - Double(j) * 0.0 + (j == 1 ? -0.0 : 0) - Double(j) * 0.062 + (wrap(rest, 0.055, span / n * 1.5, plain, most: 2).count > 1 ? 0.03 : 0) : -0.24 - Double(j) * 0.066, c(1), font: plain, shadow: true, a: min(1, z) * x) } }
                else { rect(-W * 0.62, -p, 0.05 * z, 0.05 * z, c(0), r: 0.025, a: x); text(head, 0.1, -W * 0.62 + 0.08, -p + 0.035, c(0), side: .left, shadow: true, room: W * 1.3, a: min(1, z) * x); text(rest, 0.058, -W * 0.62 + 0.08, -p - 0.05, c(1), font: plain, side: .left, shadow: true, room: W * 1.4, a: min(1, z) * x) }
            }
        case .threeStats:
            let ls = lines(0).prefix(4), n = Double(max(ls.count, 1))
            for (i, l) in ls.enumerated() { let p = l.split(separator: " ", maxSplits: 1).map(String.init), k = go(0.05 + Double(i) * 0.22, 0.5), q = (Double(i) + 0.5) / n - 0.5, px = tall ? 0 : q * W * 1.75, py = (tall ? -q * H * 1.5 : 0) - (1 - k) * 0.12, room = tall ? W * 1.6 : W * 1.6 / n, s = fit(p[0], 0.24, room); text(counted(p[0], go(0.1 + Double(i) * 0.22, 1)), s, px, py + 0.05, c(0), shadow: true, a: k * x); text(p.count > 1 ? p[1] : "", 0.068, px, py - s * 0.42 - 0.035, c(1), font: plain, shadow: true, room: room, a: k * x); if !tall, i > 0 { rect(px - W * 0.875 / n, 0.01, 0.004, 0.26 * k, c(1), a: 0.4 * x) } }
        case .progress:
            let k = min(1, t / max(0.1, length)); rect(0, -0.012, 1.46, 0.022, c(1), r: 0.011, a: go(0, 0.3)); rect(-0.73 + 1.46 * k / 2, -0.012, max(0.022, 1.46 * k), 0.022, c(0), r: 0.011, a: go(0, 0.3)); text(w(0), 0.036, -0.73, 0.022, "#FFFFFF", font: plain, side: .left, shadow: true, a: go(0, 0.3))
        default: break
        }
    }

    func social() {
        let x = bye(), k = go(0, 0.45, .back)
        switch g.design {
        case .subscribe:
            let press = min(1.6, length * 0.45), dn = t > press - 0.12 && t < press + 0.08, on = t > press, s = max(0.01, k * x) * (dn ? 0.93 : 1), word = on ? w(1) : w(0), b = min(0.52, max(wide(w(0), 0.075), wide(w(1), 0.075)) + 0.1), ring = Self.ease((t - press) / 0.1, .out), bell = -b / 2 + b + 0.075
            let q = on ? exp(-(t - press) * 3) * sin((t - press) * 34) * 22 : 0; rect(-0.05 * s, 0, b * s, 0.13 * s, on ? c(2) : c(0), r: 0.065 * s); text(word, 0.075, -0.05 * s, 0, Board.ink(on ? c(2) : c(0)), room: b - 0.07, s: s)
            rect((bell - 0.03) * s, 0, 0.13 * s, 0.13 * s, on ? c(0) : c(2), r: 0.065 * s); shape("bell", (bell - 0.03) * s, 0.002 * s, 0.056, 0.066, "#FFFFFF", s: s, rot: q, Outline.bell)
            let m = Self.ease((t - 0.45) / max(0.2, press - 0.6), .both), out = Self.ease((t - press - 0.35) / 0.5, .both); shape("cursor", 0.24 - 0.2 * m + 0.25 * out, -0.24 + 0.2 * m - 0.25 * out, 0.05, 0.07, c(1), shadow: true, a: min(1, max(0, t - 0.3) * 5) * (1 - out) * x, s: dn ? 0.86 : 1, Outline.pointer); _ = ring
        case .like:
            for i in 0..<11 { let st = 0.35 + Double(i) * 0.17, q = (t - st) / 1.6; guard q > 0, q < 1 else { continue }; let r = [0.5, 0.05, 0.85, 0.3, 1, 0.15, 0.65, 0.4, 0.95, 0.0, 0.72][i]; shape("heart", (r - 0.5) * 0.3 + sin(q * 7 + r * 6) * 0.03, -0.18 + q * 0.5, 0.07 + r * 0.05, 0.07 + r * 0.05, c(0), a: min(1, q * 8) * (1 - q * q) * x, s: 1, rot: (r - 0.5) * 40, Outline.heart) }
            let beat = 1 + 0.1 * max(0, sin(t * 6)) * go(0.3, 0.2); shape("heart", 0, -0.2, 0.17, 0.16, c(0), shadow: true, s: max(0.01, k * x) * beat, Outline.heart); text(w(0), 0.06, 0, -0.32, c(1), shadow: true, a: go(0.2, 0.3) * x)
        case .chat:
            let ls = lines(0).prefix(8), each = max(0.5, (length - 1.2) / Double(max(ls.count, 1))), s = 0.052; var heights: [Double] = [], split: [[String]] = []
            for l in ls { let p = wrap(l.hasPrefix(">") ? String(l.dropFirst()).trimmingCharacters(in: .whitespaces) : l, s, 0.56, plain, most: 4); split.append(p); heights.append(Double(max(1, p.count)) * s * 1.3 + 0.045) }
            // New messages push the older ones up.
            var y = -H + 0.05; for i in ls.indices.reversed() {
                let mine = ls[i].hasPrefix(">"), st = 0.1 + Double(i) * each, q = go(st, 0.35, .back), up = go(st, 0.3); guard up > 0 else { continue }
                let b = (split[i].map { wide($0, s, plain) }.max() ?? 0) + 0.075, h = heights[i], px = mine ? W - 0.03 - b / 2 : -W + 0.03 + b / 2, z = max(0.01, q), hex = mine ? c(0) : c(1), my = y + h / 2; y += (h + 0.022) * up
                rect(px + (mine ? 1 : -1) * (1 - z) * b / 2, my, b * z, h * z, hex, r: 0.04, a: x); for (j, p) in split[i].enumerated() { text(p, s, px - b / 2 + 0.0375, my + (Double(split[i].count - 1) / 2 - Double(j)) * s * 1.3, Board.ink(hex), font: plain, side: .left, a: go(st + 0.1, 0.2) * x) }
            }
        case .comment:
            let ls = wrap(w(1), 0.05, 0.82, plain, most: 3), z = 0.94 + 0.06 * min(1, k), a = go(0, 0.3) * x, y0 = Double(ls.count) * 0.032; shape("commentcard", 0, 0, 1.06, 0.3, c(0), shadow: true, a: a, s: z) { CGPath(roundedRect: $0, cornerWidth: 0.04 * self.u, cornerHeight: 0.04 * self.u, transform: nil) }
            photo(0, -0.435, 0, 0.13, 0.13, r: 0.065, shadow: false, a: a, s: z); text(w(0), 0.044, -0.335, y0 + 0.012, c(1), side: .left, room: 0.5, a: a); for i in 0..<5 { shape("star", 0.275 + Double(i) * 0.05, y0 + 0.014, 0.042, 0.042, c(2), a: x, s: max(0.01, go(0.5 + Double(i) * 0.1, 0.3, .back))) { Outline.star($0, 5, 0.42) } }
            for (i, l) in ls.enumerated() { text(l, 0.05, -0.335, y0 - 0.06 - Double(i) * 0.066, c(1), font: plain, side: .left, a: go(0.25 + Double(i) * 0.12, 0.35) * x * 0.85) }
        case .notification:
            let q = go(0, 0.55, .back), y = (1 - q) * 0.3 + (1 - x) * 0.35, a = min(1, go(0, 0.2)) * x; shape("note", 0, y, 0.92, 0.2, c(0), shadow: true, a: a * 0.97) { CGPath(roundedRect: $0, cornerWidth: 0.05 * self.u, cornerHeight: 0.05 * self.u, transform: nil) }
            rect(-0.375, y, 0.11, 0.11, c(2), r: 0.028, a: a); shape("bell", -0.375, y, 0.05, 0.06, Board.ink(c(2)), a: a, rot: exp(-t * 1.5) * sin(t * 26) * 18, Outline.bell); text(w(0).uppercased(), 0.027, -0.295, y + 0.058, c(1), font: plain, side: .left, track: 0.05, a: a * 0.55); text("now", 0.028, 0.42, y + 0.058, c(1), font: plain, side: .right, a: a * 0.45); text(w(1), 0.046, -0.295, y + 0.008, c(1), side: .left, room: 0.71, a: a); text(w(2), 0.038, -0.295, y - 0.05, c(1), font: plain, side: .left, room: 0.71, a: a * 0.75)
        case .search:
            let b = 1.04 * go(0, 0.5), n = Int(max(0, (t - 0.5) / max(0.03, min(0.07, (length - 1.6) / Double(max(1, w(0).count)))))), s = String(w(0).prefix(n)), z = 0.055, a = go(0, 0.2) * x, done = n >= w(0).count; shape("pill", 0, 0, 1.04, 0.125, c(0), shadow: true, a: a, sx: max(0.12, b / 1.04)) { CGPath(roundedRect: $0, cornerWidth: $0.height / 2, cornerHeight: $0.height / 2, transform: nil) }
            let size = fit(w(0), z, 0.8, plain), q = wide(s, size, plain); text(s, size, -0.43, 0, c(1), font: plain, side: .left, a: a); if !done || Int(t * 2.4) % 2 == 0 { rect(-0.43 + (s.isEmpty ? 0 : q) + 0.008, 0, 0.005, 0.06, c(1), a: a * go(0.4, 0.1)) }
            stroke("glass", 0.45, 0, 0.05, 0.05, c(1), line: 0.008, k: 1, a: a * go(0.3, 0.2), s: done ? 1 + 0.25 * max(0, sin(min(1, (t - 0.5 - Double(w(0).count) * 0.05) * 3) * .pi)) : 1, Outline.glass)
        case .nowPlaying:
            let a = go(0, 0.3) * x, dx = -(1 - go(0, 0.5)) * 0.3; shape("player", dx, 0, 0.88, 0.22, c(0), shadow: true, a: a * 0.95) { CGPath(roundedRect: $0, cornerWidth: 0.035 * self.u, cornerHeight: 0.035 * self.u, transform: nil) }
            photo(0, dx - 0.335, 0, 0.16, 0.16, r: 0.018, shadow: false, a: a); text(w(0), 0.056, dx - 0.225, 0.042, c(1), side: .left, room: 0.45, a: a); text(w(1), 0.038, dx - 0.225, -0.012, c(1), font: plain, side: .left, room: 0.45, a: a * 0.65)
            rect(dx + 0.085, -0.066, 0.62, 0.008, c(1), r: 0.004, a: a * 0.25); let p = min(1, t / max(1, length)); rect(dx - 0.225 + 0.62 * p / 2, -0.066, max(0.008, 0.62 * p), 0.008, c(2), r: 0.004, a: a); for i in 0..<5 { let h = 0.02 + 0.06 * abs(sin(t * (5 + Double(i) * 1.3) + Double(i))); rect(dx + 0.3 + Double(i) * 0.02, 0.035, 0.011, h, c(2), r: 0.005, a: a) }
        case .poll:
            let ls = lines(1).prefix(4).map(pair), k0 = go(0, 0.4), all = ls.map(\.1).reduce(0, +), gap = min(0.135, 0.42 / Double(max(ls.count, 1))), high = 0.18 + gap * Double(ls.count), top = high / 2; rect(0, 0, W * 2 - 0.02, high, c(2), r: 0.035, a: 0.92 * k0 * x); text(w(0), 0.062, -W + 0.06, top - 0.085, c(1), side: .left, room: 0.88, a: k0 * x)
            for (i, l) in ls.enumerated() { let y = top - 0.21 - Double(i) * gap, k = go(0.6 + Double(i) * 0.12, 0.9), v = all > 0 ? l.1 / all : 0, best = l.1 == ls.map(\.1).max(); rect(0, y, 0.88, gap * 0.78, c(1), r: 0.02, a: 0.1 * k0 * x); rect(-0.44 + 0.88 * v * k / 2, y, 0.88 * v * k, gap * 0.78, c(0), r: 0.02, a: (best ? 1 : 0.45) * x); text(l.0, 0.05, -0.41, y, c(1), font: plain, side: .left, room: 0.6, a: k0 * x); text(counted(l.2, k), 0.05, 0.41, y, c(1), side: .right, a: k0 * x) }
        default: break
        }
    }

    func ends() {
        let x = bye()
        switch g.design {
        case .countdown:
            let n = min(20, max(1, Int(w(0).filter(\.isNumber)) ?? 3)), end = w(1).isEmpty ? n : n + 1, each = length / Double(end), i = min(end - 1, Int(t / each)), q = t / each - Double(i), k = Self.ease(q / 0.25, .back), last = i == n, fade = q > 0.85 ? 1 - (q - 0.85) / 0.15 : 1
            if !last { stroke("arc", 0, 0, 0.62, 0.62, c(0), line: 0.012, k: 1, a: 0.25) { r in CGPath(ellipseIn: r, transform: nil) }; stroke("sweep", 0, 0, 0.62, 0.62, c(2), line: 0.03, k: 1 - q) { r in let p = CGMutablePath(); p.addArc(center: CGPoint(x: r.midX, y: r.midY), radius: r.width / 2, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true); return p } }
            text(last ? w(1) : "\(n - i)", last ? 0.5 : 0.4, 0, 0, last ? c(2) : c(0), shadow: true, room: W * 1.7, a: min(1, q * 8) * fade, s: 1.5 - 0.5 * k)
        case .chapter:
            let k = go(0, 0.5, .both), o = go(0.25, 0.5), s = fit(w(1), 0.15, W * 1.5); rect(-W + W * k + W * (1 - x), 0, W * 2 * k * x, H * 2, c(0)); let card = CGRect(x: -W + W * 2 * (1 - x), y: -H, width: W * 2 * k * x, height: H * 2); text(w(0), 0.62, tall ? 0 : W * 0.55, tall ? H * 0.42 : -0.05, c(2), outline: 0.008, a: 0.35 * o, s: 1 + t * 0.012, clip: card)
            rect(-W * 0.82 + 0.05 * o, s * 0.72 + 0.035, 0.1 * o, 0.01, c(2), clip: card); text(w(0), 0.065, -W * 0.82 + 0.13, s * 0.72 + 0.035, c(2), side: .left, a: o, clip: card); text(w(1), s, -W * 0.82, 0 - (1 - o) * 0.06, c(1), side: .left, a: o, clip: card)
        case .curtains:
            for i in 0..<3 { let a = Self.ease((t - Double(i) * 0.12) / 0.55, .both), b = Self.ease((length - t - Double(2 - i) * 0.08) / 0.45, .both), z = W * 2 * a; rect(-W + z / 2 + W * 2 * (1 - b), 0, z, H * 2, c(i), clip: CGRect(x: -W, y: -H, width: W * 2, height: H * 2)) }
            let s = fit(w(0), 0.24, W * 1.6), b = Self.ease((length - t - 0.25) / 0.3, .both); for (i, (l, at)) in letters(w(0), s).enumerated() where l != " " { let k = go(0.55 + Double(i) * 0.03, 0.4, .back); text(l, s, at - wide(w(0), s) / 2, -(1 - k) * 0.12, c(3), a: min(1, max(0, k)) * b) }
        case .endScreen:
            let k = go(0, 0.4); rect(0, 0, W * 2, H * 2, c(0), a: k * x); text(w(0), 0.12, 0, tall ? H * 0.74 : H * 0.7, c(1), room: W * 1.7, a: go(0.1, 0.4) * x)
            let vw = tall ? W * 1.6 : W * 0.88, vh = vw * 9 / 16, a = go(0.25, 0.5), b = go(0.4, 0.5, .back), vx = tall ? 0 : -W * 0.28, vy = tall ? H * 0.2 : -0.06, rx = tall ? 0 : W * 0.53, ry = tall ? -H * 0.45 : -0.03, d = 0.34
            stroke("slot", vx, vy, vw, vh, c(2), line: 0.008, k: a, dash: 0.03, a: x) { CGPath(roundedRect: $0, cornerWidth: 0.02 * self.u, cornerHeight: 0.02 * self.u, transform: nil) }; text(w(1), 0.055, vx, vy, c(1), font: plain, room: vw * 0.8, a: a * x)
            stroke("round", rx, ry, d, d, c(2), line: 0.008, k: min(1, b), dash: 0.03, a: x) { CGPath(ellipseIn: $0, transform: nil) }; text(w(2), 0.055, rx, ry, c(1), font: plain, room: d * 0.8, a: min(1, b) * x)
        case .credits:
            let ls = w(0).components(separatedBy: "\n"), s = 0.07, h = s * 1.45, all = Double(ls.count) * h, y0 = -H - 0.1 + (all + H * 2 + 0.2) * min(1, t / length); var head = true
            for (i, l) in ls.enumerated() { let q = l.trimmingCharacters(in: .whitespaces), y = y0 - Double(i) * h; if q.isEmpty { head = true; continue }; if abs(y) < H + 0.1 { text(q, head ? s * 0.72 : s, 0, y, head ? c(1) : c(0), font: head ? plain : bold, shadow: true, room: W * 1.7) }; head = false }
        case .bigQuote:
            let ls = wrap(w(0), 0.12, min(W * 1.5, 1.35), g.font ?? "Baskerville SemiBold", most: 5), f = g.font ?? "Baskerville SemiBold", top = Double(ls.count) * 0.075; let m = go(0, 0.5, .back)
            text("“", 0.5, 0, top + 0.02, c(1), font: "Baskerville Bold", a: min(1, m) * x, s: max(0.01, m)); for (i, l) in ls.enumerated() { let k = go(0.25 + Double(i) * 0.2, 0.55); text(l, 0.12, 0, top - 0.09 - Double(i) * 0.15 - (1 - k) * 0.06, c(0), font: f, shadow: true, a: k * x) }
            let y = top - 0.09 - Double(ls.count) * 0.15 - 0.02, k = go(0.4 + Double(ls.count) * 0.2, 0.4); text(w(1).isEmpty ? "" : "— " + w(1), 0.058, 0, y, c(1), font: plain, shadow: true, a: k * x)
        default: break
        }
    }
}
