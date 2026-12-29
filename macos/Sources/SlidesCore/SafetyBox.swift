import Darwin
import Foundation

/// What is needed to bring an open presentation back after a crash.
public struct SafetyCopy: Sendable {
    /// The file it belongs to, and what we knew to be in it.
    public var file: URL?
    public var stamp: Stamp?
    public var title: String
    public var deck: Deck
    public init(file: URL?, stamp: Stamp?, title: String, deck: Deck) {
        self.file = file
        self.stamp = stamp
        self.title = title
        self.deck = deck
    }
}

/// Safety copies of the presentations that are open. Every run of the app has a folder of its own and holds a lock in it,
/// so a second run can tell what a crash left from what is in use.
public final class SafetyBox: Sendable {
    public struct Found: Sendable {
        public let url: URL
        /// The copy, or why it cannot be read.
        public let content: Result<SafetyCopy, Trouble>
    }

    private struct Label: Codable { var file: String?; var stamp: Stamp?; var title: String }

    private let root, mine: URL
    private let lock: Int32

    public init(_ root: URL) throws(Trouble) {
        self.root = root
        mine = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do { try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) } catch { throw .refused(error.localizedDescription) }
        lock = Darwin.open(mine.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw .refused(Keeper.reason()) }
    }
    deinit { close(lock) }

    /// Two files: the presentation in our own format, and a label saying where it belongs. The label is written first,
    /// and a presentation without a label still opens.
    public func put(_ copy: SafetyCopy, for id: String) throws(Trouble) {
        do {
            try JSONEncoder().encode(Label(file: copy.file?.path, stamp: copy.stamp, title: copy.title)).write(to: label(id, mine), options: .atomic)
        } catch { throw .refused(error.localizedDescription) }
        // Read back in there: a copy that cannot be read would be no help. The one before stays then.
        let data = try FileFormat.encode(copy.deck)
        let temporary = mine.appendingPathComponent(".\(id)\(Keeper.partial)")
        do {
            try data.write(to: temporary)
            let f = Darwin.open(temporary.path, O_RDONLY)
            if f >= 0 { fsync(f); close(f) }
        } catch { throw .refused(error.localizedDescription) }
        guard Darwin.rename(temporary.path, presentation(id, mine).path) == 0 else { throw .refused(Keeper.reason()) }
    }

    /// Only when the work is safe somewhere else, or the user does not want it.
    public func remove(_ id: String) {
        try? FileManager.default.removeItem(at: presentation(id, mine))
        try? FileManager.default.removeItem(at: label(id, mine))
    }

    /// What earlier runs left behind. Nothing is removed.
    public func leftBehind() -> [Found] {
        let manager = FileManager.default
        var found: [Found] = []
        for folder in (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where folder.lastPathComponent != mine.lastPathComponent {
            let f = Darwin.open(folder.appendingPathComponent("lock").path, O_RDWR | O_CLOEXEC)
            // Without a lock file it is not a folder of ours, or one just being made
            guard f >= 0 else { continue }
            defer { close(f) }
            guard flock(f, LOCK_EX | LOCK_NB) == 0 else { continue }
            let copies = ((try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == FileFormat.ending }
            if copies.isEmpty { try? manager.removeItem(at: folder); continue }
            found += copies.sorted { $0.path < $1.path }.map { Found(url: $0, content: Self.read($0)) }
        }
        return found
    }

    /// Takes away one that `leftBehind` found, once it is safe elsewhere.
    public func discard(_ found: Found) {
        try? FileManager.default.removeItem(at: found.url)
        try? FileManager.default.removeItem(at: found.url.deletingPathExtension().appendingPathExtension("json"))
    }

    /// Moves one that cannot be read to a folder where it stays. Returns its new place.
    public func setAside(_ found: Found, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let place = folder.appendingPathComponent(found.url.lastPathComponent)
        try FileManager.default.moveItem(at: found.url, to: place)
        return place
    }

    private static func read(_ url: URL) -> Result<SafetyCopy, Trouble> {
        do {
            let (opened, _) = try Keeper().open(url)
            let label = (try? Data(contentsOf: url.deletingPathExtension().appendingPathExtension("json"))).flatMap { try? JSONDecoder().decode(Label.self, from: $0) }
            return .success(SafetyCopy(file: label?.file.map { URL(fileURLWithPath: $0) }, stamp: label?.stamp, title: label?.title ?? "Untitled", deck: opened.deck))
        } catch { return .failure(error) }
    }

    private func presentation(_ id: String, _ folder: URL) -> URL { folder.appendingPathComponent(id).appendingPathExtension(FileFormat.ending) }
    private func label(_ id: String, _ folder: URL) -> URL { folder.appendingPathComponent(id).appendingPathExtension("json") }
}
