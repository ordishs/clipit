import Foundation
import Combine

final class ClipStore: ObservableObject {
    @Published private(set) var items: [ClipItem] = []
    @Published private(set) var lastError: String?

    let directory: URL
    let limit: Int

    private var blobDirectory: URL { directory.appendingPathComponent("blobs", isDirectory: true) }
    private var indexURL: URL { directory.appendingPathComponent("history.json") }

    init(directory: URL, limit: Int = 500) {
        self.directory = directory
        self.limit = limit
        excludeFromBackup()
        load()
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

        var replaced: ClipItem?
        if let index = items.firstIndex(where: { $0.fingerprint == fingerprint }) {
            replaced = items.remove(at: index)
        }

        items.insert(item, at: 0)

        while items.count > limit {
            removeBlobs(of: items.removeLast())
        }

        if save(), let replaced {
            removeBlobs(of: replaced)
        }

        return item
    }

    func delete(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        removeBlobs(of: items[index])
        items.remove(at: index)
        save()
    }

    func clear() {
        items.forEach(removeBlobs(of:))
        items.removeAll()
        save()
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

    private func load() {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return }

        do {
            let decoder = JSONDecoder()
            items = try decoder.decode([ClipItem].self, from: Data(contentsOf: indexURL))
        } catch {
            quarantineIndex()
            report("Could not read history, kept a copy as history.json.bad: \(error.localizedDescription)")
            return
        }

        removeOrphanBlobs()
    }

    private var quarantineURL: URL { directory.appendingPathComponent("history.json.bad") }

    private func quarantineIndex() {
        let manager = FileManager.default
        try? manager.removeItem(at: quarantineURL)

        do {
            try manager.moveItem(at: indexURL, to: quarantineURL)
        } catch {
            report("Could not set aside damaged history: \(error.localizedDescription)")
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

    @discardableResult
    private func save() -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            try encoder.encode(items).write(to: indexURL, options: .atomic)
            return true
        } catch {
            report("Could not save history: \(error.localizedDescription)")
            return false
        }
    }

    private func report(_ message: String) {
        NSLog("ClipIt: %@", message)
        lastError = message
    }
}
