import Foundation

/// Everything the app remembers. It stays on this device.
struct SavedData: Codable, Equatable {
    var people: [Person] = []
    var settings = Settings()
    /// Keyed by the week's Monday, such as "2027-01-04".
    var rotas: [String: WeekRota] = [:]
    var plans: [String: WeekPlan] = [:]
    /// Nil until someone uses the switch. The app then follows the iPhone.
    var language: Language?
}

/// Reads and writes the data. Old weeks go into a second file, which is only written when
/// they change, so that saving does not get slower as the weeks add up.
///
/// Use one instance from one place at a time.
final class SaveFiles: @unchecked Sendable {
    private struct Archive: Codable, Equatable {
        var rotas: [String: WeekRota] = [:]
        var plans: [String: WeekPlan] = [:]
    }

    private let main: URL, old: URL
    private var archived = Archive()

    init(folder: URL) {
        main = folder.appendingPathComponent("rota.json")
        old = folder.appendingPathComponent("rota-old.json")
    }

    func load() throws -> SavedData {
        var data = SavedData()
        if FileManager.default.fileExists(atPath: main.path) {
            data = try JSONDecoder().decode(SavedData.self, from: Data(contentsOf: main))
        }
        if FileManager.default.fileExists(atPath: old.path) {
            archived = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: old))
            // A week found in both was saved last in the main file.
            data.rotas.merge(archived.rotas) { current, _ in current }
            data.plans.merge(archived.plans) { current, _ in current }
        }
        return data
    }

    /// Weeks before `cutoff`, a Monday such as "2027-01-04", count as old.
    func write(_ data: SavedData, oldBefore cutoff: String) throws {
        var recent = data
        let past = Archive(rotas: data.rotas.filter { $0.key < cutoff }, plans: data.plans.filter { $0.key < cutoff })
        for key in past.rotas.keys { recent.rotas[key] = nil }
        for key in past.plans.keys { recent.plans[key] = nil }
        // The old weeks go first, so that no week is ever in neither file.
        if past != archived {
            try JSONEncoder().encode(past).write(to: old, options: .atomic)
            archived = past
        }
        try JSONEncoder().encode(recent).write(to: main, options: .atomic)
    }
}
