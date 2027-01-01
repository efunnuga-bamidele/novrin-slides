import Foundation
import Testing
@testable import SlidesCore

/// Backups and syncing look at the date of a file, and so does the Finder. What goes along from the old file must not bring its date.
@Suite struct SavingDateTests {
    @Test func aSavedFileIsNew() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("novrin-date-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let f = folder.appendingPathComponent("a.file"), k = Keeper()
        let known = try k.save(Data("one".utf8), to: f, before: .replace)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000), .posixPermissions: 0o640], ofItemAtPath: f.path)
        #expect(setxattr(f.path, "org.novrin.test", "x", 1, 0, 0) == 0)
        let began = Date()
        _ = try k.save(Data("two".utf8), to: f, before: .this(known))
        let now = try FileManager.default.attributesOfItem(atPath: f.path), date = try #require(now[.modificationDate] as? Date)
        #expect(date > began.addingTimeInterval(-2) && date < Date().addingTimeInterval(2), "\(date)")
        #expect(now[.posixPermissions] as? Int == 0o640 && getxattr(f.path, "org.novrin.test", nil, 0, 0, 0) == 1)
        #expect(try Data(contentsOf: f) == Data("two".utf8))
    }
}
