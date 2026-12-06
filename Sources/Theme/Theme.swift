import SwiftUI
import UIKit

enum CDSColors {
    // Iconic Apple Music Rose-Crimson Accent System
    static let brand = Color(red: 0.980, green: 0.141, blue: 0.235)         // #FA243C
    static let brandAccent = Color(red: 1.000, green: 0.216, blue: 0.373)   // #FF375F
    static let brandDarkInk = Color(red: 1.000, green: 0.322, blue: 0.443)  // #FF5271

    static let danger = Color(red: 1.000, green: 0.231, blue: 0.188)        // #FF3B30
    static let success = Color(red: 0.188, green: 0.722, blue: 0.349)       // #30B859
    static let warning = Color(red: 1.000, green: 0.584, blue: 0.000)       // #FF9500

    // Apple Music Album-Art Multi-Stop Gradients
    static let heroLiveGradient: [Color] = [
        Color(red: 0.980, green: 0.141, blue: 0.235),
        Color(red: 0.910, green: 0.118, blue: 0.420),
        Color(red: 0.580, green: 0.165, blue: 0.855)
    ]

    static let heroUpcomingGradient: [Color] = [
        Color(red: 0.145, green: 0.388, blue: 0.922),
        Color(red: 0.369, green: 0.361, blue: 0.902),
        Color(red: 0.686, green: 0.322, blue: 0.871)
    ]

    static let heroFreeGradient: [Color] = [
        Color(red: 0.047, green: 0.529, blue: 0.945),
        Color(red: 0.165, green: 0.690, blue: 0.847),
        Color(red: 0.176, green: 0.769, blue: 0.525)
    ]

    static let brandGradient: LinearGradient = LinearGradient(
        colors: [brand, brandAccent],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.black
            : Color(red: 0.961, green: 0.961, blue: 0.969) // #F5F5F7
    }

    static func card(_ scheme: ColorScheme, style: StyleMode = .lively) -> Color {
        if scheme == .dark {
            return style == .texture
                ? Color(red: 0.125, green: 0.125, blue: 0.135)
                : Color(red: 0.110, green: 0.110, blue: 0.118) // #1C1C1E
        }
        return style == .texture
            ? Color(red: 0.988, green: 0.988, blue: 0.996)
            : Color.white
    }

    static func elevatedSurface(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.173, green: 0.173, blue: 0.180) // #2C2C2E
            : Color(red: 0.949, green: 0.949, blue: 0.961) // #F2F2F5
    }

    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.07)
    }

    static func specularStroke(_ scheme: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: scheme == .dark
                ? [Color.white.opacity(0.22), Color.white.opacity(0.06)]
                : [Color.white.opacity(0.85), Color.black.opacity(0.07)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static func inkPrimary(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.961, green: 0.961, blue: 0.969) // #F5F5F7
            : Color(red: 0.067, green: 0.067, blue: 0.075) // #111113
    }

    static func inkSecondary(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.596, green: 0.596, blue: 0.616) // #98989D
            : Color(red: 0.431, green: 0.431, blue: 0.451) // #6E6E73
    }

    static func brandForeground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? brandDarkInk : brand
    }

    static func brandSoft(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.980, green: 0.141, blue: 0.235).opacity(0.20)
            : Color(red: 0.980, green: 0.141, blue: 0.235).opacity(0.10)
    }

    /// 12 deterministic Apple-tuned vibrant hues for courses & album-art tiles.
    private static let hues: [Double] = [348, 16, 36, 145, 174, 198, 214, 236, 262, 286, 316, 334]

    private static func hueIndex(for name: String) -> Int {
        var hash: UInt64 = 5381
        for b in name.utf8 { hash = ((hash << 5) &+ hash) &+ UInt64(b) }
        return Int(hash % UInt64(hues.count))
    }

    static func coursePalette(for name: String, scheme: ColorScheme) -> (bg: Color, fg: Color, border: Color) {
        let hue = hues[hueIndex(for: name)] / 360.0
        if scheme == .dark {
            let bg = Color(hue: hue, saturation: 0.52, brightness: 0.26)
            let fg = Color(hue: hue, saturation: 0.22, brightness: 0.96)
            let border = Color(hue: hue, saturation: 0.55, brightness: 0.48).opacity(0.55)
            return (bg, fg, border)
        } else {
            let bg = Color(hue: hue, saturation: 0.16, brightness: 0.97)
            let fg = Color(hue: hue, saturation: 0.78, brightness: 0.36)
            let border = Color(hue: hue, saturation: 0.32, brightness: 0.86)
            return (bg, fg, border)
        }
    }

    /// Vibrant Apple Music album-art gradient pair for a given course name.
    static func courseArtworkColors(for name: String) -> [Color] {
        let idx = hueIndex(for: name)
        let h1 = hues[idx] / 360.0
        let h2 = (hues[idx] + 24).truncatingRemainder(dividingBy: 360.0) / 360.0
        return [
            Color(hue: h1, saturation: 0.78, brightness: 0.92),
            Color(hue: h2, saturation: 0.85, brightness: 0.68)
        ]
    }
}

extension StyleMode {
    var cardRadius: CGFloat {
        switch self {
        case .classic: return 16
        case .minimal: return 14
        case .texture: return 18
        case .lively: return 20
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
                    .stroke(CDSColors.hairline(scheme), lineWidth: 0.5)
            )
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.28 : 0.045),
                radius: scheme == .dark ? 8 : 10,
                y: scheme == .dark ? 3 : 4
            )
    }
}

extension View {
    func cdsCard(style: StyleMode = .lively, padding: CGFloat = 14) -> some View {
        modifier(CDSCardModifier(style: style, padding: padding))
    }
}
