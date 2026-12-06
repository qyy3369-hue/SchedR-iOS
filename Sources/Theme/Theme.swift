import SwiftUI

enum CDSColors {
    static let brand = Color(red: 0.090, green: 0.294, blue: 0.557)       // #174B8E
    static let brandAccent = Color(red: 0.165, green: 0.471, blue: 0.839) // #2A78D6
    static let brandDarkInk = Color(red: 0.541, green: 0.706, blue: 0.941) // #8AB4F0

    static let danger = Color(red: 0.773, green: 0.188, blue: 0.188)      // #C53030
    static let success = Color(red: 0.000, green: 0.478, blue: 0.000)     // #007A00
    static let warning = Color(red: 0.604, green: 0.404, blue: 0.000)     // #9A6700

    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.043, green: 0.043, blue: 0.043) : Color(red: 0.929, green: 0.929, blue: 0.945)
    }

    static func card(_ scheme: ColorScheme, style: StyleMode = .lively) -> Color {
        if scheme == .dark {
            return Color(red: 0.141, green: 0.141, blue: 0.149)
        }
        return style == .texture
            ? Color(red: 0.973, green: 0.976, blue: 0.992)
            : Color(red: 0.984, green: 0.984, blue: 0.992)
    }

    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.10)
    }

    static func inkPrimary(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.937, green: 0.937, blue: 0.949) : Color(red: 0.043, green: 0.043, blue: 0.043)
    }

    static func inkSecondary(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.761, green: 0.761, blue: 0.784) : Color(red: 0.322, green: 0.322, blue: 0.349)
    }

    static func brandForeground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? brandDarkInk : brand
    }

    static func brandSoft(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.075, green: 0.173, blue: 0.310) : Color(red: 0.910, green: 0.929, blue: 0.957)
    }

    /// 12 cool-biased deterministic hues matching Android CDS course palettes.
    private static let hues: [Double] = [30, 95, 120, 150, 180, 205, 215, 240, 265, 290, 320, 340]

    static func coursePalette(for name: String, scheme: ColorScheme) -> (bg: Color, fg: Color, border: Color) {
        var hash: UInt64 = 5381
        for b in name.utf8 { hash = ((hash << 5) &+ hash) &+ UInt64(b) }
        let hue = hues[Int(hash % UInt64(hues.count))] / 360.0
        if scheme == .dark {
            let bg = Color(hue: hue, saturation: 0.42, brightness: 0.28)
            let fg = Color(hue: hue, saturation: 0.25, brightness: 0.93)
            let border = Color(hue: hue, saturation: 0.45, brightness: 0.45).opacity(0.6)
            return (bg, fg, border)
        } else {
            let bg = Color(hue: hue, saturation: 0.20, brightness: 0.96)
            let fg = Color(hue: hue, saturation: 0.70, brightness: 0.32)
            let border = Color(hue: hue, saturation: 0.35, brightness: 0.80)
            return (bg, fg, border)
        }
    }
}

extension StyleMode {
    var cardRadius: CGFloat {
        switch self {
        case .classic: return 14
        case .minimal: return 10
        case .texture: return 16
        case .lively: return 18
        }
    }
}

struct CDSCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var style: StyleMode = .lively
    var padding: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: style.cardRadius, style: .continuous)
                    .fill(CDSColors.card(scheme, style: style))
            )
            .overlay(
                RoundedRectangle(cornerRadius: style.cardRadius, style: .continuous)
                    .stroke(CDSColors.hairline(scheme), lineWidth: 0.7)
            )
    }
}

extension View {
    func cdsCard(style: StyleMode = .lively, padding: CGFloat = 14) -> some View {
        modifier(CDSCardModifier(style: style, padding: padding))
    }
}
