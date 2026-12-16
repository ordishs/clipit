import AppKit
import Combine

struct DaySection: Identifiable {
    let title: String
    let items: [ClipItem]
    var id: String { title }
}

final class PanelModel: ObservableObject {
    @Published var query = ""
    @Published var filter: ClipFilter = .all
    @Published var selection: UUID?
    @Published private(set) var results: [ClipItem] = []
    @Published private(set) var errorMessage: String?

    let store: ClipStore
    let targetAppName: String
    var onPaste: (ClipItem) -> Void = { _ in }

    private var cancellables = Set<AnyCancellable>()

    init(store: ClipStore, targetAppName: String) {
        self.store = store
        self.targetAppName = targetAppName

        Publishers.CombineLatest3(store.$items, $query, $filter)
            .sink { [weak self] items, query, filter in
                guard let self else { return }
                self.results = ClipStore.results(in: items, matching: query, filter: filter)
                if self.selection == nil || !self.results.contains(where: { $0.id == self.selection }) {
                    self.selection = self.results.first?.id
                }
            }
            .store(in: &cancellables)

        store.$lastError
            .sink { [weak self] message in self?.errorMessage = message }
            .store(in: &cancellables)
    }

    func dismissError() {
        store.dismissError()
    }

    private let imageCache = NSCache<NSString, NSImage>()

    func image(for item: ClipItem) -> NSImage? {
        guard let name = item.imageFile else { return nil }
        if let hit = imageCache.object(forKey: name as NSString) { return hit }
        guard let image = NSImage(contentsOf: store.blobURL(name)) else { return nil }
        imageCache.setObject(image, forKey: name as NSString)
        return image
    }

    var selected: ClipItem? { results.first { $0.id == selection } }

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = .none
        return formatter
    }()

    var sections: [DaySection] {
        let calendar = Calendar.current
        let formatter = Self.dayFormatter

        var order: [String] = []
        var grouped: [String: [ClipItem]] = [:]

        for item in results {
            let title: String
            if calendar.isDateInToday(item.date) {
                title = "Today"
            } else if calendar.isDateInYesterday(item.date) {
                title = "Yesterday"
            } else {
                title = formatter.string(from: item.date)
            }
            if grouped[title] == nil { order.append(title) }
            grouped[title, default: []].append(item)
        }

        return order.map { DaySection(title: $0, items: grouped[$0] ?? []) }
    }

    func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        let current = results.firstIndex { $0.id == selection } ?? 0
        let next = min(max(current + delta, 0), results.count - 1)
        selection = results[next].id
    }

    func pasteSelected() {
        if let selected { onPaste(selected) }
    }

    func deleteSelected() {
        guard let selected, let index = results.firstIndex(where: { $0.id == selected.id }) else { return }
        let neighbour = results.indices.contains(index + 1) ? results[index + 1].id : (index > 0 ? results[index - 1].id : nil)
        store.delete(selected.id)
        selection = neighbour
    }
}
