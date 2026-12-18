import SwiftUI
import UIKit

func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
    func c(_ v: UInt32) -> UIColor { UIColor(red: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1) }
    return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? c(dark) : c(light) })
}

/// The same colours and type as Chil on the Mac.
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
    static let paper = dyn(0xfcf6dc, 0x211e14)     // the transcript's page: a pale yellow, as on the Mac
    static let speakers = [dyn(0xc4661f, 0xe0934f), dyn(0x3b5b8c, 0x86a6d6), dyn(0x4f8a50, 0x86c287), dyn(0x7a4a99, 0xb894d1), dyn(0x8a7a1f, 0xd1c16a), dyn(0x2e8a8a, 0x7fcfcf)]
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { Font.custom("Helvetica Neue", size: size).weight(weight) }
    static func mono(_ size: CGFloat) -> Font { Font.custom("Menlo", size: size) }
    static func tint(_ kind: String) -> Color { kind == "t" ? b1 : kind == "g" ? b2 : kind == "p" ? b3 : b4 }
}

struct Pill: ButtonStyle {
    var on = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Th.ui(14)).foregroundStyle(on ? Th.acc : Th.fg).lineLimit(1).fixedSize()
            .padding(.horizontal, 7).frame(minWidth: 34, minHeight: 38)
            .background(RoundedRectangle(cornerRadius: 6).fill(configuration.isPressed ? Th.rule : Th.panel))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Th.acc : Th.rule, lineWidth: 1))
    }
}
