import AppKit
import NovrinKit
import Observation
import SlidesCore

/// What all windows share: where the app keeps its things, and what was opened last.
@MainActor @Observable final class Desk {
    struct Kept: Codable { var recent: [String] = []; var snaps = true; var showsNotes = true; var noteSize = 18.0 }

    let folder: AppFolder
    @ObservationIgnored let keeper: Keeper
    /// nil when even the app's own folder cannot be written. Said in every window.
    @ObservationIgnored let safety: SafetyBox?
    @ObservationIgnored let isReal: Bool
    var kept = Kept() { didSet { try? store.save(kept) } }
    @ObservationIgnored private let store: JSONStore<Kept>
    /// The clipboard; a demo has its own.
    @ObservationIgnored var board = NSPasteboard.general
    @ObservationIgnored var saveDelay = 2.0

    init(folder: AppFolder, isReal: Bool = true, keeper: Keeper? = nil) {
        self.folder = folder
        self.isReal = isReal
        self.keeper = keeper ?? Keeper(earlier: folder.file("Earlier versions"))
        safety = try? SafetyBox(folder.file("Safety copies"))
        store = JSONStore(folder: folder, name: "settings.json")
        if case .value(let k)? = try? store.load() { kept = k }
    }

    var recent: [URL] { kept.recent.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) } }
    func note(_ file: URL) {
        kept.recent = Array(([file.path] + kept.recent.filter { $0 != file.path }).prefix(12))
        if isReal { NSDocumentController.shared.noteNewRecentDocumentURL(file) }
    }
}

struct Notice: Identifiable {
    enum Kind { case info, saving }
    struct Action: Identifiable { let title: String; let run: @MainActor () -> Void; var id: String { title } }
    let id = UUID()
    var kind = Kind.info
    let title, text: String
    var actions: [Action] = []
}

/// Packing, drawing and writing files, beside the window. Not on Swift's own few threads: those must never wait for each other.
enum Backstage {
    private static let queue = DispatchQueue(label: "org.novrin.slides.work", qos: .userInitiated, attributes: .concurrent)
    static func run<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in queue.async { c.resume(with: Result(catching: body)) } }
    }
}
