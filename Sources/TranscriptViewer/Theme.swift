import SwiftUI
import AppKit

// The colours and type of the web viewer, in light and dark.
func nsHex(_ v: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
}
func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(nsColor: NSColor(name: nil, dynamicProvider: { ap in
        ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? nsHex(dark) : nsHex(light)
    }))
}
enum Th {
    static let bg = dyn(0xffffff, 0x161616)
    static let fg = dyn(0x1b1b1b, 0xe6e6e6)
    static let mut = dyn(0x666666, 0x9a9a9a)
    static let rule = dyn(0xd9d9d9, 0x3a3a3a)
    static let acc = dyn(0x901a1e, 0xe0787c)
    static let cur = dyn(0xf6eeee, 0x2a1f20)
    static let tier = dyn(0x555555, 0xa8a8a8)
    static let b1 = dyn(0xd6e0ea, 0x2f3d4c)
    static let b2 = dyn(0xe3e0d4, 0x45412f)
    static let b3 = dyn(0xd9e6d8, 0x2f4330)
    static let b4 = dyn(0xe6e6e6, 0x3a3a3a)
    static let panel = dyn(0xf6f6f6, 0x1f1f1f)
    /// The transcript's own ground: a warm off-white, so that the text reads as a page beside the video side.
    static let paper = dyn(0xfbf9f4, 0x1b1a18)
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { Font.custom("Helvetica Neue", size: size).weight(weight) }
    static func mono(_ size: CGFloat) -> Font { Font.custom("Menlo", size: size) }
    static func tint(_ kind: String) -> Color { kind == "t" ? b1 : kind == "g" ? b2 : kind == "p" ? b3 : b4 }
}

let speakerColours: [Color] = [
    dyn(0xc4661f, 0xe0934f), dyn(0x3b5b8c, 0x86a6d6), dyn(0x4f8a50, 0x86c287),
    dyn(0x7a4a99, 0xb894d1), dyn(0x8a7a1f, 0xd1c16a), dyn(0x2e8a8a, 0x7fcfcf)]
let speakerLight: [Color] = [
    Color(red: 0.95, green: 0.68, blue: 0.42), Color(red: 0.64, green: 0.77, blue: 0.96), Color(red: 0.64, green: 0.86, blue: 0.64),
    Color(red: 0.81, green: 0.66, blue: 0.91), Color(red: 0.88, green: 0.82, blue: 0.48), Color(red: 0.56, green: 0.84, blue: 0.84)]
let accent = Th.acc

/// The round-ended buttons of the control row.
struct Pill: ButtonStyle {
    var square = false
    var on = false
    var width: CGFloat? = nil       // a fixed width, for a button whose label changes
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Th.ui(12.5))
            .lineLimit(1).fixedSize()
            .foregroundStyle(on ? Th.acc : Th.fg)
            .frame(width: square ? 26 : width, height: 28)
            .padding(.horizontal, square || width != nil ? 0 : 8)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Th.cur : (configuration.isPressed ? Th.rule : Th.bg)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Th.acc.opacity(0.6) : Th.rule, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// The square-cornered buttons of the transcript tools.
struct Boxed: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Th.ui(15))
            .foregroundStyle(Th.fg)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 3).fill(Th.bg))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(configuration.isPressed ? Th.mut : Th.rule, lineWidth: 1))
    }
}

/// The small dark buttons that sit on the video.
struct OnVideo: ButtonStyle {
    var on = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(on ? Color.black : Color.white)
            .frame(minWidth: 24, minHeight: 24).padding(.horizontal, 5)
            .background(RoundedRectangle(cornerRadius: 3).fill(on ? Color.white : Color.black.opacity(configuration.isPressed ? 0.85 : 0.62)))
            .contentShape(Rectangle())
    }
}
