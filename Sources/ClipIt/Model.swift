import AppKit
import CryptoKit
import Foundation

enum ClipKind: String, Codable {
    case text, link, image, files
}

enum ClipFilter: String, CaseIterable, Identifiable {
    case all = "All Types"
    case text = "Text"
    case links = "Links"
    case images = "Images"
    case files = "Files"

    var id: String { rawValue }

    func matches(_ kind: ClipKind) -> Bool {
        switch self {
        case .all: return true
        case .text: return kind == .text
        case .links: return kind == .link
        case .images: return kind == .image
        case .files: return kind == .files
        }
    }
}

struct ClipItem: Codable, Identifiable, Equatable {
    var id: UUID
    var kind: ClipKind
    var text: String?
    var imageFile: String?
    var rtfFile: String?
    var htmlFile: String?
    var width: Int?
    var height: Int?
    var sourceBundleID: String?
    var sourceName: String?
    var date: Date
    var fingerprint: String

    var isFormatted: Bool { rtfFile != nil || htmlFile != nil }

    var title: String {
        switch kind {
        case .image:
            if let w = width, let h = height { return "Image \(w)×\(h)" }
            return "Image"
        case .files:
            let paths = (text ?? "").split(separator: "\n").map(String.init)
            let first = (paths.first as NSString?)?.lastPathComponent ?? ""
            return paths.count > 1 ? "\(first) +\(paths.count - 1)" : first
        case .text, .link:
            let line = (text ?? "").split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }
            return line ?? ""
        }
    }

    var contentTypeLabel: String {
        switch kind {
        case .text: return isFormatted ? "Text (Formatted)" : "Text"
        case .link: return "Link"
        case .image: return "Image"
        case .files: return "Files"
        }
    }
}

struct ClipCandidate {
    var kind: ClipKind
    var text: String?
    var png: Data?
    var width: Int?
    var height: Int?
    var rtf: Data?
    var html: Data?

    var fingerprint: String {
        var hasher = SHA256()
        hasher.update(data: Data(kind.rawValue.utf8))
        if let text { hasher.update(data: Data(text.utf8)) }
        if let png { hasher.update(data: png) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

enum TextClassifier {
    static func isLink(_ string: String) -> Bool {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace),
              let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "mailto" { return true }
        return ["http", "https", "ftp"].contains(scheme) && (url.host?.isEmpty == false)
    }

    static func wordCount(_ string: String) -> Int {
        string.split(whereSeparator: \.isWhitespace).count
    }
}
