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
                    Picker(tr("File"), selection: $choice.format) {
                        ForEach(Format.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker(tr("Layout"), selection: $choice.layout) {
                        ForEach(ExportLayout.allCases) { Text($0.title).tag($0) }
                    }
                    Picker(tr("Days"), selection: $choice.wholeWeek) {
                        Text(tr("Every day this week")).tag(true)
                        if days(false).isEmpty == false { Text(tr("Only {}", Week.names[store.day])).tag(false) }
                    }
                } footer: {
                    Text(tr(choice.format == .pdf ? "Each day starts on its own page." : "One sheet per day. Opens in Excel and Microsoft 365."))
                }
                Section {
                    if let file {
                        Button(tr("Preview")) { preview = file }
                        ShareLink(tr("Share or save"), item: file)
                    } else if let failure {
                        Text(failure)
                    } else {
                        ProgressView()
                    }
                }
            }
            .navigationTitle(tr("Export"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Done")) { dismiss() } }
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
            return choice.layout.table(plan, title: Week.longDay(date), sheetName: Week.shortDay(date))
        }
        let start = Week.format(Week.date(first.day, store.monday), "yyyy-MM-dd")
        let name = tr(plans.count > 1 ? "Day plan {} week" : "Day plan {}", start)
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appendingPathComponent(name).appendingPathExtension(choice.format == .pdf ? "pdf" : "xlsx")
            let data = choice.format == .pdf ? PDFWriter.document(tables) : ExcelWriter.workbook(tables)
            try data.write(to: target, options: .atomic)
            file = target
        } catch {
            failure = tr("The file could not be made. {}", error.localizedDescription)
        }
    }
}
