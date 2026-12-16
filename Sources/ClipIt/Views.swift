import SwiftUI

enum IconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(forBundleID id: String?) -> NSImage? {
        guard let id else { return nil }
        if let hit = cache[id] { return hit }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[id] = image
        return image
    }
}

final class WindowDragView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDragView { WindowDragView() }
    func updateNSView(_ view: WindowDragView, context: Context) {}
}

struct ItemIcon: View {
    let item: ClipItem

    var body: some View {
        Group {
            if item.kind == .link, let image = IconCache.icon(forBundleID: item.sourceBundleID) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: symbol).resizable().scaledToFit().padding(5).foregroundStyle(.primary)
            }
        }
        .frame(width: 30, height: 30)
    }

    private var symbol: String {
        switch item.kind {
        case .text: return "doc"
        case .link: return "link"
        case .image: return "photo"
        case .files: return "folder"
        }
    }
}

struct HistoryView: View {
    @ObservedObject var model: PanelModel
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                list.frame(width: 340)
                Divider()
                preview
            }
            Divider()
            footer
        }
        .frame(width: 900, height: 540)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        .onAppear { searchFocused = true }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 16, weight: .medium))
                .frame(width: 36, height: 30)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            TextField("Type to filter entries…", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 20))
                .focused($searchFocused)
            Picker("", selection: $model.filter) {
                ForEach(ClipFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 150)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(WindowDragArea())
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if model.results.isEmpty {
                    Text(model.query.isEmpty && model.filter == .all ? "Nothing copied yet" : "No matching entries")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                } else {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(model.sections) { section in
                            Text(section.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.top, 10)
                                .padding(.bottom, 4)
                            ForEach(section.items) { item in row(item) }
                        }
                    }
                    .padding(10)
                }
            }
            .onChange(of: model.selection) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func row(_ item: ClipItem) -> some View {
        HStack(spacing: 12) {
            ItemIcon(item: item)
            Text(item.title).font(.system(size: 15)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .background(model.selection == item.id ? Color.primary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            model.selection = item.id
            model.pasteSelected()
        }
        .onTapGesture { model.selection = item.id }
        .id(item.id)
    }

    @ViewBuilder
    private var preview: some View {
        if let item = model.selected {
            VStack(spacing: 0) {
                ScrollView { content(for: item).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                Divider()
                info(for: item)
            }
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private func content(for item: ClipItem) -> some View {
        switch item.kind {
        case .image:
            if let image = model.image(for: item) {
                Image(nsImage: image).resizable().scaledToFit()
            }
        case .files, .text, .link:
            Text(String((item.text ?? "").prefix(20_000)))
                .font(.system(size: 13, design: .monospaced))
                .textSelection(.enabled)
        }
    }

    private static let copiedFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    private func info(for item: ClipItem) -> some View {
        let formatter = Self.copiedFormatter

        var rows: [(String, String)] = []
        if let source = item.sourceName { rows.append(("Source", source)) }
        rows.append(("Content type", item.contentTypeLabel))

        switch item.kind {
        case .text, .link:
            let text = item.text ?? ""
            rows.append(("Characters", "\(text.count)"))
            rows.append(("Words", "\(TextClassifier.wordCount(text))"))
        case .image:
            if let w = item.width, let h = item.height { rows.append(("Dimensions", "\(w)×\(h)")) }
        case .files:
            rows.append(("Files", "\((item.text ?? "").split(separator: "\n").count)"))
        }
        rows.append(("Copied", formatter.string(from: item.date)))

        return VStack(alignment: .leading, spacing: 0) {
            Text("Information").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary).padding(.bottom, 8)
            ForEach(rows, id: \.0) { row in
                HStack {
                    Text(row.0).foregroundStyle(.secondary)
                    Spacer()
                    Text(row.1).lineLimit(1)
                }
                .font(.system(size: 13))
                .padding(.vertical, 5)
            }
        }
        .padding(16)
    }

    private var footer: some View {
        HStack {
            if let message = model.errorMessage {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).foregroundStyle(.orange).lineLimit(1).truncationMode(.tail).help(message)
                Button { model.dismissError() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Dismiss")
            } else {
                Image(systemName: "doc.on.clipboard").foregroundStyle(.secondary)
                Text("Clipboard History").foregroundStyle(.secondary)
            }
            Spacer()
            if model.selected != nil {
                Text("Delete").foregroundStyle(.secondary)
                keycap("⌘⌫")
                Text("Paste\(model.targetAppName.isEmpty ? "" : " to \(model.targetAppName)")").fontWeight(.medium)
                keycap("↩")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 18)
        .frame(height: 44)
        .background(WindowDragArea())
    }

    private func keycap(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 8)
            .frame(minWidth: 28, minHeight: 22)
            .background(Color.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
    }
}
