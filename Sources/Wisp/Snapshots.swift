import Foundation
import AppKit

/// Lightweight local history for the scratchpad. Keeps timestamped `.md`
/// copies in a `History/` folder, so an accidental wipe or overwrite is
/// recoverable by opening the folder.
///
/// No in-app restore UI by design — recovery is "open the folder, find
/// the version, copy what you need." That keeps it in the file-based
/// spirit of the app. The timing/shrink/prune decisions are pure so
/// they're unit-testable; only the recording entry points touch disk.
enum Snapshots {
    static let folderName = "History"
    static let prefix = "scratchpad-"
    static let suffix = ".md"
    /// How many of the newest snapshots to keep, whatever their age.
    /// Each is a full copy, but scratchpads are small, so the ring can
    /// be generous.
    static let keep = 30
    /// Behind those, the last snapshot of each earlier day, for this
    /// many days. Thirty by count alone covered under a day for someone
    /// who opens Wisp fifty times a day; this reaches back two months.
    static let keepDaily = 60

    /// History always lives in Wisp's own Application Support folder,
    /// never inside a user-chosen sync folder. A safety net kept inside
    /// the thing it protects isn't much of a net: two Macs would write
    /// into one ring, and every version would sync everywhere.
    static var folder: URL {
        StorageLocation.defaultFolder.appendingPathComponent(folderName)
    }

    /// All disk work is serialised here. Without it two snapshots taken
    /// in the same instant race, and the loser is whichever one the
    /// filesystem wrote first — which can be the shrink guard's copy.
    private static let queue = DispatchQueue(label: "com.sulemaanhamza.wisp.snapshots")

    // MARK: - Pure helpers (unit-tested)

    /// Did the text just collapse from something substantial to a
    /// fraction of itself (or nothing)? This is the "I accidentally
    /// selected all and deleted/replaced" case — worth preserving the
    /// old version immediately, before the save overwrites it.
    static func isDrasticShrink(old: String, new: String) -> Bool {
        let o = old.count
        guard o >= 40 else { return false }     // nothing substantial to protect
        let n = new.count
        if n == 0 { return true }               // wiped entirely
        return Double(n) < Double(o) * 0.5      // lost more than half
    }

    /// Given all filenames in the history folder, return the snapshot
    /// files to delete: everything but the newest `keep`, and behind
    /// them the last snapshot of each of `daily` earlier days. Names
    /// embed a sortable timestamp, so lexicographic order is
    /// chronological and the day is a prefix of the name.
    static func filesToPrune(_ names: [String], keep: Int, daily: Int = 0) -> [String] {
        let snaps = names
            .filter { $0.hasPrefix(prefix) && $0.hasSuffix(suffix) }
            .sorted()
        guard snaps.count > keep else { return [] }
        let older = snaps.prefix(snaps.count - keep)
        // `scratchpad-2026-06-13`: the day a snapshot was taken.
        let dayLength = prefix.count + 10
        var lastOfDay: [Substring: String] = [:]
        for name in older { lastOfDay[name.prefix(dayLength)] = name }
        let kept = Set(lastOfDay.values.sorted().suffix(daily))
        return older.filter { !kept.contains($0) }
    }

    /// Sortable, wall-clock filename: `scratchpad-2026-06-13-143022-481.md`.
    /// Milliseconds are in the name because a checkpoint and a shrink
    /// guard firing in the same second would otherwise collide, and the
    /// second write would replace the copy the first one just saved.
    static func filename(at date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss-SSS"
        return "\(prefix)\(f.string(from: date))\(suffix)"
    }

    // MARK: - Disk operations

    /// Snapshot the current content at a natural boundary — launch,
    /// panel dismiss, or quit. Deduped against the most recent snapshot,
    /// so repeatedly dismissing without changes won't pile up copies.
    /// This is the main path: it captures complete content when you
    /// step away, rather than mid-keystroke.
    static func recordCheckpoint(text: String) {
        guard !text.isEmpty else { return }
        queue.sync {
            if let kept = try? writeIfNew(content: text, now: Date(), in: folder) {
                prune(in: folder, keeping: [kept.lastPathComponent])
            }
        }
    }

    /// A safety snapshot is not a best-effort checkpoint. When it
    /// cannot be published, the replacement must not run.
    enum ProtectionError: Error {
        case historyUnavailable
    }

    /// Save after keeping any other writer's version and, for a large
    /// shrink, the old local text. The destination is not written until
    /// every required snapshot exists. The closure lets the self-tests
    /// exercise the real guard with disposable note and History paths.
    @discardableResult
    static func saveProtectingHistory(
        old: String, new: String, diskMovedOn: Bool, at url: URL,
        in history: URL = Snapshots.folder, write: () throws -> Void
    ) throws -> Bool {
        try queue.sync {
            var keptOther = false
            var protectedNames: Set<String> = []
            do {
                if diskMovedOn {
                    if let theirs = try? String(contentsOf: url, encoding: .utf8) {
                        if theirs != old, theirs != new {
                            let kept = try writeIfNew(content: theirs, now: Date(), in: history)
                            protectedNames.insert(kept.lastPathComponent)
                            keptOther = true
                        }
                    } else {
                        // Another encoding or a file cut short mid-character:
                        // keep the original bytes, not a lossy text conversion.
                        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
                        let kept = freeURL(at: Date(), in: history)
                        try FileManager.default.copyItem(at: url, to: kept)
                        protectedNames.insert(kept.lastPathComponent)
                        keptOther = true
                    }
                }
                if isDrasticShrink(old: old, new: new) {
                    let kept = try writeIfNew(content: old, now: Date(), in: history)
                    protectedNames.insert(kept.lastPathComponent)
                }
            } catch {
                throw ProtectionError.historyUnavailable
            }
            try write()
            // A clock correction must not make the very snapshots we
            // just relied on become immediate pruning candidates.
            if !protectedNames.isEmpty { prune(in: history, keeping: protectedNames) }
            return keptOther
        }
    }

    /// Before replacing what is on screen with a synced version, the
    /// old text needs the same mandatory protection as a destructive save.
    static func preserveBeforeReload(text: String, in history: URL = Snapshots.folder) throws {
        guard !text.isEmpty else { return }
        try queue.sync {
            let kept = try writeIfNew(content: text, now: Date(), in: history)
            prune(in: history, keeping: [kept.lastPathComponent])
        }
    }

    /// A failed save may coincide with a failed History directory.
    /// Keep at most one independent, local draft per editing session,
    /// outside History and outside the sync folder. Never merge it into
    /// scratchpad.md automatically: it is the whole unsaved note, not
    /// the suffix stored in Unsaved.md during an unreadable launch.
    static func keepFailedDraft(text: String, at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    static func revealInFinder() {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    // MARK: - Internals

    /// Must be called on `queue`.
    private static func writeIfNew(content: String, now: Date, in folder: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        // Dedupe: never write a copy identical to the most recent one.
        if let recent = mostRecentSnapshot(in: folder),
           let recentContent = try? String(contentsOf: recent, encoding: .utf8),
           recentContent == content {
            return recent
        }

        let destination = freeURL(at: now, in: folder)
        try content.write(to: destination, atomically: true, encoding: .utf8)
        return destination
    }

    /// A destination that doesn't exist yet. Milliseconds make a clash
    /// unlikely; the counter makes it impossible.
    private static func freeURL(at now: Date, in folder: URL) -> URL {
        let base = filename(at: now)
        var candidate = folder.appendingPathComponent(base)
        var n = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let stem = String(base.dropLast(suffix.count))
            candidate = folder.appendingPathComponent("\(stem)-\(n)\(suffix)")
            n += 1
        }
        return candidate
    }

    private static func mostRecentSnapshot(in folder: URL) -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        guard let latest = names
            .filter({ $0.hasPrefix(prefix) && $0.hasSuffix(suffix) })
            .sorted()
            .last
        else { return nil }
        return folder.appendingPathComponent(latest)
    }

    private static func prune(in folder: URL, keeping: Set<String>) {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in filesToPrune(names, keep: keep, daily: keepDaily) where !keeping.contains(name) {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
