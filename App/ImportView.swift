import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import Vision

/// Reads the text in pictures, on the iPhone itself.
enum RosterScanner {
    static func read(_ images: [CGImage], place: String) throws -> Roster {
        var roster = Roster()
        for image in images {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["de-DE", "en-GB"]
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: image).perform([request])
            let boxes = (request.results ?? []).compactMap { found -> TextBox? in
                guard let text = found.topCandidates(1).first else { return nil }
                // Vision measures from the bottom left.
                let box = found.boundingBox
                return TextBox(text: text.string, x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height,
                               isUnclear: text.confidence < 0.5)
            }
            roster.add(Roster.read(boxes, place: place))
        }
        return roster
    }

    /// The pictures in a file: every page of a PDF, or the image itself. Drawn the right way up.
    static func images(_ data: Data) -> [CGImage] {
        if let document = PDFDocument(data: data) {
            return (0..<document.pageCount).compactMap { index in
                guard let page = document.page(at: index) else { return nil }
                let size = page.bounds(for: .mediaBox).size
                let scale = min(4, 3500 / max(1, max(size.width, size.height)))
                return page.thumbnail(of: CGSize(width: size.width * scale, height: size.height * scale), for: .mediaBox).cgImage
            }
        }
        guard let image = UIImage(data: data) else { return [] }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        return [UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage].compactMap { $0 }
    }
}

/// Choose a picture or PDF of a rota, check what was read, then put it into the week.
struct ImportView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [PhotosPickerItem] = []
    @State private var choosesFile = false
    @State private var isReading = false
    @State private var rows: [ImportRow] = []
    /// The hours read for each row, so that a changed day can be changed back.
    @State private var read: [UUID: [Int: Roster.Cell]] = [:]
    @State private var monday: Date?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(tr("Only shifts marked"), text: $store.data.settings.importMarker)
                        .autocorrectionDisabled()
                } header: {
                    Text(tr("Only shifts marked"))
                } footer: {
                    Text(tr("Break times in the file are ignored. The app plans breaks itself."))
                }
                Section {
                    PhotosPicker(selection: $photos, matching: .images) {
                        Label(tr("Choose from Photos"), systemImage: "photo")
                    }
                    Button(tr("Choose a file"), systemImage: "doc") { choosesFile = true }
                    if isReading { ProgressView(tr("Reading…")) }
                    if let message { Text(message).foregroundStyle(Palette.warning) }
                } footer: {
                    Text(tr("Screenshots work best. Names and day headings must be in the picture. It is read on your iPhone."))
                }
                if let monday, !rows.isEmpty { check(monday) }
            }
            .navigationTitle(tr("Import rota"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Import"), action: finish)
                        .disabled(monday.map { store.firstDay(toImport: $0) == nil } ?? true)
                }
            }
            .onChange(of: photos) { _, items in
                guard !items.isEmpty else { return }
                Task {
                    var files: [Data] = []
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self) { files.append(data) }
                    }
                    photos = []
                    await scan(files)
                }
            }
            .fileImporter(isPresented: $choosesFile, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: true) { result in
                let urls = (try? result.get()) ?? []
                let files = urls.compactMap { url -> Data? in
                    let isGuarded = url.startAccessingSecurityScopedResource()
                    defer { if isGuarded { url.stopAccessingSecurityScopedResource() } }
                    return try? Data(contentsOf: url)
                }
                Task { await scan(files) }
            }
        }
    }

    @ViewBuilder private func check(_ monday: Date) -> some View {
        Section {
            Text(tr("Week of {}", Week.longDay(monday))).font(.headline)
            if store.firstDay(toImport: monday) == nil {
                Text(tr("This week is over, so it can’t be changed.")).foregroundStyle(Palette.warning)
            }
        } footer: {
            Text(tr("Check each person before you import. Days that are over and closed days are left as they are."))
        }
        ForEach($rows) { $row in
            Section(row.name) {
                Picker(tr("Person"), selection: $row.target) {
                    Text(tr("New person")).tag(ImportRow.Target.new)
                    Text(tr("Leave out")).tag(ImportRow.Target.skip)
                    ForEach(store.data.people) { Text($0.name).tag(ImportRow.Target.person($0.id)) }
                }
                if row.target != .skip {
                    ForEach(row.days.keys.sorted(), id: \.self) { day in
                        dayPicker(day, $row, monday)
                    }
                }
            }
        }
    }

    private func dayPicker(_ day: Int, _ row: Binding<ImportRow>, _ monday: Date) -> some View {
        let cell = read[row.wrappedValue.id]?[day]
        let found = cell?.span.flatMap { store.data.settings.shift(for: $0) }
        let choice = Binding<Shift?> { row.wrappedValue.days[day] ?? nil } set: { row.wrappedValue.days[day] = .some($0) }
        return Picker(selection: choice) {
            Text(tr("Off")).tag(Shift?.none)
            if let found, found.custom != nil, let span = cell?.span { Text(span.text).tag(Shift?.some(found)) }
            ForEach(store.data.settings.shifts) { type in
                Text("\(type.title) \(type.span.text)").tag(Shift?.some(Shift(kind: type.id)))
            }
        } label: {
            HStack(spacing: 6) {
                Text("\(Week.shortNames[day]) \(Week.number(day, monday))")
                if cell?.isUnclear == true {
                    Image(systemName: "questionmark.circle.fill")
                        .foregroundStyle(Palette.warning)
                        .accessibilityLabel(tr("Hard to read"))
                }
            }
        }
    }

    private func scan(_ files: [Data]) async {
        isReading = true
        message = nil
        rows = []
        let place = store.data.settings.importMarker
        let roster = await Task.detached(priority: .userInitiated) {
            try? RosterScanner.read(files.flatMap(RosterScanner.images), place: place)
        }.value
        isReading = false
        guard let roster, let found = roster.monday(near: store.monday, calendar: Week.calendar) else {
            message = tr("No days found. The picture needs headings such as “Mo. 4”.")
            return
        }
        monday = found
        read = [:]
        for row in roster.rows {
            let match = Roster.match(row.name, in: store.data.people)
            // Of the others in the file, only those with a shift at the place matter.
            guard match != nil || row.days.values.contains(where: { $0.span != nil }) else { continue }
            let days = row.days.mapValues { cell in cell.span.flatMap { store.data.settings.shift(for: $0) } }
            let item = ImportRow(name: row.name, target: match.map(ImportRow.Target.person) ?? .new, days: days)
            rows.append(item)
            read[item.id] = row.days
        }
        if rows.isEmpty { message = tr("No shifts marked “{}” were found.", place) }
    }

    private func finish() {
        guard let monday else { return }
        store.importRows(rows, monday: monday)
        dismiss()
    }
}
