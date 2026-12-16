import Foundation
import Combine

final class ClipStore: ObservableObject {
    @Published private(set) var items: [ClipItem] = []
    @Published private(set) var lastError: String?

    let directory: URL
    let limit: Int

    private var database: Database?
    private var keepUnreferencedBlobs = false

    private var blobDirectory: URL { directory.appendingPathComponent("blobs", isDirectory: true) }
    private var databaseURL: URL { directory.appendingPathComponent("history.db") }
    private var legacyIndexURL: URL { directory.appendingPathComponent("history.json") }

    private static let columns = "id, kind, text, image_file, rtf_file, html_file, width, height, source_bundle_id, source_name, date, fingerprint"

    init(directory: URL, limit: Int = 500) {
        self.directory = directory
        self.limit = limit
        excludeFromBackup()
        openDatabase()
        importLegacyIndex()

        if !keepUnreferencedBlobs { removeOrphanBlobs() }
    }

    private func excludeFromBackup() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var url = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            report("Could not exclude history from backups: \(error.localizedDescription)")
        }
    }

    func dismissError() {
        lastError = nil
    }

    func blobURL(_ name: String) -> URL {
        blobDirectory.appendingPathComponent(name)
    }

    @discardableResult
    func add(_ candidate: ClipCandidate, sourceBundleID: String?, sourceName: String?, date: Date = Date()) -> ClipItem? {
        let fingerprint = candidate.fingerprint

        let id = UUID()
        var item = ClipItem(
            id: id, kind: candidate.kind, text: candidate.text,
            width: candidate.width, height: candidate.height,
            sourceBundleID: sourceBundleID, sourceName: sourceName,
            date: date, fingerprint: fingerprint
        )

        guard let database else {
            report("Could not store clipboard item: history database is unavailable")
            return nil
        }

        do {
            try FileManager.default.createDirectory(at: blobDirectory, withIntermediateDirectories: true)
            if let png = candidate.png {
                item.imageFile = "\(id.uuidString).png"
                try png.write(to: blobURL(item.imageFile!), options: .atomic)
            }
            if let rtf = candidate.rtf {
                item.rtfFile = "\(id.uuidString).rtf"
                try rtf.write(to: blobURL(item.rtfFile!), options: .atomic)
            }
            if let html = candidate.html {
                item.htmlFile = "\(id.uuidString).html"
                try html.write(to: blobURL(item.htmlFile!), options: .atomic)
            }
        } catch {
            removeBlobs(of: item)
            report("Could not store clipboard item: \(error.localizedDescription)")
            return nil
        }

        let replaced = items.first { $0.fingerprint == fingerprint }
        var updated = items.filter { $0.fingerprint != fingerprint }
        updated.insert(item, at: 0)
        let evicted = Array(updated.dropFirst(limit))
        updated = Array(updated.prefix(limit))

        do {
            try database.transaction {
                try database.execute("DELETE FROM items WHERE fingerprint = ?", [.text(fingerprint)])
                try insert(item, into: database, ignoreConflicts: false)
                for old in evicted {
                    try database.execute("DELETE FROM items WHERE id = ?", [.text(old.id.uuidString)])
                }
            }
        } catch {
            removeBlobs(of: item)
            report("Could not store clipboard item: \(error.localizedDescription)")
            return nil
        }

        items = updated
        if let replaced { removeBlobs(of: replaced) }
        evicted.forEach(removeBlobs(of:))

        return item
    }

    func moveToTop(_ id: UUID, date: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == id }), let database else { return }

        do {
            try database.execute(
                "UPDATE items SET seq = (SELECT MAX(seq) + 1 FROM items), date = ? WHERE id = ?",
                [.real(date.timeIntervalSinceReferenceDate), .text(id.uuidString)]
            )
        } catch {
            report("Could not move item to top: \(error.localizedDescription)")
            return
        }

        var item = items.remove(at: index)
        item.date = date
        items.insert(item, at: 0)
    }

    func delete(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }), let database else { return }

        do {
            try database.execute("DELETE FROM items WHERE id = ?", [.text(id.uuidString)])
        } catch {
            report("Could not delete item: \(error.localizedDescription)")
            return
        }

        removeBlobs(of: items[index])
        items.remove(at: index)
    }

    func clear() {
        guard let database else { return }

        do {
            try database.execute("DELETE FROM items")
        } catch {
            report("Could not clear history: \(error.localizedDescription)")
            return
        }

        items.forEach(removeBlobs(of:))
        items.removeAll()
    }

    func results(matching query: String, filter: ClipFilter) -> [ClipItem] {
        Self.results(in: items, matching: query, filter: filter)
    }

    static func results(in items: [ClipItem], matching query: String, filter: ClipFilter) -> [ClipItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)

        return items.filter { item in
            guard filter.matches(item.kind) else { return false }
            if needle.isEmpty { return true }
            if item.text?.localizedCaseInsensitiveContains(needle) == true { return true }
            if item.sourceName?.localizedCaseInsensitiveContains(needle) == true { return true }
            return item.kind == .image && "image".localizedCaseInsensitiveContains(needle)
        }
    }

    private func removeBlobs(of item: ClipItem) {
        for name in [item.imageFile, item.rtfFile, item.htmlFile].compactMap({ $0 }) {
            do {
                try FileManager.default.removeItem(at: blobURL(name))
            } catch {
                report("Could not remove \(name): \(error.localizedDescription)")
            }
        }
    }

    private func openDatabase() {
        do {
            database = try openAndLoad()
        } catch {
            quarantineDatabase()
            keepUnreferencedBlobs = true
            report("Could not read history, kept a copy as history.db.bad: \(error.localizedDescription)")

            do {
                database = try openAndLoad()
            } catch {
                database = nil
                report("History database is unavailable: \(error.localizedDescription)")
            }
        }
    }

    private func openAndLoad() throws -> Database {
        let database = try Database(path: databaseURL.path)
        try database.execute("PRAGMA journal_mode = WAL")
        try database.execute("""
            CREATE TABLE IF NOT EXISTS items (
                seq INTEGER PRIMARY KEY AUTOINCREMENT,
                id TEXT NOT NULL UNIQUE,
                kind TEXT NOT NULL,
                text TEXT,
                image_file TEXT,
                rtf_file TEXT,
                html_file TEXT,
                width INTEGER,
                height INTEGER,
                source_bundle_id TEXT,
                source_name TEXT,
                date REAL NOT NULL,
                fingerprint TEXT NOT NULL UNIQUE
            )
            """)
        items = try loadItems(from: database)
        return database
    }

    private func loadItems(from database: Database) throws -> [ClipItem] {
        try database.query("SELECT \(Self.columns) FROM items ORDER BY seq DESC") { row in
            guard let idString = row.text(0), let id = UUID(uuidString: idString),
                  let kindName = row.text(1), let kind = ClipKind(rawValue: kindName),
                  let fingerprint = row.text(11) else { return nil }

            return ClipItem(
                id: id, kind: kind, text: row.text(2),
                imageFile: row.text(3), rtfFile: row.text(4), htmlFile: row.text(5),
                width: row.int(6), height: row.int(7),
                sourceBundleID: row.text(8), sourceName: row.text(9),
                date: Date(timeIntervalSinceReferenceDate: row.real(10)), fingerprint: fingerprint
            )
        }
    }

    private func insert(_ item: ClipItem, into database: Database, ignoreConflicts: Bool) throws {
        try database.execute(
            "INSERT \(ignoreConflicts ? "OR IGNORE " : "")INTO items (\(Self.columns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            [
                .text(item.id.uuidString), .text(item.kind.rawValue), SQLValue(item.text),
                SQLValue(item.imageFile), SQLValue(item.rtfFile), SQLValue(item.htmlFile),
                SQLValue(item.width), SQLValue(item.height),
                SQLValue(item.sourceBundleID), SQLValue(item.sourceName),
                .real(item.date.timeIntervalSinceReferenceDate), .text(item.fingerprint),
            ]
        )
    }

    private func importLegacyIndex() {
        guard FileManager.default.fileExists(atPath: legacyIndexURL.path), let database else { return }

        let legacy: [ClipItem]
        do {
            legacy = try JSONDecoder().decode([ClipItem].self, from: Data(contentsOf: legacyIndexURL))
        } catch {
            moveAside(legacyIndexURL, to: directory.appendingPathComponent("history.json.bad"))
            keepUnreferencedBlobs = true
            report("Could not read history, kept a copy as history.json.bad: \(error.localizedDescription)")
            return
        }

        do {
            try database.transaction {
                for item in legacy.reversed() {
                    try insert(item, into: database, ignoreConflicts: true)
                }
            }
            items = try loadItems(from: database)
        } catch {
            keepUnreferencedBlobs = true
            report("Could not import history.json, it stays in place: \(error.localizedDescription)")
            return
        }

        moveAside(legacyIndexURL, to: directory.appendingPathComponent("history.json.migrated"))
    }

    private func quarantineDatabase() {
        for suffix in ["", "-wal", "-shm"] {
            let source = directory.appendingPathComponent("history.db\(suffix)")
            guard FileManager.default.fileExists(atPath: source.path) else { continue }
            moveAside(source, to: directory.appendingPathComponent("history.db.bad\(suffix)"))
        }
    }

    private func moveAside(_ source: URL, to destination: URL) {
        let manager = FileManager.default
        try? manager.removeItem(at: destination)

        do {
            try manager.moveItem(at: source, to: destination)
        } catch {
            report("Could not move \(source.lastPathComponent) aside: \(error.localizedDescription)")
        }
    }

    private func removeOrphanBlobs() {
        let referenced = Set(items.flatMap { [$0.imageFile, $0.rtfFile, $0.htmlFile] }.compactMap { $0 })
        let names = (try? FileManager.default.contentsOfDirectory(atPath: blobDirectory.path)) ?? []

        for name in names where !referenced.contains(name) {
            do {
                try FileManager.default.removeItem(at: blobURL(name))
            } catch {
                report("Could not remove orphan \(name): \(error.localizedDescription)")
            }
        }
    }

    private func report(_ message: String) {
        NSLog("ClipIt: %@", message)
        lastError = message
    }
}
