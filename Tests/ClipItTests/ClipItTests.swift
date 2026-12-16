import AppKit
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import ClipIt

final class StoreTests: XCTestCase {
    var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("clipit-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
    }

    private func text(_ s: String, rtf: Data? = nil) -> ClipCandidate {
        ClipCandidate(kind: .text, text: s, rtf: rtf)
    }

    func testNewestFirst() {
        let store = ClipStore(directory: dir)
        store.add(text("one"), sourceBundleID: nil, sourceName: nil)
        store.add(text("two"), sourceBundleID: nil, sourceName: nil)
        XCTAssertEqual(store.items.map(\.text), ["two", "one"])
    }

    func testDuplicateMovesToTopWithoutGrowing() {
        let store = ClipStore(directory: dir)
        store.add(text("a"), sourceBundleID: nil, sourceName: nil)
        store.add(text("b"), sourceBundleID: nil, sourceName: nil)
        store.add(text("a"), sourceBundleID: "x.y", sourceName: "Y")
        XCTAssertEqual(store.items.map(\.text), ["a", "b"])
        XCTAssertEqual(store.items[0].sourceName, "Y")
    }

    func testMoveToTopReordersRefreshesDateAndPersists() throws {
        let store = ClipStore(directory: dir)
        let old = Date(timeIntervalSince1970: 1000)
        let now = Date(timeIntervalSince1970: 5000)
        store.add(text("a"), sourceBundleID: nil, sourceName: nil, date: old)
        store.add(text("b"), sourceBundleID: nil, sourceName: nil, date: old)
        store.add(text("c"), sourceBundleID: nil, sourceName: nil, date: old)
        let target = try XCTUnwrap(store.items.first { $0.text == "a" })

        store.moveToTop(target.id, date: now)

        XCTAssertEqual(store.items.map(\.text), ["a", "c", "b"])
        XCTAssertEqual(store.items[0].date, now)
        XCTAssertEqual(store.items[1].date, old)

        let reloaded = ClipStore(directory: dir)
        XCTAssertEqual(reloaded.items.map(\.text), ["a", "c", "b"])
        XCTAssertEqual(reloaded.items[0].date, now)
    }

    func testMoveToTopOfUnknownItemChangesNothing() {
        let store = ClipStore(directory: dir)
        store.add(text("a"), sourceBundleID: nil, sourceName: nil)
        store.add(text("b"), sourceBundleID: nil, sourceName: nil)

        store.moveToTop(UUID())

        XCTAssertEqual(store.items.map(\.text), ["b", "a"])
    }

    func testFailedRecopyKeepsTheOriginalEntryAndItsBlobs() throws {
        let store = ClipStore(directory: dir)
        store.add(text("same", rtf: Data("rtf".utf8)), sourceBundleID: nil, sourceName: nil)
        let original = try XCTUnwrap(store.items.first)
        let blobs = dir.appendingPathComponent("blobs")

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: blobs.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: blobs.path) }

        XCTAssertNil(store.add(text("same", rtf: Data("rtf".utf8)), sourceBundleID: nil, sourceName: nil))
        XCTAssertEqual(store.items, [original])
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.blobURL(try XCTUnwrap(original.rtfFile)).path))
        XCTAssertEqual(ClipStore(directory: dir).items, [original])
    }

    func testRecopyRemovesTheOldBlobsAfterTheNewOnesExist() throws {
        let store = ClipStore(directory: dir)
        store.add(text("same", rtf: Data("rtf".utf8)), sourceBundleID: nil, sourceName: nil)
        let oldFile = try XCTUnwrap(store.items[0].rtfFile)

        let fresh = try XCTUnwrap(store.add(text("same", rtf: Data("rtf".utf8)), sourceBundleID: nil, sourceName: nil))
        XCTAssertEqual(store.items.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.blobURL(oldFile).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.blobURL(try XCTUnwrap(fresh.rtfFile)).path))
    }

    func testLimitEvictsOldestAndDeletesItsBlobs() throws {
        let store = ClipStore(directory: dir, limit: 2)
        store.add(text("old", rtf: Data("rtf".utf8)), sourceBundleID: nil, sourceName: nil)
        let oldFile = try XCTUnwrap(store.items[0].rtfFile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.blobURL(oldFile).path))
        store.add(text("mid"), sourceBundleID: nil, sourceName: nil)
        store.add(text("new"), sourceBundleID: nil, sourceName: nil)
        XCTAssertEqual(store.items.map(\.text), ["new", "mid"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.blobURL(oldFile).path))
    }

    func testPersistenceRoundTrip() throws {
        let store = ClipStore(directory: dir)
        let png = Data([1, 2, 3, 4])
        store.add(ClipCandidate(kind: .image, png: png, width: 10, height: 20), sourceBundleID: "a.b", sourceName: "AB")
        store.add(text("hello", rtf: Data("r".utf8)), sourceBundleID: nil, sourceName: nil)

        let reloaded = ClipStore(directory: dir)
        XCTAssertEqual(reloaded.items, store.items)
        let image = try XCTUnwrap(reloaded.items.last)
        XCTAssertEqual(try Data(contentsOf: reloaded.blobURL(try XCTUnwrap(image.imageFile))), png)
        XCTAssertEqual(image.width, 10)
        XCTAssertTrue(reloaded.items[0].isFormatted)
    }

    func testLegacyJSONIsImportedOnceInOrderAndSetAside() throws {
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("blobs"), withIntermediateDirectories: true)
        let newest = ClipItem(id: UUID(), kind: .text, text: "newest", rtfFile: "r.rtf", sourceName: "Src", date: Date(timeIntervalSince1970: 3000), fingerprint: "f3")
        let middle = ClipItem(id: UUID(), kind: .image, imageFile: "i.png", width: 5, height: 6, date: Date(timeIntervalSince1970: 2000), fingerprint: "f2")
        let oldest = ClipItem(id: UUID(), kind: .link, text: "https://a.com", sourceBundleID: "x.y", date: Date(timeIntervalSince1970: 1000), fingerprint: "f1")
        try Data("rtf".utf8).write(to: dir.appendingPathComponent("blobs/r.rtf"))
        try Data([1]).write(to: dir.appendingPathComponent("blobs/i.png"))
        try JSONEncoder().encode([newest, middle, oldest]).write(to: dir.appendingPathComponent("history.json"))

        let store = ClipStore(directory: dir)
        XCTAssertEqual(store.items, [newest, middle, oldest])
        XCTAssertNil(store.lastError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("history.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("history.json.migrated").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.blobURL("r.rtf").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.blobURL("i.png").path))

        XCTAssertEqual(ClipStore(directory: dir).items, [newest, middle, oldest])
    }

    func testDamagedDatabaseIsKeptAsBadFileAndStoreStartsFresh() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let garbage = Data(repeating: 0x41, count: 4096)
        try garbage.write(to: dir.appendingPathComponent("history.db"))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("blobs"), withIntermediateDirectories: true)
        try Data([1]).write(to: dir.appendingPathComponent("blobs/keep.png"))

        let store = ClipStore(directory: dir)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(try XCTUnwrap(store.lastError).contains("history.db.bad"))
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("history.db.bad")), garbage)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.blobURL("keep.png").path))

        store.add(text("fresh"), sourceBundleID: nil, sourceName: nil)
        XCTAssertEqual(ClipStore(directory: dir).items.map(\.text), ["fresh"])
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("history.db.bad")), garbage)
    }

    func testAllFieldsAndOrderSurviveReload() throws {
        let store = ClipStore(directory: dir)
        store.add(ClipCandidate(kind: .text, text: "older", rtf: Data("r".utf8), html: Data("<i>".utf8)), sourceBundleID: "a.b", sourceName: "AB", date: Date(timeIntervalSince1970: 5000))
        store.add(ClipCandidate(kind: .image, png: Data([7]), width: 3, height: 4), sourceBundleID: nil, sourceName: nil, date: Date(timeIntervalSince1970: 1000))

        let reloaded = ClipStore(directory: dir)
        XCTAssertEqual(reloaded.items, store.items)
        XCTAssertEqual(reloaded.items.map(\.kind), [.image, .text])
        XCTAssertEqual(reloaded.items[1].htmlFile.map { $0.hasSuffix(".html") }, true)
        XCTAssertEqual(reloaded.items[0].width, 3)
    }

    func testEvictionAndRecopyPersistAcrossReload() {
        let store = ClipStore(directory: dir, limit: 3)
        for s in ["a", "b", "c", "d"] { store.add(text(s), sourceBundleID: nil, sourceName: nil) }
        store.add(text("b"), sourceBundleID: nil, sourceName: nil)
        XCTAssertEqual(store.items.map(\.text), ["b", "d", "c"])
        XCTAssertEqual(ClipStore(directory: dir, limit: 3).items.map(\.text), ["b", "d", "c"])
    }

    func testTransactionRollsBackOnError() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let db = try Database(path: dir.appendingPathComponent("t.db").path)
        try db.execute("CREATE TABLE t (v TEXT UNIQUE)")

        XCTAssertThrowsError(try db.transaction {
            try db.execute("INSERT INTO t VALUES (?)", [.text("one")])
            try db.execute("INSERT INTO t VALUES (?)", [.text("one")])
        })
        XCTAssertEqual(try db.query("SELECT v FROM t") { $0.text(0) }, [])

        try db.transaction { try db.execute("INSERT INTO t VALUES (?)", [.text("ok")]) }
        XCTAssertEqual(try db.query("SELECT v FROM t") { $0.text(0) }, ["ok"])
    }

    func testTextWithQuotesUnicodeAndNulBoundaryIsStoredExactly() {
        let nasty = "it's \"quoted\"; DROP TABLE items; -- 日本語 🎉\nline2"
        let store = ClipStore(directory: dir)
        store.add(text(nasty), sourceBundleID: nil, sourceName: "O'Brien")
        let reloaded = ClipStore(directory: dir)
        XCTAssertEqual(reloaded.items.first?.text, nasty)
        XCTAssertEqual(reloaded.items.first?.sourceName, "O'Brien")
    }

    func testHistoryFolderIsExcludedFromBackups() throws {
        _ = ClipStore(directory: dir)
        let values = try dir.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testDamagedHistoryIsKeptAsBadFileAndNotOverwritten() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let damaged = Data("{ not json".utf8)
        try damaged.write(to: dir.appendingPathComponent("history.json"))

        let store = ClipStore(directory: dir)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertNotNil(store.lastError)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("history.json.bad")), damaged)

        store.add(text("fresh"), sourceBundleID: nil, sourceName: nil)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("history.json.bad")), damaged)
        XCTAssertEqual(ClipStore(directory: dir).items.map(\.text), ["fresh"])
    }

    func testHistoryWithMissingRequiredFieldIsQuarantined() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("[{\"id\":\"nope\"}]".utf8).write(to: dir.appendingPathComponent("history.json"))

        let store = ClipStore(directory: dir)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("history.json.bad").path))
    }

    func testLoadRemovesOnlyUnreferencedBlobs() throws {
        let store = ClipStore(directory: dir)
        store.add(text("kept", rtf: Data("rtf".utf8)), sourceBundleID: nil, sourceName: nil)
        let keptFile = try XCTUnwrap(store.items[0].rtfFile)
        let orphan = store.blobURL("orphan.png")
        try Data([1]).write(to: orphan)

        let reloaded = ClipStore(directory: dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: reloaded.blobURL(keptFile).path))
        XCTAssertEqual(reloaded.items.count, 1)
    }

    func testDeleteAndClear() {
        let store = ClipStore(directory: dir)
        store.add(text("a"), sourceBundleID: nil, sourceName: nil)
        let b = store.add(text("b"), sourceBundleID: nil, sourceName: nil)!
        store.delete(b.id)
        XCTAssertEqual(store.items.map(\.text), ["a"])
        store.clear()
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(ClipStore(directory: dir).items.isEmpty)
    }

    func testSearchAndFilter() {
        let store = ClipStore(directory: dir)
        store.add(text("Hello World"), sourceBundleID: nil, sourceName: "Slack")
        store.add(ClipCandidate(kind: .link, text: "https://example.com"), sourceBundleID: nil, sourceName: "Safari")
        store.add(ClipCandidate(kind: .image, png: Data([9]), width: 1, height: 1), sourceBundleID: nil, sourceName: nil)

        XCTAssertEqual(store.results(matching: "world", filter: .all).count, 1)
        XCTAssertEqual(store.results(matching: "safari", filter: .all).first?.kind, .link)
        XCTAssertEqual(store.results(matching: "", filter: .links).count, 1)
        XCTAssertEqual(store.results(matching: "", filter: .images).count, 1)
        XCTAssertEqual(store.results(matching: "", filter: .text).count, 1)
        XCTAssertEqual(store.results(matching: "", filter: .all).count, 3)
        XCTAssertTrue(store.results(matching: "world", filter: .links).isEmpty)
        XCTAssertTrue(store.results(matching: "zzz", filter: .all).isEmpty)
    }
}

final class ClassifierTests: XCTestCase {
    func testLinks() {
        XCTAssertTrue(TextClassifier.isLink("https://claude.ai/artifact/3gd?sk=1"))
        XCTAssertTrue(TextClassifier.isLink("  http://a.com \n"))
        XCTAssertTrue(TextClassifier.isLink("mailto:a@b.com"))
        XCTAssertFalse(TextClassifier.isLink("see https://a.com"))
        XCTAssertFalse(TextClassifier.isLink("hello"))
        XCTAssertFalse(TextClassifier.isLink("https://"))
        XCTAssertFalse(TextClassifier.isLink("file:///etc/passwd"))
        XCTAssertFalse(TextClassifier.isLink(""))
    }

    func testWordCount() {
        XCTAssertEqual(TextClassifier.wordCount("BTW - here’s the\nwork"), 5)
        XCTAssertEqual(TextClassifier.wordCount(""), 0)
    }

    func testTitles() {
        var item = ClipItem(id: UUID(), kind: .text, text: "\n  first line  \nsecond", date: Date(), fingerprint: "")
        XCTAssertEqual(item.title, "first line")
        item.kind = .files
        item.text = "/a/b/c.txt\n/a/d.txt"
        XCTAssertEqual(item.title, "c.txt +1")
        item.kind = .image
        item.width = 800
        item.height = 600
        XCTAssertEqual(item.title, "Image 800×600")
    }
}

final class PasteboardTests: XCTestCase {
    var pb: NSPasteboard!
    var dir: URL!

    override func setUp() {
        pb = NSPasteboard(name: NSPasteboard.Name("clipit.test.\(UUID().uuidString)"))
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("clipit-\(UUID().uuidString)")
    }

    override func tearDown() {
        pb.releaseGlobally()
        try? FileManager.default.removeItem(at: dir)
    }

    private func pngData() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 7, pixelsHigh: 5, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    func testReadsPlainText() {
        pb.clearContents()
        pb.setString("hello there", forType: .string)
        let c = PasteboardReader.read(pb)
        XCTAssertEqual(c?.kind, .text)
        XCTAssertEqual(c?.text, "hello there")
        XCTAssertNil(c?.rtf)
    }

    func testReadsLinkAndFormatting() {
        pb.clearContents()
        pb.setString("https://example.com/x", forType: .string)
        pb.setData(Data("rtfdata".utf8), forType: .rtf)
        let c = PasteboardReader.read(pb)
        XCTAssertEqual(c?.kind, .link)
        XCTAssertEqual(c?.rtf, Data("rtfdata".utf8))
    }

    func testReadsImageWithDimensions() {
        pb.clearContents()
        pb.setData(pngData(), forType: .png)
        let c = PasteboardReader.read(pb)
        XCTAssertEqual(c?.kind, .image)
        XCTAssertEqual(c?.width, 7)
        XCTAssertEqual(c?.height, 5)
    }

    func testConvertsTiffToPng() {
        pb.clearContents()
        let tiff = NSBitmapImageRep(data: pngData())!.tiffRepresentation!
        pb.setData(tiff, forType: .tiff)
        let c = PasteboardReader.read(pb)
        XCTAssertEqual(c?.kind, .image)
        XCTAssertEqual(c?.png?.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
    }

    func testSkipsOversizedText() {
        pb.clearContents()
        pb.setString(String(repeating: "a", count: 101), forType: .string)
        XCTAssertNil(PasteboardReader.read(pb, maxTextBytes: 100))
        XCTAssertEqual(PasteboardReader.read(pb, maxTextBytes: 101)?.text?.count, 101)
    }

    func testDropsOversizedFormattingButKeepsText() {
        pb.clearContents()
        pb.setString("small", forType: .string)
        pb.setData(Data(count: 101), forType: .rtf)
        pb.setData(Data(count: 50), forType: .html)
        let c = PasteboardReader.read(pb, maxTextBytes: 100)
        XCTAssertEqual(c?.text, "small")
        XCTAssertNil(c?.rtf)
        XCTAssertEqual(c?.html?.count, 50)
    }

    func testSkipsOversizedImages() {
        let png = pngData()
        pb.clearContents()
        pb.setData(png, forType: .png)
        XCTAssertNil(PasteboardReader.read(pb, maxImageBytes: png.count - 1))
        XCTAssertEqual(PasteboardReader.read(pb, maxImageBytes: png.count)?.kind, .image)

        pb.clearContents()
        pb.setData(NSBitmapImageRep(data: png)!.tiffRepresentation!, forType: .tiff)
        XCTAssertNil(PasteboardReader.read(pb, maxImageBytes: 10))
        XCTAssertEqual(PasteboardReader.read(pb)?.kind, .image)
    }

    func testReadsFiles() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f1 = dir.appendingPathComponent("a.txt")
        let f2 = dir.appendingPathComponent("b.txt")
        try "x".write(to: f1, atomically: true, encoding: .utf8)
        try "y".write(to: f2, atomically: true, encoding: .utf8)
        pb.clearContents()
        pb.writeObjects([f1 as NSURL, f2 as NSURL])
        let c = PasteboardReader.read(pb)
        XCTAssertEqual(c?.kind, .files)
        XCTAssertEqual(c?.text?.split(separator: "\n").count, 2)
    }

    func testSkipsEveryKnownSecretMarker() {
        for marker in PasteboardReader.concealedTypes {
            pb.clearContents()
            pb.setString("s3cret", forType: .string)
            pb.setData(Data(), forType: NSPasteboard.PasteboardType(marker))
            XCTAssertNil(PasteboardReader.read(pb), marker)
        }

        for marker in ["org.nspasteboard.AutoGeneratedType", "de.petermaurer.TransientPasteboardType"] {
            XCTAssertTrue(PasteboardReader.concealedTypes.contains(marker), marker)
        }
    }

    func testSkipsConcealedAndBlank() {
        pb.clearContents()
        pb.setString("s3cret", forType: .string)
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        XCTAssertNil(PasteboardReader.read(pb))

        pb.clearContents()
        pb.setString("  \n\t ", forType: .string)
        XCTAssertNil(PasteboardReader.read(pb))
    }

    func testWriterRoundTripsTextImageFiles() throws {
        let store = ClipStore(directory: dir)

        let t = try XCTUnwrap(store.add(ClipCandidate(kind: .text, text: "round", rtf: Data("rtf".utf8), html: Data("<b>h</b>".utf8)), sourceBundleID: nil, sourceName: nil))
        XCTAssertTrue(PasteboardWriter.write(t, store: store, to: pb))
        XCTAssertEqual(pb.string(forType: .string), "round")
        XCTAssertEqual(pb.data(forType: .rtf), Data("rtf".utf8))
        XCTAssertEqual(pb.data(forType: .html), Data("<b>h</b>".utf8))

        let png = pngData()
        let i = try XCTUnwrap(store.add(ClipCandidate(kind: .image, png: png, width: 7, height: 5), sourceBundleID: nil, sourceName: nil))
        XCTAssertTrue(PasteboardWriter.write(i, store: store, to: pb))
        XCTAssertEqual(pb.data(forType: .png), png)

        let f = try XCTUnwrap(store.add(ClipCandidate(kind: .files, text: "/tmp/one.txt\n/tmp/two.txt"), sourceBundleID: nil, sourceName: nil))
        XCTAssertTrue(PasteboardWriter.write(f, store: store, to: pb))
        let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL]
        XCTAssertEqual(urls?.map(\.path), ["/tmp/one.txt", "/tmp/two.txt"])
    }

    func testMonitorCapturesChangesOnlyOnce() {
        var captured: [String] = []
        let monitor = ClipboardMonitor(pasteboard: pb) { captured.append($0.text ?? "") }

        func settle() {
            let done = expectation(description: "drained")
            monitor.drain { done.fulfill() }
            wait(for: [done], timeout: 5)
        }

        monitor.poll()
        settle()
        XCTAssertTrue(captured.isEmpty)

        pb.clearContents()
        pb.setString("first", forType: .string)
        monitor.poll()
        monitor.poll()
        settle()
        XCTAssertEqual(captured, ["first"])

        pb.clearContents()
        pb.setString("ours", forType: .string)
        monitor.skipCurrentContents()
        monitor.poll()
        settle()
        XCTAssertEqual(captured, ["first"])
    }

    func testMonitorReadsOffTheMainThreadAndDeliversOnIt() {
        var readOnMain: Bool?
        var deliveredOnMain: Bool?
        let monitor = ClipboardMonitor(
            pasteboard: pb,
            reader: { pasteboard in
                readOnMain = Thread.isMainThread
                return PasteboardReader.read(pasteboard)
            },
            onCapture: { _ in deliveredOnMain = Thread.isMainThread }
        )

        pb.clearContents()
        pb.setData(NSBitmapImageRep(data: pngData())!.tiffRepresentation!, forType: .tiff)
        monitor.poll()

        let done = expectation(description: "drained")
        monitor.drain { done.fulfill() }
        wait(for: [done], timeout: 5)

        XCTAssertEqual(readOnMain, false)
        XCTAssertEqual(deliveredOnMain, true)
    }

    func testMonitorDropsAReadThatWasOvertakenByANewCopy() {
        var captured: [String] = []
        var overtaken = false
        let monitor = ClipboardMonitor(
            pasteboard: pb,
            reader: { pasteboard in
                let candidate = PasteboardReader.read(pasteboard)
                if !overtaken {
                    overtaken = true
                    DispatchQueue.main.sync {
                        pasteboard.clearContents()
                        pasteboard.setString("newer", forType: .string)
                    }
                }
                return candidate
            },
            onCapture: { captured.append($0.text ?? "") }
        )

        pb.clearContents()
        pb.setString("older", forType: .string)
        monitor.poll()

        let done = expectation(description: "drained")
        monitor.drain { done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertTrue(captured.isEmpty)

        monitor.poll()
        let again = expectation(description: "drained again")
        monitor.drain { again.fulfill() }
        wait(for: [again], timeout: 5)
        XCTAssertEqual(captured, ["newer"])
    }
}

final class KeyboardLayoutTests: XCTestCase {
    private func layoutData(_ id: String) throws -> Data {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        let list = try XCTUnwrap(TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])
        let source = try XCTUnwrap(list.first, "layout \(id) not installed")
        return try XCTUnwrap(KeyboardLayout.layoutData(of: source))
    }

    func testVKeyOnUS() throws {
        XCTAssertEqual(KeyboardLayout.keyCode(for: "v", layoutData: try layoutData("com.apple.keylayout.US")), kVK_ANSI_V)
    }

    func testVKeyOnDvorakIsThePhysicalPeriodKey() throws {
        XCTAssertEqual(KeyboardLayout.keyCode(for: "v", layoutData: try layoutData("com.apple.keylayout.Dvorak")), kVK_ANSI_Period)
    }

    func testMissingLayoutAndUnknownCharacter() throws {
        XCTAssertNil(KeyboardLayout.keyCode(for: "v", layoutData: nil))
        XCTAssertNil(KeyboardLayout.keyCode(for: "€", layoutData: try layoutData("com.apple.keylayout.US")))
    }
}

final class MenuTitleTests: XCTestCase {
    func testTitleIncludesVersionWhenKnown() {
        XCTAssertEqual(AppDelegate.menuTitle(version: "1.2.3"), "ClipIt 1.2.3")
        XCTAssertEqual(AppDelegate.menuTitle(version: nil), "ClipIt")
        XCTAssertEqual(AppDelegate.menuTitle(version: ""), "ClipIt")
    }
}

final class FloatingPanelTests: XCTestCase {
    func testPanelIsMovableByItsBackgroundAndStillFloats() {
        let panel = FloatingPanel.make(content: NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 80)), size: NSSize(width: 100, height: 80))
        XCTAssertTrue(panel.isMovableByWindowBackground)
        XCTAssertEqual(panel.level, .floating)
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
    }
}

@MainActor
final class DragAreaTests: XCTestCase {
    private func makePanel() -> (FloatingPanel, NSView, NSSize) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clipit-\(UUID().uuidString)")
        let model = PanelModel(store: ClipStore(directory: dir), targetAppName: "")
        let host = NSHostingView(rootView: HistoryView(model: model))
        let size = host.fittingSize
        let panel = FloatingPanel.make(content: host, size: size)
        host.layoutSubtreeIfNeeded()
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return (panel, host, size)
    }

    private func hit(_ host: NSView, x: CGFloat, yFromTop: CGFloat, height: CGFloat) -> NSView? {
        let y = host.isFlipped ? yFromTop : height - yFromTop
        let point = host.convert(NSPoint(x: x, y: y), to: host.superview)
        return host.hitTest(point)
    }

    func testEmptyHeaderAndFooterSpaceDragsTheWindow() {
        let (panel, host, size) = makePanel()
        XCTAssertTrue(WindowDragView().mouseDownCanMoveWindow)

        let header = hit(host, x: size.width / 2, yFromTop: 4, height: size.height)
        XCTAssertTrue(header is WindowDragView, "header hit: \(String(describing: header))")

        let footer = hit(host, x: size.width / 2, yFromTop: size.height - 22, height: size.height)
        XCTAssertTrue(footer is WindowDragView, "footer hit: \(String(describing: footer))")

        let list = hit(host, x: 100, yFromTop: 300, height: size.height)
        XCTAssertFalse(list is WindowDragView)
        _ = panel
    }
}

final class LoginItemTextTests: XCTestCase {
    func testFailureTextKeepsTheSystemReasonAndSaysWhatToDo() {
        let error = NSError(domain: "SMAppServiceErrorDomain", code: 1, userInfo: [NSLocalizedDescriptionKey: "Operation not permitted"])
        let text = AppDelegate.loginItemFailureText(error)
        XCTAssertTrue(text.hasPrefix("Operation not permitted"))
        XCTAssertTrue(text.contains("System Settings > General > Login Items"))
        XCTAssertTrue(text.contains("+ button"))
    }
}

final class ErrorSurfaceTests: XCTestCase {
    func testPanelShowsStoreErrorUntilDismissed() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clipit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: dir.appendingPathComponent("history.json"))

        let store = ClipStore(directory: dir)
        let model = PanelModel(store: store, targetAppName: "")
        let message = try XCTUnwrap(model.errorMessage)
        XCTAssertTrue(message.contains("history.json.bad"))

        model.dismissError()
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(store.lastError)
    }

    func testNoErrorOnCleanStore() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clipit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(PanelModel(store: ClipStore(directory: dir), targetAppName: "").errorMessage)
    }
}

final class SectionTitleTests: XCTestCase {
    func testOlderItemsGetFullDateTitlesAndFormatterIsShared() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clipit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ClipStore(directory: dir)
        let old = Date(timeIntervalSince1970: 1_577_880_000)
        store.add(ClipCandidate(kind: .text, text: "old"), sourceBundleID: nil, sourceName: nil, date: old)
        store.add(ClipCandidate(kind: .text, text: "new"), sourceBundleID: nil, sourceName: nil)

        let model = PanelModel(store: store, targetAppName: "")
        XCTAssertEqual(model.sections.map(\.title), ["Today", PanelModel.dayFormatter.string(from: old)])
        XCTAssertTrue(PanelModel.dayFormatter === PanelModel.dayFormatter)
    }
}

final class PreviewCacheTests: XCTestCase {
    func testImageIsLoadedOnceAndServedFromCache() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clipit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ClipStore(directory: dir)

        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png = rep.representation(using: .png, properties: [:])!
        let item = try XCTUnwrap(store.add(ClipCandidate(kind: .image, png: png, width: 4, height: 3), sourceBundleID: nil, sourceName: nil))

        let model = PanelModel(store: store, targetAppName: "")
        let first = try XCTUnwrap(model.image(for: item))
        try FileManager.default.removeItem(at: store.blobURL(try XCTUnwrap(item.imageFile)))
        let second = try XCTUnwrap(model.image(for: item))
        XCTAssertTrue(first === second)

        let text = ClipItem(id: UUID(), kind: .text, text: "t", date: Date(), fingerprint: "x")
        XCTAssertNil(model.image(for: text))
    }
}

final class PanelModelTests: XCTestCase {
    func testNavigationSelectionAndDelete() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clipit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ClipStore(directory: dir)
        for s in ["a", "b", "c"] { store.add(ClipCandidate(kind: .text, text: s), sourceBundleID: nil, sourceName: nil) }

        let model = PanelModel(store: store, targetAppName: "X")
        XCTAssertEqual(model.selected?.text, "c")
        model.move(1)
        XCTAssertEqual(model.selected?.text, "b")
        model.move(10)
        XCTAssertEqual(model.selected?.text, "a")
        model.move(-10)
        XCTAssertEqual(model.selected?.text, "c")

        model.query = "b"
        XCTAssertEqual(model.results.map(\.text), ["b"])
        XCTAssertEqual(model.selected?.text, "b")

        model.query = ""
        XCTAssertEqual(model.selected?.text, "b")
        model.deleteSelected()
        XCTAssertEqual(model.results.map(\.text), ["c", "a"])
        XCTAssertEqual(model.selected?.text, "a")

        var pasted: String?
        model.onPaste = { pasted = $0.text }
        model.pasteSelected()
        XCTAssertEqual(pasted, "a")
        XCTAssertEqual(model.sections.map(\.title), ["Today"])
    }
}
