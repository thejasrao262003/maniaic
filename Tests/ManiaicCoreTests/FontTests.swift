import AppKit
import Testing
@testable import ManiaicCore

struct FontTests {
    @Test func theSameFontAtEverySize() { for n in ["Avenir Next Heavy", "Futura", "Georgia", "Menlo", "No such font"] { for z in [9.0, 40, 211.5] { let f = TextPainter.font(n, z); #expect(abs(Double(f.pointSize) - z) < 1e-9); if let direct = NSFont(name: n, size: z) { #expect(f.fontName == direct.fontName && abs(f.capHeight - direct.capHeight) < 0.001) } } } }
    @Test func manyThreadsAtOnce() async { await withTaskGroup(of: Void.self) { g in for i in 0..<400 { g.addTask { _ = TextPainter.font(["Avenir Next Heavy", "Futura", "Georgia", "Nope \(i)"][i % 4], Double(10 + i)) } } } }
}
