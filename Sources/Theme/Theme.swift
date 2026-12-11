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

    static let brandGradient: LinearGradient = LinearGradient(
        colors: [brand, brandAccent],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func canvas(_ scheme: ColorScheme) -> Color {
        Color(uiColor: .systemGroupedBackground)
    }

    static func card(_ scheme: ColorScheme, style: StyleMode = .lively) -> Color {
        Color(uiColor: .secondarySystemGroupedBackground)
    }

    static func elevatedSurface(_ scheme: ColorScheme) -> Color {
        Color(uiColor: .tertiarySystemGroupedBackground)
    }

    static func hairline(_ scheme: ColorScheme) -> Color {
        Color(uiColor: .separator).opacity(scheme == .dark ? 0.50 : 0.35)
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
        Color(uiColor: .label)
    }

    static func inkSecondary(_ scheme: ColorScheme) -> Color {
        Color(uiColor: .secondaryLabel)
    }

    static func brandForeground(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? brandDarkInk : brand
    }

    static func brandSoft(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.980, green: 0.141, blue: 0.235).opacity(0.20)
            : Color(red: 0.980, green: 0.141, blue: 0.235).opacity(0.10)
    }

    static func coursePalette(_ scheme: ColorScheme) -> (bg: Color, fg: Color, border: Color) {
        (card(scheme), inkPrimary(scheme), hairline(scheme))
    }

}

enum IconAccent {
    case blue, teal, purple, amber, rose

    func ink(_ scheme: ColorScheme) -> Color {
        let colors: (light: UInt32, dark: UInt32)
        switch self {
        case .blue: colors = (0x536F99, 0x9BB6DC)
        case .teal: colors = (0x417B73, 0x91C7BC)
        case .purple: colors = (0x79658F, 0xBAA8D0)
        case .amber: colors = (0x916844, 0xD5AD84)
        case .rose: colors = (0x945D71, 0xD5A0B2)
        }
        let rgb = scheme == .dark ? colors.dark : colors.light
        return Color(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }

    func wash(_ scheme: ColorScheme) -> Color {
        ink(scheme).opacity(scheme == .dark ? 0.16 : 0.10)
    }
}

extension QuickAppID {
    var iconAccent: IconAccent {
        switch self {
        case .timetable, .seat: return .blue
        case .ujing, .friends, .freeClassroom: return .teal
        case .grades, .exams, .homework, .cet, .kaoyan, .notices: return .purple
        case .express, .power, .pddCode, .pddPending, .tbCode, .tbPending, .cainiao, .jd, .xhs: return .amber
        }
    }
}

extension AppRoute {
    var iconAccent: IconAccent {
        switch self {
        case .express: return .amber
        case .freeClassroom: return .teal
        case .power: return .amber
        case .seat: return .blue
        case .chaoxing, .homework: return .purple
        case .friends: return .teal
        }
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
                color: Color.black.opacity(scheme == .dark ? 0.18 : 0.03),
                radius: 8,
                y: 3
            )
    }
}

extension View {
    func cdsCard(style: StyleMode = .lively, padding: CGFloat = 14) -> some View {
        modifier(CDSCardModifier(style: style, padding: padding))
    }
}
