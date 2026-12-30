import CoreImage
import Foundation
import Testing
@testable import ManiaicCore

struct LookTests {
    private let r = CGRect(x: 10, y: 20, width: 320, height: 180)
    /// Something with light, dark, colour and edges in it.
    private var picture: CIImage {
        let g = CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: 10, y: 20), "inputPoint1": CIVector(x: 330, y: 200), "inputColor0": CIColor(red: 0.1, green: 0.15, blue: 0.4), "inputColor1": CIColor(red: 1, green: 0.8, blue: 0.5)])!.outputImage!.cropped(to: r)
        return CIImage(color: CIColor(red: 0.95, green: 0.95, blue: 0.9)).cropped(to: CGRect(x: 200, y: 110, width: 40, height: 40)).composited(over: CIImage(color: CIColor(red: 0.6, green: 0.1, blue: 0.1)).cropped(to: CGRect(x: 60, y: 60, width: 50, height: 60)).composited(over: g))
    }
    private func bits(_ i: CIImage) -> [UInt8] { var p = [UInt8](repeating: 0, count: 80 * 45 * 4); Renderer.ctx.render(i.transformed(by: CGAffineTransform(translationX: -10, y: -20).concatenating(CGAffineTransform(scaleX: 0.25, y: 0.25))), toBitmap: &p, rowBytes: 320, bounds: CGRect(x: 0, y: 0, width: 80, height: 45), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)); return p }
    private func apart(_ a: [UInt8], _ b: [UInt8]) -> Double { zip(a, b).reduce(0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count) }

    @Test(arguments: Effect.allCases.filter { ![.rounded, .blurredBackdrop, .greenScreen].contains($0) }) func everyEffectShowsAndKeepsTheFrame(_ e: Effect) {
        let i = picture, plain = bits(i), times = [0.3, 0.9, 1.7, 2.6, 4.1], shown = times.map { bits(Effects.draw(e, i, 0.8, at: $0)) }
        #expect(shown.map { x in zip(x, plain).count { abs(Int($0) - Int($1)) > 5 } }.max()! > 60, "\(e) changes nothing")
        for (n, t) in times.enumerated() {
            let o = Effects.draw(e, i, 0.8, at: t); #expect(o.extent.contains(r.insetBy(dx: 1, dy: 1)), "\(e) leaves edges empty: \(o.extent)")
            #expect(stride(from: 3, to: shown[n].count, by: 4).allSatisfy { shown[n][$0] > 250 }, "\(e) is see-through at \(t)")
            #expect(apart(bits(o), shown[n]) < 0.25, "\(e) isn't the same twice")
        }
        #expect(bits(Effects.draw(e, i, 0, at: 1)) == plain, "\(e) at nothing should do nothing")
    }
    @Test(arguments: Filter.allCases) func everyFilterShowsAndHasAStrength(_ f: Filter) {
        let i = picture, plain = bits(i), full = apart(bits(f.on(i, 1)), plain), half = apart(bits(f.on(i, 0.5)), plain)
        if f == .none { #expect(full == 0) } else { #expect(full > 2, "\(f) changes nothing"); #expect(half > full * 0.25 && half < full * 0.8, "\(f): half is \(half) of \(full)") }
        #expect(bits(f.on(i, 0)) == plain)
    }
    /// Flashing faster than three times a second can hurt people.
    @Test func flashingStaysSafe() {
        let v = stride(from: 0.0, to: 4, by: 1.0 / 60).map { t in bits(Effects.draw(.strobe, picture, 1, at: t)).reduce(0.0) { $0 + Double($1) } }, top = v.max()!, low = v.min()!; var flashes = 0, up = false
        for x in v { if x > low + (top - low) * 0.6, !up { up = true; flashes += 1 } else if x < low + (top - low) * 0.3 { up = false } }
        #expect(flashes <= 12, "\(flashes) in four seconds")
    }
    @Test func strengthIsKept() throws {
        var l = Look(); l.filter = .tealOrange; l.filterAmount = 0.4; #expect(try JSONDecoder().decode(Look.self, from: JSONEncoder().encode(l)) == l)
        var p = Look(); p.take([.colour], from: l); #expect(p.filterAmount == 0.4); p.clear(.colour); #expect(p.filterAmount == nil && p.isPlain)
    }
}
