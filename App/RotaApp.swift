import SwiftUI

@main
struct RotaApp: App {
    @StateObject private var store = Store()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(store)
        }
        .onChange(of: phase) { _, phase in
            if phase == .active { store.comeBack() } else { store.saveNow() }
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
        .overlay(alignment: .top) {
            if let note = store.undoNote {
                Text(note.text)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.thickMaterial, in: Capsule())
                    .shadow(radius: 6, y: 2)
                    .padding(.top, 52)
                    .allowsHitTesting(false)
                    .task(id: note.id) {
                        try? await Task.sleep(for: .seconds(3))
                        if !Task.isCancelled { store.undoNote = nil }
                    }
            }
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

struct UndoButton: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        Button(tr("Undo"), systemImage: "arrow.uturn.backward") { withAnimation { store.undo() } }
            .disabled(!store.canUndo)
    }
}
