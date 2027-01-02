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
        var layout = ExportLayout.own
        var wholeWeek = true
    }

    var body: some View {
        NavigationStack {
            Form {
                if store.planIsOutOfDate {
                    Section {
                        Label(tr("The week or set-up changed since this plan. Run it again from Week."),
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Palette.warning)
                    }
                }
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
                        if !days(false).isEmpty { Text(tr("Only {}", Week.names[store.day])).tag(false) }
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
            .task(id: choice) { await make() }
            .quickLookPreview($preview)
        }
    }

    private func days(_ wholeWeek: Bool) -> [DayPlan] {
        (store.plan?.days ?? []).filter { wholeWeek || $0.day == store.day }
    }

    private func make() async {
        file = nil
        failure = nil
        let wanted = choice, monday = store.monday
        let plans = days(wanted.wholeWeek)
        guard let first = plans.first else { return }
        let start = Week.format(Week.date(first.day, monday), "yyyy-MM-dd")
        let name = tr(plans.count > 1 ? "Day plan {} week" : "Day plan {}", start)
        // Drawing a week takes a moment, so it happens away from the screen.
        let settings = store.data.settings
        let result = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
            Result { try Self.write(plans, wanted, settings, monday, name) }
        }.value
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let url): file = url
        case .failure(let error): failure = tr("The file could not be made. {}", error.localizedDescription)
        }
    }

    nonisolated private static func write(_ plans: [DayPlan], _ choice: Choice, _ settings: Settings, _ monday: Date,
                                          _ name: String) throws -> URL {
        // One folder per choice, so that a file being shared is never replaced by another.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Export", isDirectory: true)
            .appendingPathComponent(choice.layout.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(name).appendingPathExtension(choice.format == .pdf ? "pdf" : "xlsx")
        let data: Data
        if choice.layout == .own {
            // One page a day, or one a floor each day.
            let floors: [Floor?] = settings.activeFloors.isEmpty ? [nil] : settings.activeFloors
            let pages = plans.flatMap { plan -> [(name: String, page: SheetPage)] in
                let date = Week.date(plan.day, monday)
                return floors.enumerated().map { number, floor -> (name: String, page: SheetPage) in
                    let page = SheetPage(plan, date: Week.format(date, tr("d MMM yyyy")), settings: settings, floor: floor)
                    // Excel allows 31 characters and no slashes or brackets, and each name once.
                    let name = floor.map { " \(number + 1) \($0.name)" } ?? ""
                    let clean = (Week.shortDay(date) + name).filter { !"[]:*?/\\".contains($0) }
                    return (name: String(clean.prefix(31)), page: page)
                }
            }
            data = choice.format == .pdf ? PDFWriter.document(pages.map(\.page)) : ExcelWriter.workbook(pages)
        } else {
            let tables = plans.map { plan -> ExportTable in
                let date = Week.date(plan.day, monday)
                return choice.layout.table(plan, title: Week.longDay(date), sheetName: Week.shortDay(date))
            }
            data = choice.format == .pdf ? PDFWriter.document(tables) : ExcelWriter.workbook(tables)
        }
        try data.write(to: target, options: .atomic)
        return target
    }
}
