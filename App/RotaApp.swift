import SwiftUI

@main
struct RotaApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(store)
        }
    }
}

enum AppTab: Hashable { case week, day, fairness, setup }

struct RootView: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        TabView(selection: $store.tab) {
            WeekView()
                .tabItem { Label(tr("Week"), systemImage: "calendar") }.tag(AppTab.week)
            DayView()
                .tabItem { Label(tr("Day"), systemImage: "chart.bar.xaxis") }.tag(AppTab.day)
            FairnessView()
                .tabItem { Label(tr("Fairness"), systemImage: "scalemass") }.tag(AppTab.fairness)
            SetupView()
                .tabItem { Label(tr("Set-up"), systemImage: "slider.horizontal.3") }.tag(AppTab.setup)
        }
        // Switching language redraws every screen.
        .id(store.language)
        .environment(\.locale, store.language.locale)
        .tint(Palette.blue)
        .alert(tr("Couldn’t save or open your data"), isPresented: $store.showsProblem) {
            Button(tr("OK"), role: .cancel) {}
        } message: {
            Text(store.problem)
        }
    }
}

enum Palette {
    static let blue = Color("AccentColor")
    static let office = dynamic(light: 0xD5DCF8, dark: 0x3A4160)
    static let pause = Color(red: 1, green: 0.698, blue: 0.141)
    static let ink = Color(red: 0.07, green: 0.08, blue: 0.11)

    static func fill(_ activity: Activity) -> Color {
        switch activity {
        case .customers: return blue
        case .backOffice: return office
        case .breakTime: return pause
        case .task: return .primary
        case .flexible: return Color(.systemGray4)
        }
    }

    /// Shifts are coloured by their place in the list, starting again after six.
    static func shift(_ index: Int) -> (fill: Color, text: Color) {
        let choices: [(Color, Color)] = [
            (office, .primary), (blue, .white), (Color(red: 0.62, green: 0.87, blue: 0.80), ink),
            (Color(red: 0.42, green: 0.20, blue: 0.55), .white), (Color(red: 1, green: 0.80, blue: 0.55), ink),
            (Color(red: 0.05, green: 0.40, blue: 0.40), .white),
        ]
        return choices[index % choices.count]
    }

    private static func dynamic(light: Int, dark: Int) -> Color {
        Color(UIColor { trait in
            let hex = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}
