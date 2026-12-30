import SwiftUI
import ManiaicCore

// Command Line Tools ship without the SwiftUI macro plugin, so `@State` (now a macro) can't expand.
// The property wrapper behind it still exists under this name.
typealias ViewState = SwiftUI.State
// These names exist in both SwiftUI and ManiaicCore.
typealias Canvas = SwiftUI.Canvas
typealias Frame = ManiaicCore.Canvas
typealias Transition = ManiaicCore.Transition

extension NSColor {
    convenience init(hex: UInt32, _ a: CGFloat = 1) {
        self.init(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
    }
    var ui: Color { Color(nsColor: self) }
}

/// Neutral greys so footage is judged fairly; one warm accent for "you are here" and "look at this".
enum Theme {
    static let base = NSColor(hex: 0x111113)
    static let card = NSColor(hex: 0x1B1B1E)
    static let raised = NSColor(hex: 0x2A2A2E)
    static let hover = NSColor(hex: 0x36363B)
    static let hairline = NSColor(white: 1, alpha: 0.07)
    static let text = NSColor(hex: 0xF3F3F4)
    static let second = NSColor(hex: 0xA3A3AB)
    static let faint = NSColor(hex: 0x808089)
    static let accent = NSColor(hex: 0xFFB454)
    static let clip = NSColor(hex: 0x24465A)
    static let clipTop = NSColor(hex: 0x2F5B75)
    static let wave = NSColor(hex: 0x8CC4E4)
    static let title = NSColor(hex: 0x7A4A6B)
    static let caption = NSColor(hex: 0x5C4B8E)
    static let overlay = NSColor(hex: 0x3A6150)
    static let sound = NSColor(hex: 0x1F4A41)
    static let soundWave = NSColor(hex: 0x6CC5AB)
    static let adjust = NSColor(hex: 0x6B5330)
    static let hot = NSColor(hex: 0xFF6B5E)
}

func clock(_ s: Double, tenths: Bool = false) -> String {
    let s = max(0, s), m = Int(s) / 60
    if m >= 60 { return String(format: "%d:%02d:%02d", m / 60, m % 60, Int(s) % 60) }
    return tenths ? String(format: "%d:%04.1f", m, (s * 10).rounded(.down) / 10 - Double(m * 60)) : String(format: "%d:%02d", m, Int(s) % 60)
}

extension View {
    func card() -> some View {
        background(Theme.card.ui).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline.ui))
    }
}

struct PillButton: ButtonStyle {
    var main = false
    @Environment(\.isEnabled) private var on
    @ViewState private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize()
            .foregroundStyle(main ? Theme.base.ui : Theme.text.ui).padding(.horizontal, 14).frame(height: 30)
            .background((main ? Theme.text : over && on ? Theme.hover : Theme.raised).ui, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(on ? (c.isPressed ? 0.75 : 1) : 0.4).onHover { over = $0 }
    }
}

struct IconButton: ButtonStyle {
    var size = 28.0
    @Environment(\.isEnabled) private var on
    @ViewState private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.foregroundStyle(Theme.text.ui).frame(width: size, height: size)
            .background(over && on ? Theme.raised.ui : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle()).opacity(on ? (c.isPressed ? 0.6 : 1) : 0.35).onHover { over = $0 }
    }
}
