import Foundation
import Testing
@testable import SlidesCore

@Suite struct OwnFormat {
    @Test func comesBackWhole() throws {
        let d = Sample.full(), back = try Opened.read(FileFormat.encode(d))
        #expect(back.isWhole && back.kind == .own && back.deck == d.inOrder())
        #expect(try FileFormat.encode(d) == FileFormat.encode(back.deck))
    }
    @Test func newerFilesAreRefused() throws {
        let data = try changed(FileFormat.encode(Sample.full())) { $0.replace("presentation.json", "\"version\":1", "\"version\":2") }
        #expect(trouble { _ = try Opened.read(data) } == .newer(2))
    }
    @Test func unknownThingsAreNoticed() throws {
        let data = try FileFormat.encode(Sample.full())
        #expect(try !Opened.read(changed(data) { $0.replace("presentation.json", "\"width\":960", "\"width\":960,\"sparkle\":true") }).isWhole)
        #expect(try !Opened.read(changed(data) { $0.put("extra.txt", "x") }).isWhole)
    }
    @Test func damagedFilesAreRefused() throws {
        let data = try FileFormat.encode(Sample.full())
        for cut in [0, 10, data.count / 2, data.count - 30] { #expect(trouble { _ = try Opened.read(data.prefix(cut)) } != nil) }
        var odd = data
        odd[60] ^= 0xFF
        #expect(trouble { _ = try Opened.read(odd) } != nil)
        let id = Pictures.id(Sample.picture())
        #expect(trouble { _ = try Opened.read(changed(data) { $0["pictures/" + id] = Data([1, 2, 3]) }) } != nil)
        #expect(trouble { _ = try Opened.read(changed(data) { $0["pictures/" + id] = nil }) } != nil)
        #expect(trouble { _ = try Opened.read(changed(data) { $0.replace("presentation.json", "\"width\":960", "\"width\":1e300") }) } != nil)
        #expect(trouble { _ = try Opened.read(Data("hello".utf8)) } != nil)
        #expect(trouble { _ = try Opened.read(Data([0xD0, 0xCF, 0x11, 0xE0, 1, 2])) }?.text.contains("password") == true)
    }
    /// A small file that says it is small and unpacks to more than there is room for.
    @Test func bombsStopEarly() throws {
        let data = try Zip.write([("a.xml", Data(count: 50_000_000))])
        #expect(data.count < 200_000)
        var z = try Zip(data, room: 1_000_000)
        #expect(trouble { _ = try z.read("a.xml") }?.text.contains("larger") == true)
        var twice = try Zip(data, room: 60_000_000)
        _ = try twice.read("a.xml")
        #expect(trouble { _ = try twice.read("a.xml") } != nil)
    }
    @Test func xmlWithEntitiesIsRefused() {
        for t in ["<!DOCTYPE a [<!ENTITY x \"y\">]><a>&x;</a>", "<!DOCTYPE a SYSTEM \"file:///etc/passwd\"><a/>", "<a>", String(repeating: "<a>", count: 300) + String(repeating: "</a>", count: 300)] {
            #expect(trouble { _ = try XML.read(Data(t.utf8)) } != nil)
        }
    }
}

@Suite struct Keeping {
    let f = Folder()
    @Test func savesAndNoticesOthers() throws {
        let k = Keeper(earlier: f["earlier"]), url = f["a.novrinslides"], one = try FileFormat.encode(Sample.full())
        var d = Sample.full()
        d.slides[0].notes = "other"
        let two = try FileFormat.encode(d), stamp = try k.save(one, to: url, before: .replace)
        #expect(try k.open(url).1 == stamp)
        let next = try k.save(two, to: url, before: .this(stamp), keepOld: true)
        #expect(try Data(contentsOf: url) == two)
        let kept = try #require(try FileManager.default.contentsOfDirectory(at: f["earlier"], includingPropertiesForKeys: nil).first)
        #expect(try Data(contentsOf: kept) == one)
        // Somebody else writes
        try Data("mine".utf8).write(to: url)
        #expect(trouble { _ = try k.save(one, to: url, before: .this(next)) } == .changed)
        #expect(try Data(contentsOf: url) == Data("mine".utf8))
        try FileManager.default.removeItem(at: url)
        #expect(trouble { _ = try k.save(one, to: url, before: .this(next)) } == .missing)
        #expect(f.names == ["earlier"])
    }
    @Test func othersInTheLastMomentLoseNothing() throws {
        let url = f["a.pptx"]
        var k = Keeper()
        let stamp = try k.save(Data("one".utf8), to: url, before: .replace)
        k.beforeSwap = { _ in try! Data("theirs".utf8).write(to: url) }
        #expect(trouble { _ = try k.save(Data("two".utf8), to: url, before: .this(stamp)) } == .changed)
        #expect(try Data(contentsOf: url) == Data("theirs".utf8))
        #expect(f.names == ["a.pptx"])
    }
    @Test func replacingGoesToTheTrash() throws {
        let url = f["a.pptx"], bin = f["bin"]
        try Data("old".utf8).write(to: url)
        var k = Keeper()
        k.trash = { try FileManager.default.moveItem(at: $0, to: bin) }
        _ = try k.save(Data("new".utf8), to: url, before: .replace)
        #expect(try Data(contentsOf: bin) == Data("old".utf8) && Data(contentsOf: url) == Data("new".utf8))
    }
    @Test func linksStayLinks() throws {
        let real = f["real.pptx"], link = f["link.pptx"], k = Keeper(), stamp = try k.save(Data("one".utf8), to: real, before: .replace)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        _ = try k.save(Data("two".utf8), to: link, before: .this(stamp))
        #expect(try Data(contentsOf: real) == Data("two".utf8))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == real.path)
    }
    @Test func copiesOfACrashComeBack() throws {
        let d = Sample.full(), stamp = Stamp(Data("x".utf8))
        var box: SafetyBox? = try SafetyBox(f["safety"])
        try box!.put(SafetyCopy(file: f["a.pptx"], stamp: stamp, title: "A", deck: d), for: "one")
        // While it is in use nobody else sees it
        let other = try SafetyBox(f["safety"])
        #expect(other.leftBehind().isEmpty)
        box = nil
        let found = other.leftBehind(), copy = try found[0].content.get()
        #expect(found.count == 1 && copy.deck == d.inOrder() && copy.stamp == stamp && copy.title == "A" && copy.file?.lastPathComponent == "a.pptx")
        other.discard(found[0])
        #expect(other.leftBehind().isEmpty)
    }
}
