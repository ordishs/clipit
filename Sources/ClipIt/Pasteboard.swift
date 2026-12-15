import AppKit

enum PasteboardReader {
    static let concealedTypes: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "com.agilebits.onepassword",
    ]

    static func read(_ pasteboard: NSPasteboard) -> ClipCandidate? {
        let types = Set((pasteboard.types ?? []).map(\.rawValue))
        if !types.isDisjoint(with: concealedTypes) { return nil }

        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return ClipCandidate(kind: .files, text: urls.map(\.path).joined(separator: "\n"))
        }

        if let string = pasteboard.string(forType: .string),
           !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ClipCandidate(
                kind: TextClassifier.isLink(string) ? .link : .text,
                text: string,
                rtf: pasteboard.data(forType: .rtf),
                html: pasteboard.data(forType: .html)
            )
        }

        if let png = pngData(from: pasteboard) {
            let rep = NSBitmapImageRep(data: png)
            return ClipCandidate(kind: .image, png: png, width: rep?.pixelsWide, height: rep?.pixelsHigh)
        }

        return nil
    }

    private static func pngData(from pasteboard: NSPasteboard) -> Data? {
        if let png = pasteboard.data(forType: .png) { return png }
        guard let tiff = pasteboard.data(forType: .tiff) else { return nil }
        return NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    }
}

enum PasteboardWriter {
    @discardableResult
    static func write(_ item: ClipItem, store: ClipStore, to pasteboard: NSPasteboard) -> Bool {
        pasteboard.clearContents()

        switch item.kind {
        case .files:
            let urls = (item.text ?? "").split(separator: "\n").map { URL(fileURLWithPath: String($0)) as NSURL }
            return pasteboard.writeObjects(urls)
        case .image:
            guard let name = item.imageFile, let data = try? Data(contentsOf: store.blobURL(name)) else { return false }
            return pasteboard.setData(data, forType: .png)
        case .text, .link:
            guard let text = item.text else { return false }
            var ok = pasteboard.setString(text, forType: .string)
            if let name = item.rtfFile, let data = try? Data(contentsOf: store.blobURL(name)) {
                ok = pasteboard.setData(data, forType: .rtf) && ok
            }
            if let name = item.htmlFile, let data = try? Data(contentsOf: store.blobURL(name)) {
                ok = pasteboard.setData(data, forType: .html) && ok
            }
            return ok
        }
    }
}

final class ClipboardMonitor {
    private let pasteboard: NSPasteboard
    private let onCapture: (ClipCandidate) -> Void
    private var timer: Timer?
    private var lastChangeCount: Int

    init(pasteboard: NSPasteboard = .general, onCapture: @escaping (ClipCandidate) -> Void) {
        self.pasteboard = pasteboard
        self.onCapture = onCapture
        self.lastChangeCount = pasteboard.changeCount
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in self?.poll() }
        timer?.tolerance = 0.1
    }

    func skipCurrentContents() {
        lastChangeCount = pasteboard.changeCount
    }

    func poll() {
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount

        if let candidate = PasteboardReader.read(pasteboard) {
            onCapture(candidate)
        }
    }
}
