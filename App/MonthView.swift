import SwiftUI

/// Makes a month's rota and shows what it comes to.
struct MonthView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var month = ""
    @State private var result: RotaResult?
    @State private var isMaking = false
    @State private var asksToReplace = false
    @State private var files: [URL] = []

    /// This month and the six after it.
    private var months: [String] {
        (0...6).compactMap { offset in
            Week.calendar.date(byAdding: .month, value: offset, to: store.today).map { String(dayKey($0, Week.calendar).prefix(7)) }
        }
    }

    private var isMade: Bool { store.data.settings.rotaMonths.contains(month) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(tr("Month"), selection: $month) {
                        ForEach(months, id: \.self) { Text(title($0)).tag($0) }
                    }
                    Button {
                        if store.hasShifts(inMonth: month) { asksToReplace = true } else { make() }
                    } label: {
                        HStack(spacing: 8) {
                            if isMaking { ProgressView() }
                            Text(isMaking ? tr("Making the rota…") : isMade ? tr("Make it again") : tr("Make the rota"))
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(isMaking || store.data.people.isEmpty)
                } footer: {
                    Text(tr("A month is the weeks that start in it. Days before today, holidays and sick days stay as they are. Set contracts and time off under Set-up, Team, and how many people you need under Staffing."))
                }
                Section {
                    NavigationLink(tr("Holidays and days off")) { TimeOffPage(month: month) }
                }
                if let result, store.hasShifts(inMonth: month) {
                    hoursSection(result)
                    if !result.problems.isEmpty {
                        Section(tr("To check")) {
                            ForEach(result.problems, id: \.self) {
                                Label($0, systemImage: "exclamationmark.triangle.fill").font(.footnote)
                            }
                        }
                    }
                    weeksSection
                    Section(tr("Share or save")) {
                        ForEach(files, id: \.self) { file in
                            ShareLink(file.pathExtension == "pdf" ? "PDF" : "Excel", item: file)
                        }
                    }
                }
            }
            .navigationTitle(tr("Monthly rota"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(tr("Done")) { dismiss() } }
            .onAppear {
                if month.isEmpty {
                    let shown = String(Week.key(store.monday).prefix(7))
                    month = months.contains(shown) ? shown : months.first ?? ""
                }
                refresh()
            }
            .onChange(of: month) { refresh() }
            // Time off may have changed meanwhile.
            .onChange(of: store.data.people) { refresh() }
            .confirmationDialog(tr("Replace the shifts of {}?", title(month)), isPresented: $asksToReplace,
                                titleVisibility: .visible) {
                Button(tr("Make the rota")) { make() }
            } message: {
                Text(tr("Days from today on are made anew. Undo brings the old ones back."))
            }
        }
    }

    private func hoursSection(_ result: RotaResult) -> some View {
        Section {
            ForEach(result.hours, id: \.person) { hours in
                LabeledContent(hours.name) {
                    VStack(alignment: .trailing) {
                        Text(tr("{} of {} h", hoursNumber(hours.worked + hours.credited), hoursNumber(hours.contract)))
                        Text(tr("Carried on: {} h", (hours.balance > 0 ? "+" : "") + hoursNumber(hours.balance)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text(tr("Hours"))
        } footer: {
            Text(tr("Hours are without breaks. Holidays, sick days and public holidays count, except for temps."))
        }
    }

    private var weeksSection: some View {
        Section(tr("Look and change")) {
            ForEach(rotaMondays(month, Week.calendar), id: \.self) { monday in
                Button(Week.title(monday)) {
                    store.monday = monday
                    store.tab = .week
                    dismiss()
                }
            }
        }
    }

    private func title(_ month: String) -> String {
        Week.date(key: month + "-01").map { Week.format($0, "LLLL yyyy") } ?? month
    }

    private func make() {
        isMaking = true
        Task {
            await store.makeRota(month)
            isMaking = false
            refresh()
        }
    }

    private func refresh() {
        guard !month.isEmpty else { return }
        let maker = store.rotaMaker
        result = maker.check(month)
        files = []
        let tables = maker.tables(month)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Rota", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = tr("Rota {}", month)
        for (type, data) in [("pdf", PDFWriter.document(tables)), ("xlsx", ExcelWriter.workbook(tables))] {
            let file = folder.appendingPathComponent(name).appendingPathExtension(type)
            if (try? data.write(to: file, options: .atomic)) != nil { files.append(file) }
        }
    }
}
