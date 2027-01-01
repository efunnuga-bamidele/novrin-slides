import CryptoKit
import Darwin
import Foundation

/// Knows a file's contents again.
public struct Stamp: Codable, Equatable, Sendable {
    let hash: String
    public init(_ data: Data) { hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

/// Reads and saves files under the safety rules in docs/design.md.
public struct Keeper: Sendable {
    /// What has to be at the destination for saving to go ahead.
    public enum Before: Equatable, Sendable {
        /// Exactly this.
        case this(Stamp)
        /// Nothing, or something the user agreed to have moved to the Trash.
        case replace
    }

    /// Where the file as it was before the first change is kept. nil keeps none.
    public var earlier: URL?
    /// Puts a file in the Trash.
    public var trash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    /// For tests: called with the temporary file just before the swap.
    var beforeSwap: @Sendable (URL) -> Void = { _ in }

    public init(earlier: URL? = nil) { self.earlier = earlier }

    public func open(_ url: URL) throws(Trouble) -> (Opened, Stamp) {
        let data = try read(url.resolvingSymlinksInPath())
        return (try Opened.read(data), Stamp(data))
    }

    /// Whether the file still has the contents we know. Throws when it cannot be read.
    public func isUnchanged(_ url: URL, _ stamp: Stamp) throws(Trouble) -> Bool { Stamp(try read(url.resolvingSymlinksInPath())) == stamp }

    private func read(_ url: URL) throws(Trouble) -> Data {
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard size.isRegularFile == true else { throw Trouble.damaged("It is not a file.") }
            guard size.fileSize ?? 0 <= Limits.bytes else { throw Trouble.damaged("It is larger than 500 MB. That is more than Novrin Slides opens.") }
            return try Data(contentsOf: url)
        } catch let t as Trouble { throw t } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile { throw .missing } catch { throw .refused(error.localizedDescription) }
    }

    /// Puts `data`, which has been read back already, into the file, and returns its stamp. When it throws, the file is as it was.
    /// `keepOld` puts what was there into `earlier` first.
    public func save(_ data: Data, to place: URL, before: Before, keepOld: Bool = false) throws(Trouble) -> Stamp {
        let url = place.resolvingSymlinksInPath()
        let stamp = Stamp(data)
        if case .this(let known) = before {
            guard try isUnchanged(url, known) else { throw .changed }
            guard access(url.path, W_OK) == 0 else { throw .refused("The file is locked or may not be changed.") }
            if known == stamp { return stamp }
        }
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)\(Self.partial)")
        try write(data, to: temporary)
        var isLeftOver = true
        defer { if isLeftOver { unlink(temporary.path) } }
        beforeSwap(temporary)

        switch before {
        case .replace:
            let hadOld = (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
            if hadOld { do { try trash(url) } catch { throw .refused("The old file could not be moved to the Trash: \(error.localizedDescription)") } }
            do { try takePlace(temporary, url) } catch { throw hadOld ? .refused("\(error.text) The old file is in the Trash.") : error }
            isLeftOver = false
        case .this(let known):
            // Permissions, tags and other extras go along; the dates are new
            copyfile(url.path, temporary.path, nil, copyfile_flags_t(COPYFILE_SECURITY | COPYFILE_XATTR))
            // It brings the old date along, and then a backup would take the file for unchanged
            var times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), timespec(tv_sec: 0, tv_nsec: Int(UTIME_NOW))]
            utimensat(AT_FDCWD, temporary.path, &times, 0)
            if keepOld, let earlier { try keep(url, in: earlier) }
            guard try swap(temporary, url) else {
                // USB sticks and some servers cannot swap. Look once more, then replace in one step.
                guard try isUnchanged(url, known) else { throw .changed }
                guard Darwin.rename(temporary.path, url.path) == 0 else { throw .refused(Self.reason()) }
                isLeftOver = false
                break
            }
            // The old contents have the temporary name now. If they are not the ones we know, put them back.
            guard let old = try? Data(contentsOf: temporary), Stamp(old) == known else {
                // If even that fails, both stay: the other one's contents must not be deleted
                isLeftOver = (try? swap(temporary, url)) == true
                throw .changed
            }
        }
        sync(url.deletingLastPathComponent())
        return stamp
    }

    static let partial = ".novrin-partial"

    private func write(_ data: Data, to url: URL) throws(Trouble) {
        let file = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard file >= 0 else { throw .refused(Self.reason()) }
        var done = 0
        let fine = data.withUnsafeBytes { bytes in
            while done < bytes.count {
                let n = Darwin.write(file, bytes.baseAddress! + done, bytes.count - done)
                if n < 0, errno == EINTR { continue }
                if n <= 0 { return false }
                done += n
            }
            // Some disks know only fsync
            return fcntl(file, F_FULLFSYNC) == 0 || fsync(file) == 0
        }
        let why = Self.reason()
        guard close(file) == 0, fine, (try? Data(contentsOf: url)) == data else {
            unlink(url.path)
            throw .refused(fine ? "The disk did not keep what was written." : why)
        }
    }

    /// False when the disk cannot do it.
    private func swap(_ a: URL, _ b: URL) throws(Trouble) -> Bool {
        if renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 { return true }
        switch errno {
        case ENOTSUP, EINVAL: return false
        case ENOENT: throw .missing
        case let code: throw .refused(Self.reason(code))
        }
    }

    /// Gives a file its name only when nothing has it.
    private func takePlace(_ a: URL, _ b: URL) throws(Trouble) {
        if renamex_np(a.path, b.path, UInt32(RENAME_EXCL)) == 0 { return }
        switch errno {
        case EEXIST: throw .taken
        case ENOTSUP, EINVAL:
            // Claim the name with an empty file, which only works when it is free
            let claim = Darwin.open(b.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            guard claim >= 0 else { throw errno == EEXIST ? .taken : .refused(Self.reason()) }
            close(claim)
            guard Darwin.rename(a.path, b.path) == 0 else {
                let why = Self.reason()
                unlink(b.path)
                throw .refused(why)
            }
        case let code: throw .refused(Self.reason(code))
        }
    }

    private func sync(_ folder: URL) {
        let f = Darwin.open(folder.path, O_RDONLY)
        if f >= 0 { fsync(f); close(f) }
    }

    static func reason(_ code: Int32 = errno) -> String {
        switch code {
        case ENOSPC, EDQUOT: "The disk is full."
        case EACCES, EPERM: "macOS does not allow writing there."
        case EROFS: "This disk can only be read."
        default: String(cString: strerror(code)) + "."
        }
    }

    // MARK: Earlier versions

    static let keptVersions = 60

    private func keep(_ url: URL, in folder: URL) throws(Trouble) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "\(url.deletingPathExtension().lastPathComponent.prefix(120)) \(f.string(from: Date())) \(freshID().prefix(4)).\(url.pathExtension)"
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let copy = folder.appendingPathComponent(name)
            try FileManager.default.copyItem(at: url, to: copy)
            try? FileManager.default.setAttributes([.modificationDate: Date(), .immutable: false], ofItemAtPath: copy.path)
        } catch { throw .refused("The earlier version could not be kept: \(error.localizedDescription)") }
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantFuture }
        for old in all.filter({ !$0.lastPathComponent.hasPrefix(".") }).sorted(by: { date($0) > date($1) }).dropFirst(Self.keptVersions) { try? FileManager.default.removeItem(at: old) }
    }
}
