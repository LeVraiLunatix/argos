import SwiftUI
import UIKit

/// Colors of the validated mockups, light and dark.
enum Theme {
    static let paper = dynamic(0xF4EFE6, 0x0E1A1E)
    static let ink = dynamic(0x1C2A2E, 0xEDE7DB)
    static let soft = dynamic(0x55666A, 0x9DB0B4)
    static let blue = dynamic(0x0F5C6E, 0x7CC4D4)
    static let onBlue = dynamic(0xFFFFFF, 0x08252C)
    static let warn = dynamic(0x9A4524, 0xF2A684)
    static let peach = dynamic(0xF2A684, 0xF2A684)

    private static func dynamic(_ light: Int, _ dark: Int) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

extension Font {
    /// Titles, in Instrument Serif. It runs small, hence sizes above the system ones.
    static func serif(_ style: Font.TextStyle) -> Font {
        let size: CGFloat
        switch style {
        case .largeTitle: size = 42
        case .title: size = 34
        case .title2: size = 28
        default: size = 25
        }
        return .custom("InstrumentSerif-Regular", size: size, relativeTo: style)
    }
}

/// Paper, concentric lines and a light grain, behind every screen.
struct PaperBackground: View {
    var body: some View {
        ZStack {
            Theme.paper
            Canvas { context, size in
                let center = CGPoint(x: size.width - 60, y: 70)
                for radius in [60.0, 100, 142, 196] {
                    let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                    context.stroke(Path(ellipseIn: rect), with: .color(Theme.blue.opacity(0.14)), lineWidth: 1)
                }
            }
            Image(uiImage: Self.grain).resizable(resizingMode: .tile).opacity(0.05)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private static let grain: UIImage = {
        UIGraphicsImageRenderer(size: CGSize(width: 120, height: 120)).image { context in
            for x in 0..<120 {
                for y in 0..<120 {
                    UIColor(white: CGFloat.random(in: 0...1), alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }()
}

/// The eye of Argos: concentric rings and a pupil.
struct ArgosEye: View {
    var size: CGFloat

    var body: some View {
        ZStack {
            Circle().stroke(Theme.blue.opacity(0.3), lineWidth: 1)
            Circle().stroke(Theme.blue.opacity(0.6), lineWidth: 1).padding(size * 0.14)
            Circle().stroke(Theme.blue, lineWidth: 1).padding(size * 0.26)
            Circle().fill(Theme.blue).padding(size * 0.38)
            Circle().fill(Theme.peach).frame(width: size * 0.06).offset(x: size * 0.04, y: -size * 0.04)
        }
        .frame(width: size, height: size)
    }
}

extension View {
    /// A glass card.
    func card(_ radius: CGFloat = 22) -> some View {
        glassEffect(.regular, in: .rect(cornerRadius: radius))
    }
}
