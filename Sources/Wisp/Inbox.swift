import Foundation
import AppKit
import Darwin

/// "Drop the thought and move on." Files the current note into an
/// `Inbox/` folder under a timestamped name and leaves the scratchpad
/// empty for the next one.
///
/// The folder sits beside scratchpad.md in whatever folder the user
/// chose, so archived notes sync with everything else and any other
/// notes app can pick them up — which is the whole point of the
/// request. Plain markdown, one file per thought, no index.
enum Inbox {
    static let folderName = "Inbox"
    static let suffix = ".md"

    static var folder: URL {
        StorageLocation.currentFolder.appendingPathComponent(folderName)
    }

    /// Sortable, wall-clock filename: `2026-08-30-142200.md`. Same
    /// shape as the history snapshots, so the two folders read alike.
    static func filename(at date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return "\(f.string(from: date))\(suffix)"
    }

    /// Pure: is there anything worth filing? Whitespace-only notes
    /// aren't thoughts.
    static func isWorthArchiving(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Write `text` to a new file in the Inbox. Returns where it went.
    @discardableResult
    static func archive(text: String, at date: Date = Date()) throws -> URL {
        try archive(text: text, at: date, in: folder)
    }

    static func archive(text: String, at date: Date, in folder: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        // Stage a complete file in the same filesystem as its destination.
        // A private, exclusively created directory keeps incomplete writes
        // out of the visible archive namespace (and cleanup ours alone).
        let staging = folder.appendingPathComponent(".wisp-inbox-\(UUID().uuidString)")
        if mkdir(staging.path, 0o700) != 0 {
            let code = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: staging.path])
        }
        defer { try? fm.removeItem(at: staging) }
        let temporary = staging.appendingPathComponent("note.tmp")
        try text.write(to: temporary, atomically: false, encoding: .utf8)

        let base = filename(at: date)
        let stem = String(base.dropLast(suffix.count))
        var n = 0
        // A check followed by an atomic *replacing* write is still a race.
        // Let the filesystem reserve the name and publish the complete file
        // in one operation. Retry only a collision, including one created by
        // another process. A volume without exclusive renames must fail
        // rather than fall back to overwriting someone else's note.
        while true {
            let name = n == 0 ? base : "\(stem)-\(n)\(suffix)"
            let destination = folder.appendingPathComponent(name)
            if renamex_np(temporary.path, destination.path, UInt32(RENAME_EXCL)) == 0 {
                return destination
            }
            let code = errno
            // An occupied directory may be reported by the volume as a type
            // mismatch instead of EEXIST. Neither case has changed the files.
            guard code == EEXIST || code == EISDIR || code == ENOTEMPTY else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: destination.path])
            }
            n += 1
        }
    }

    static func revealInFinder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
}
