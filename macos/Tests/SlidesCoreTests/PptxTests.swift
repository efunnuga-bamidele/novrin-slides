import Foundation
import Testing
@testable import SlidesCore

@Suite struct PptxWriting {
    @Test(arguments: Theme.names) func everythingComesBack(_ name: String) throws {
        let d = Sample.full(Theme.all(CGSize(width: 960, height: 540)).first { $0.id == name }!)
        let data = try PptxWriter.write(d), back = try Opened.read(data)
        #expect(back.losses.isEmpty && back.kind == .powerPoint && back.hints.isEmpty)
        #expect(back.deck.slides[0].title == "A garden for everyone")
        #expect(back.deck.slides[1].isHidden)
        #expect(back.deck.pictures == d.pictures)
        // And a second time, from what was read
        #expect(try Opened.read(PptxWriter.write(back.deck)).losses.isEmpty)
        if let out = ProcessInfo.processInfo.environment["NOVRIN_TEST_OUT"] { try data.write(to: URL(fileURLWithPath: out).appendingPathComponent(name + ".pptx")) }
    }
}
