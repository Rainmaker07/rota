import SwiftUI

/// The app's colours. In light mode activities look exactly as they do in the exports.
enum Palette {
    static let blue = Color("AccentColor")
    static let office = dynamic(light: 0xD5DCF8, dark: 0x3A4160)
    static let pause = hex(0xFFB224)
    static let ink = hex(0x1F2430)
    static let flexible = dynamic(light: 0xEEF0F3, dark: 0x2C2E33)
    static let warning = dynamic(light: 0xC62828, dark: 0xFF6B6B)

    static func fill(_ activity: Activity) -> Color {
        switch activity {
        case .customers: return blue
        case .backOffice: return office
        case .breakTime: return pause
        case .task: return hex(0x0F7B6C)
        case .flexible: return flexible
        }
    }

    /// Readable on top of `fill`.
    static func text(_ activity: Activity) -> Color {
        switch activity {
        case .customers, .task: return .white
        case .breakTime: return ink
        case .backOffice, .flexible: return .primary
        }
    }

    static func symbol(_ activity: Activity) -> String {
        switch activity {
        case .customers: return "person.2.fill"
        case .backOffice: return "desktopcomputer"
        case .breakTime: return "cup.and.saucer.fill"
        case .task: return "checkmark"
        case .flexible: return "circle.dotted"
        }
    }

    static func symbol(_ absence: Absence) -> String {
        absence == .holiday ? "sun.max.fill" : "cross.case.fill"
    }

    private static let shifts: [(fill: Color, text: Color)] = [
        (hex(0xF3E3B5), ink), (hex(0x5B3E96), .white), (hex(0xF7C9D9), ink),
        (hex(0x8C2F5A), .white), (hex(0xC9E4A5), ink), (hex(0x5B4636), .white),
    ]

    /// Shifts are coloured by their place in the list, starting again after six. None of these
    /// colours stands for an activity on the Day screen.
    static func shift(_ index: Int) -> (fill: Color, text: Color) { shifts[index % shifts.count] }

    private static func hex(_ value: Int) -> Color { Color(ui(value)) }

    private static func dynamic(light: Int, dark: Int) -> Color {
        Color(UIColor { ui($0.userInterfaceStyle == .dark ? dark : light) })
    }

    private static func ui(_ hex: Int) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
