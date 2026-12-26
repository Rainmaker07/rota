import QuickLook
import SwiftUI

struct ExportView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var choice = Choice()
    @State private var file: URL?
    @State private var preview: URL?
    @State private var failure: String?

    enum Format: String, CaseIterable { case pdf = "PDF", excel = "Excel" }

    struct Choice: Hashable {
        var format = Format.pdf
        var layout = ExportLayout.daySheet
        var wholeWeek = true
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("File", selection: $choice.format) {
                        ForEach(Format.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Layout", selection: $choice.layout) {
                        ForEach(ExportLayout.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Days", selection: $choice.wholeWeek) {
                        Text("Every day this week").tag(true)
                        if days(false).isEmpty == false { Text("Only \(Week.names[store.day])").tag(false) }
                    }
                } footer: {
                    Text(choice.format == .pdf ? "Each day starts on its own page." : "One sheet per day. Opens in Excel and Microsoft 365.")
                }
                Section {
                    if let file {
                        Button("Preview") { preview = file }
                        ShareLink("Share or save", item: file)
                    } else if let failure {
                        Text(failure)
                    } else {
                        ProgressView()
                    }
                }
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .onChange(of: choice.format) { _, format in
                choice.layout = format == .pdf ? .daySheet : .halfHourGrid
            }
            .task(id: choice) { make() }
            .quickLookPreview($preview)
        }
    }

    private func days(_ wholeWeek: Bool) -> [DayPlan] {
        (store.plan?.days ?? []).filter { wholeWeek || $0.day == store.day }
    }

    private func make() {
        file = nil
        failure = nil
        let plans = days(choice.wholeWeek)
        guard let first = plans.first else { return }
        let tables = plans.map { plan -> ExportTable in
            let date = Week.date(plan.day, store.monday)
            return choice.layout.table(plan, title: Week.format(date, "EEEE d MMMM"), sheetName: Week.format(date, "EEE d MMM"))
        }
        let start = Week.format(Week.date(first.day, store.monday), "yyyy-MM-dd")
        let name = "Day plan \(start)\(plans.count > 1 ? " week" : "")"
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appendingPathComponent(name).appendingPathExtension(choice.format == .pdf ? "pdf" : "xlsx")
            let data = choice.format == .pdf ? PDFWriter.document(tables) : ExcelWriter.workbook(tables)
            try data.write(to: target, options: .atomic)
            file = target
        } catch {
            failure = "The file could not be made. \(error.localizedDescription)"
        }
    }
}
