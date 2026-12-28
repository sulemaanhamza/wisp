import SwiftUI

enum FontSize: String, CaseIterable {
    case small
    case medium
    case large
    case extraLarge

    var pointSize: CGFloat {
        switch self {
        case .small: return 17
        case .medium: return 20
        case .large: return 24
        case .extraLarge: return 28
        }
    }

    var next: FontSize {
        let all = FontSize.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }

    /// One step up or down for ⌘= / ⌘-, stopping at the ends rather
    /// than wrapping the way the footer button's cycle does.
    var larger: FontSize {
        let all = FontSize.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[min(idx + 1, all.count - 1)]
    }

    var smaller: FontSize {
        let all = FontSize.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[max(idx - 1, 0)]
    }
}

@MainActor
final class EditorModel: ObservableObject {
    @Published var text: String = "" {
        didSet {
            // Published only when the outline changes: every assignment
            // re-renders the header bar, and typing above a heading moves
            // its offset without changing what the bar shows.
            let parsed = text.extractHeadings()
            headingOffsets = parsed.map(\.lineStart)
            if !parsed.map({ [$0.name, String($0.level)] }).elementsEqual(headings.map({ [$0.name, String($0.level)] })) {
                headings = parsed
            }
            scheduleWordCount()
            // The matches were found in the text as it was. Found again
            // on the next step, or when typing pauses — not on every
            // keystroke, which would search the whole note each time.
            if showFind { findMatchesStale = true }
            guard didLoad, !isReloading else { return }
            scheduleSave()
        }
    }
    @Published private(set) var headings: [Heading] = []
    /// Where each of `headings` starts right now; kept current on every
    /// keystroke without republishing.
    private var headingOffsets: [Int] = []
    /// Trails typing slightly. It's a quiet footer figure, and counting
    /// words walks the whole note.
    @Published private(set) var wordCount: Int = 0
    /// A few words of confirmation in the footer — "Filed to Inbox" —
    /// that clear themselves.
    @Published private(set) var notice: String?
    @Published var focusToken: Int = 0
    @Published var scrollToken: Int = 0
    private(set) var scrollTarget: Int = 0
    @Published private(set) var placeholder: String = ""
    @Published var showHelp: Bool = false
    @Published var showHotKeyCapture: Bool = false
    @Published var showFirstRunHint: Bool = false
    /// Tips this user hasn't been shown, fixed for the session so the
    /// "New" tags don't vanish out from under them the moment the dot
    /// is marked seen.
    @Published private(set) var newTips: [Tip] = []
    /// Drives the dot on the `?`. Cleared as soon as they look.
    @Published private(set) var hasUnseenTips: Bool = false
    @Published var showTour: Bool = false
    /// Set to true when the user clicks "Later" on the update overlay.
    /// Reset to false on every panel-open so the overlay reappears on
    /// the next interaction if an update is still available.
    @Published var updateDismissed: Bool = false
    /// True when the last write to disk failed — ejected drive, lost
    /// permission, a sync folder that went away. Surfaced in the footer
    /// so the user is never told everything is fine while nothing is
    /// actually being saved.
    @Published private(set) var saveFailed: Bool = false
    /// True while the note can't be read — a drive not mounted yet, a
    /// file iCloud hasn't brought down, text in another encoding. Until
    /// it can, nothing is written: an empty editor saved over a note that
    /// merely hadn't loaded is how the whole note was lost.
    @Published private(set) var noteUnavailable: Bool = false

    // MARK: Find
    @Published var showFind: Bool = false
    @Published var findQuery: String = "" {
        didSet {
            // Only react while find is open. When the bar is torn down,
            // the text field resigns focus and writes its value back
            // through the binding; Swift's didSet fires even on an equal
            // write, which would otherwise re-highlight the just-cleared
            // match after closeFind().
            guard didLoad, showFind else { return }
            recomputeMatches(resetIndex: true)
        }
    }
    /// Number of matches for the current query (0 when none / empty).
    @Published private(set) var findMatchCount: Int = 0
    /// 1-based index of the current match for display ("3 / 12").
    /// 0 when there are no matches.
    @Published private(set) var findCurrentDisplayIndex: Int = 0
    /// Token + range driving the highlight in MinimalTextEditor — same
    /// pattern as scrollToken/scrollTarget. A zero-length range clears.
    @Published var findHighlightToken: Int = 0
    private(set) var findHighlightRange = NSRange(location: 0, length: 0)
    /// A clicked reminder's line, to scroll to and highlight once.
    @Published private(set) var reminderFlashToken: Int = 0
    private(set) var reminderFlashRange = NSRange(location: 0, length: 0)
    private var findMatches: [NSRange] = []
    private var findIndex = 0
    private var findMatchesStale = false
    /// Bumped when ⌘F is pressed with the bar already open: the field
    /// takes the keyboard back.
    @Published private(set) var findFocusToken: Int = 0
    @Published var hotKey: HotKey = .default {
        didSet {
            guard didLoad else { return }
            hotKey.saveToDefaults()
        }
    }

    /// AppDelegate replaces this with the real Carbon-registration
    /// attempt. Returns nil on success or a user-facing error message
    /// if registration was rejected (typically because the combo is
    /// already in use system-wide). Default is a no-op so this is
    /// always callable.
    var tryUpdateHotKey: @MainActor (HotKey) -> String? = { _ in nil }
    /// The editor showing the note, once there is one.
    weak var editor: NoteEditor?

    private static let placeholders = [
        "What's on your mind?",
        "Type your first thought…",
        "Write it down before it's gone.",
        "Capture it before you forget.",
        "Anything to remember?",
    ]
    @Published var fontSize: FontSize = .medium {
        didSet {
            guard didLoad else { return }
            UserDefaults.standard.set(fontSize.rawValue, forKey: "FontSize")
        }
    }
    @Published var fontFace: FontFace = .charter {
        didSet {
            guard didLoad else { return }
            UserDefaults.standard.set(fontFace.rawValue, forKey: "FontFace")
        }
    }
    /// Close the panel when the user clicks anywhere outside it. Off by
    /// default so nobody's habits change on update. Persisted.
    @Published var dismissOnOutsideClick: Bool = false {
        didSet {
            guard didLoad else { return }
            UserDefaults.standard.set(dismissOnOutsideClick, forKey: OutsideClickMonitor.enabledKey)
            onDismissPreferenceChange?()
        }
    }
    /// PanelController subscribes so it can start or stop the global
    /// monitor when the preference flips while the panel is open.
    var onDismissPreferenceChange: (@MainActor () -> Void)?

    /// Open the panel on whichever screen the pointer is on, rather
    /// than where it was left. Off by default. Persisted.
    @Published var opensOnPointerScreen: Bool = false {
        didSet {
            guard didLoad else { return }
            UserDefaults.standard.set(opensOnPointerScreen, forKey: "OpensOnPointerScreen")
        }
    }

    /// System Settings → Accessibility → Display → Reduce transparency.
    /// Overrides the Transparency menu while it's on.
    @Published private(set) var reduceTransparency =
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
        didSet { onChromeChange?() }
    }

    /// What's actually drawn: the user's choice, unless the system has
    /// asked for no transparency at all.
    var effectiveTransparency: Transparency {
        reduceTransparency ? .off : transparency
    }

    /// How much of the desktop shows through. Persisted.
    @Published var transparency: Transparency = .subtle {
        didSet {
            guard didLoad else { return }
            UserDefaults.standard.set(transparency.rawValue, forKey: "Transparency")
            onChromeChange?()
        }
    }
    /// User-facing choice: light, dark, or follow-system. Persisted.
    @Published var themePreference: ThemePreference = .system {
        didSet {
            guard didLoad else { return }
            UserDefaults.standard.set(themePreference.rawValue, forKey: "Theme")
            theme = themePreference.resolve()
        }
    }

    /// Resolved theme actually used for rendering. Driven by
    /// themePreference, or — when preference is .system — by the OS
    /// appearance via the KVO observer below.
    @Published private(set) var theme: Theme = .dark {
        didSet {
            onChromeChange?()
        }
    }

    /// PanelController subscribes to this so it can apply chrome changes
    /// (visualEffect material, tint color, panel appearance) when the
    /// theme or the transparency changes. SwiftUI handles its own
    /// re-render via @Published.
    var onChromeChange: (@MainActor () -> Void)?

    /// KVO observer that re-resolves the theme when the OS switches
    /// between Light and Dark while the user is on .system. Held strong
    /// so the observation stays alive for the model's lifetime.
    private var appearanceObservation: NSKeyValueObservation?
    private var accessibilityObserver: NSObjectProtocol?

    private var didLoad = false
    private var saveTask: Task<Void, Never>?
    private var wordCountTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    /// Set true while we're rewriting `text` from a disk reload — the
    /// `text.didSet` save trigger checks this so we don't immediately
    /// re-save the content we just loaded.
    private var isReloading = false
    /// mtime of the file the last time we successfully loaded from
    /// disk. Drives reloadFromDiskIfChanged so we only re-read when
    /// the file has actually moved on (e.g., another Mac wrote to it
    /// via iCloud sync).
    private var lastLoadedMTime: Date?
    /// Text last successfully written to disk. Two jobs: it is the
    /// "before" side of the snapshot big-shrink guard, and it tells us
    /// what the file holds, so a disk reload can never discard edits
    /// that haven't been saved yet.
    private var lastSavedText: String = ""
    /// Unique to this session: a previous crash's recovery file must
    /// never be replaced by a later session's draft.
    private let failedDraftURL = StorageLocation.defaultFolder
        .appendingPathComponent("FailedSave-\(UUID().uuidString).md")
    private var hasFailedDraft = false

    init() {
        if let saved = UserDefaults.standard.string(forKey: "Theme"),
           let pref = ThemePreference(rawValue: saved) {
            themePreference = pref
        }
        theme = themePreference.resolve()
        appearanceObservation = NSApplication.shared.observe(
            \.effectiveAppearance,
            options: [.new]
        ) { [weak self] _, _ in
            Task { @MainActor in self?.systemAppearanceMaybeChanged() }
        }
        if let saved = UserDefaults.standard.string(forKey: "FontSize"),
           let f = FontSize(rawValue: saved) {
            fontSize = f
        }
        if let saved = UserDefaults.standard.string(forKey: "FontFace"),
           let face = FontFace(rawValue: saved) {
            fontFace = face
        }
        if let saved = UserDefaults.standard.string(forKey: "Transparency"),
           let level = Transparency(rawValue: saved) {
            transparency = level
        }
        dismissOnOutsideClick = UserDefaults.standard.bool(forKey: OutsideClickMonitor.enabledKey)
        opensOnPointerScreen = UserDefaults.standard.bool(forKey: "OpensOnPointerScreen")
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            }
        }
        if let saved = HotKey.loadFromDefaults() {
            hotKey = saved
        }
        let hasSeenTour = UserDefaults.standard.bool(forKey: "HasSeenFirstRunTour")
        showFirstRunHint = !hasSeenTour
        if hasSeenTour {
            // Someone who updated into this. Anything they've not been
            // shown gets flagged on the `?`.
            newTips = Tips.unseen(
                since: UserDefaults.standard.string(forKey: Tips.seenKey)
            )
            hasUnseenTips = !newTips.isEmpty
        } else {
            // Fresh install: the tour covers the basics and the help
            // overlay is already current, so nothing here is "new".
            UserDefaults.standard.set(Tips.version, forKey: Tips.seenKey)
        }
        let url = StorageLocation.currentURL
        // What was typed in an earlier session while the note couldn't
        // be read, and so was never saved into it.
        let kept = (try? String(contentsOf: Self.unsavedURL, encoding: .utf8)) ?? ""
        switch Self.readNote(at: url) {
        case .loaded(let loaded):
            text = Self.merged(disk: loaded, typed: kept)
            lastSavedText = loaded
            lastLoadedMTime = Self.fileMTime(at: url)
            // A line ticked or deleted while Wisp wasn't running cancels
            // its reminder now, not on the next local edit.
            ReminderStore.shared.loaded(text)
        case .fresh:
            text = kept
        case .unavailable:
            // In a sync folder this usually means iCloud is still holding
            // the file in the cloud — ask for it now and pick it up on a
            // later panel open.
            text = kept
            noteUnavailable = true
            StorageLocation.startDownloadIfPlaceholder()
        }
        placeholder = Self.placeholders.randomElement() ?? Self.placeholders[0]
        wordCountTask?.cancel()
        wordCount = Self.countWords(text)
        didLoad = true
        if !kept.isEmpty, !noteUnavailable {
            // The note is readable now: the kept text goes into it.
            saveNow()
            if !saveFailed { Self.keepUnsaved("") }
        }
        // Preserve the loaded content as a session-start snapshot
        // (deduped) so each launch is a recoverable point.
        let loadedText = text
        Task.detached(priority: .background) {
            Snapshots.recordCheckpoint(text: loadedText)
        }
    }

    /// Called when the panel is dismissed — a natural "I'm done for
    /// now" boundary. Flushes the debounced save before checkpointing:
    /// without that, re-summoning inside the debounce window reloads
    /// the *previous* save off disk and the last keystrokes vanish.
    func saveAndCheckpoint() {
        saveNow()
        let snapshot = text
        Task.detached(priority: .background) {
            Snapshots.recordCheckpoint(text: snapshot)
        }
    }

    /// Whether a panel-open should pull the file back into the editor.
    /// Pure and public so the rule that once cost people their last
    /// keystrokes is pinned by tests.
    enum ReloadDecision: Equatable {
        /// The file hasn't moved on since we last read or wrote it.
        case skipNotNewer
        /// The file changed, but we're holding edits it doesn't have.
        case skipUnsavedEdits
        case reload
    }

    /// What reading the note at launch found.
    enum NoteRead: Equatable {
        case loaded(String)
        /// No note yet, in a folder that's there to hold one.
        case fresh
        /// There is, or may be, a note that can't be read right now.
        case unavailable
    }

    /// Tells "no note yet" from "a note we can't get at". Only the first
    /// may be treated as empty.
    nonisolated static func readNote(
        at url: URL, ownFolder: URL = StorageLocation.defaultFolder
    ) -> NoteRead {
        if let text = try? String(contentsOf: url, encoding: .utf8) { return .loaded(text) }
        let fm = FileManager.default
        let folder = url.deletingLastPathComponent()
        if fm.fileExists(atPath: url.path) { return .unavailable }
        if StorageLocation.hasUndownloadedScratchpad(in: folder) { return .unavailable }
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return .fresh
        }
        // A missing folder is a first launch if it's Wisp's own; any
        // other is a drive or a sync folder that isn't there yet.
        return folder.standardizedFileURL.path == ownFolder.standardizedFileURL.path ? .fresh : .unavailable
    }

    /// The note once it can be read again, with whatever was typed while
    /// it couldn't after it, on lines of its own.
    nonisolated static func merged(disk: String, typed: String) -> String {
        if typed.isEmpty { return disk }
        if disk.isEmpty { return typed }
        return disk + (disk.hasSuffix("\n") ? "" : "\n") + typed
    }

    /// Has the file been written by someone else since Wisp last read
    /// or wrote it?
    nonisolated static func diskMovedOn(fileMTime: Date?, lastLoadedMTime: Date?) -> Bool {
        guard let fileMTime else { return false }
        guard let lastLoadedMTime else { return true }
        return fileMTime > lastLoadedMTime
    }

    nonisolated static func decideReload(
        fileMTime: Date,
        lastLoadedMTime: Date?,
        text: String,
        lastSavedText: String
    ) -> ReloadDecision {
        if let last = lastLoadedMTime, fileMTime <= last { return .skipNotNewer }
        // saveNow() keeps lastSavedText in step with the file, so a
        // mismatch here means we hold work the file doesn't. Local
        // edits win: losing what someone just typed is worse than
        // missing a remote change we'll pick up on the next open.
        guard text == lastSavedText else { return .skipUnsavedEdits }
        return .reload
    }

    /// Re-read scratchpad.md from disk if its modification time has
    /// advanced since we last loaded it. Called on every panel-open so
    /// changes from another Mac (via iCloud Drive / Dropbox / etc.)
    /// show up the next time the user summons Wisp. Mid-session writes
    /// to the file from outside Wisp aren't observed (no file watcher
    /// — kept intentionally simple).
    func reloadFromDiskIfChanged() {
        let url = StorageLocation.currentURL
        if noteUnavailable {
            recoverNote(at: url)
            return
        }
        guard let mtime = Self.fileMTime(at: url) else {
            StorageLocation.startDownloadIfPlaceholder()
            return
        }
        switch Self.decideReload(
            fileMTime: mtime,
            lastLoadedMTime: lastLoadedMTime,
            text: text,
            lastSavedText: lastSavedText
        ) {
        case .skipNotNewer:
            return
        case .skipUnsavedEdits:
            // lastLoadedMTime stays put, so the save that follows still
            // sees the file moved on and keeps that version in history.
            return
        case .reload:
            break
        }
        guard let loaded = try? String(contentsOf: url, encoding: .utf8) else { return }
        if loaded != text {
            // What's about to leave the screen goes to history first. A
            // sync that delivers an emptied or cut-short file is the case
            // this is for; an ordinary one costs a deduplicated copy.
            do {
                try Snapshots.preserveBeforeReload(text: text)
            } catch {
                showNotice("Couldn't keep a copy in History")
                return
            }
            isReloading = true
            text = loaded
            isReloading = false
        }
        lastSavedText = loaded
        lastLoadedMTime = mtime
        // A line deleted on another Mac cancels its reminder here; a
        // reminder line written there is never set here.
        ReminderStore.shared.loaded(loaded)
    }

    /// The note couldn't be read at launch; try again. When it can, it
    /// comes back whole, followed by anything typed in the meantime.
    private func recoverNote(at url: URL) {
        switch Self.readNote(at: url) {
        case .unavailable:
            StorageLocation.startDownloadIfPlaceholder()
        case .fresh:
            noteUnavailable = false
            saveNow()
        case .loaded(let disk):
            let combined = Self.merged(disk: disk, typed: text)
            isReloading = true
            text = combined
            isReloading = false
            lastSavedText = disk
            lastLoadedMTime = Self.fileMTime(at: url)
            noteUnavailable = false
            // With what was typed: a reminder set meanwhile has its line
            // in the note now, and stays set.
            ReminderStore.shared.loaded(combined)
            saveNow()
        }
        if !noteUnavailable, !saveFailed { Self.keepUnsaved("") }
    }

    /// Where text typed while the note can't be read is kept, so that
    /// quitting — or a crash — before the note comes back doesn't lose
    /// it. Always in Wisp's own folder: the chosen one may be the thing
    /// that's missing.
    nonisolated static var unsavedURL: URL {
        StorageLocation.defaultFolder.appendingPathComponent("Unsaved.md")
    }

    nonisolated private static func keepUnsaved(_ text: String) {
        let fm = FileManager.default
        if text.isEmpty {
            try? fm.removeItem(at: unsavedURL)
        } else {
            try? fm.createDirectory(at: StorageLocation.defaultFolder, withIntermediateDirectories: true)
            try? text.write(to: unsavedURL, atomically: true, encoding: .utf8)
        }
    }

    /// Replace the in-memory text with a freshly chosen content (e.g.,
    /// after switching to a folder that already contained a synced
    /// scratchpad). Suppresses the auto-save that would otherwise fire
    /// from `text.didSet`, so we don't bounce-write what we just read.
    func adoptLoadedText(_ newText: String) {
        // "Use Existing" sets this note aside for a synced one — moved to
        // a backup, not deleted — so its reminders keep firing, as when
        // filed to the Inbox. Lines the synced note shares stay set.
        if newText != text { ReminderStore.shared.archive(noteText: text, keeping: newText) }
        isReloading = true
        text = newText
        isReloading = false
        lastSavedText = newText
        lastLoadedMTime = Self.fileMTime(at: StorageLocation.currentURL)
        noteUnavailable = false
        // The folder switch took what was typed with it.
        Self.keepUnsaved("")
        clearFailedDraft()
        ReminderStore.shared.loaded(newText)
    }

    nonisolated private static func fileMTime(at url: URL) -> Date? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attrs?[.modificationDate] as? Date
    }

    func requestFocus() {
        focusToken &+= 1
    }

    func cycleFontSize() {
        fontSize = fontSize.next
        requestFocus()
    }

    func makeTextLarger() { fontSize = fontSize.larger }
    func makeTextSmaller() { fontSize = fontSize.smaller }
    func resetTextSize() { fontSize = .medium }

    func cycleTheme() {
        themePreference = themePreference.next
        requestFocus()
    }

    /// File the note into the Inbox and start with a clean pad. Returns
    /// false when there was nothing worth filing.
    @discardableResult
    func archiveToInbox() -> Bool {
        let current = text
        guard !noteUnavailable, Inbox.isWorthArchiving(current) else { return false }
        do {
            try Inbox.archive(text: current)
        } catch {
            saveFailed = true
            return false
        }
        // The archived copy also goes to history, so an accidental
        // archive is recoverable from the same place as everything else.
        Snapshots.recordCheckpoint(text: current)
        // Reminders filed with the note keep firing — including one on
        // the line being written, so finish that first.
        editor?.finishEditing()
        ReminderStore.shared.archive(noteText: text)
        text = ""
        saveNow()
        requestFocus()
        showNotice("Filed to Inbox")
        return true
    }

    func showNotice(_ message: String) {
        noticeTask?.cancel()
        notice = message
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    nonisolated static func countWords(_ text: String) -> Int {
        var count = 0
        text.enumerateSubstrings(in: text.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in
            count += 1
        }
        return count
    }

    private func scheduleWordCount() {
        wordCountTask?.cancel()
        wordCountTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self else { return }
            self.wordCount = Self.countWords(self.text)
            // Typing has paused: the find bar's count catches up too.
            if self.showFind { self.refreshStaleMatches() }
        }
    }

    private func systemAppearanceMaybeChanged() {
        guard themePreference == .system else { return }
        let resolved = themePreference.resolve()
        if resolved != theme { theme = resolved }
    }

    /// The notification's Done button: tick the reminder's line off.
    /// Through the editor when there is one, so it's one undoable edit
    /// and the caret stays put; otherwise straight into the note. Saved
    /// at once — Wisp may be in the background, and nothing else will
    /// prompt a save soon.
    func markReminderDone(id: String) {
        // The panel may have been closed for hours: pick up anything
        // another Mac or editor wrote since, or saving would undo it.
        reloadFromDiskIfChanged()
        guard let reminder = ReminderStore.shared.reminder(id: id),
              let range = ReminderStore.shared.locate(reminder, in: text) else { return }
        let ticked = Reminders.ticked(reminder.line)
        if editor?.replaceLine(range, reading: reminder.line, with: ticked) != true {
            text = (text as NSString).replacingCharacters(in: range, with: ticked)
        }
        saveNow()
    }

    /// Scroll to a clicked reminder's line and highlight it once. A
    /// line filed to the Inbox with its note gets a word in the footer;
    /// a deleted one, nothing.
    func showReminder(id: String) {
        guard let reminder = ReminderStore.shared.reminder(id: id) else { return }
        guard let range = ReminderStore.shared.locate(reminder, in: text) else {
            // Wisp opened and nothing moved: say where the line went.
            if reminder.archived { showNotice("That note is in the Inbox") }
            return
        }
        reminderFlashRange = range
        reminderFlashToken &+= 1
    }

    func jumpTo(_ heading: Heading) {
        guard let index = headings.firstIndex(of: heading), index < headingOffsets.count else { return }
        scrollTarget = headingOffsets[index]
        scrollToken &+= 1
    }

    // MARK: Find

    func openFind() {
        if showFind {
            findFocusToken &+= 1
            refreshStaleMatches()
            return
        }
        showFind = true
        recomputeMatches(resetIndex: true)
    }

    /// The note changed under the matches: find them again, staying on
    /// the match the highlight was on, or the next one after it.
    private func refreshStaleMatches() {
        guard findMatchesStale else { return }
        findMatchesStale = false
        let was = findIndex < findMatches.count ? findMatches[findIndex].location : 0
        findMatches = TextSearch.matches(in: text, query: findQuery)
        findMatchCount = findMatches.count
        findIndex = Self.matchIndex(atOrAfter: was, in: findMatches)
        findCurrentDisplayIndex = findMatches.isEmpty ? 0 : findIndex + 1
    }

    /// Pure: the first match starting at or after `location`, wrapping
    /// to the first when there's none.
    nonisolated static func matchIndex(atOrAfter location: Int, in matches: [NSRange]) -> Int {
        matches.firstIndex { $0.location >= location } ?? 0
    }

    func closeFind() {
        showFind = false
        clearFindHighlight()
        requestFocus()
    }

    func findNext() {
        // After an edit the index already points at the next match on.
        let wasStale = findMatchesStale
        refreshStaleMatches()
        guard !findMatches.isEmpty else { return }
        if !wasStale { findIndex = (findIndex + 1) % findMatches.count }
        navigateToCurrentMatch()
    }

    func findPrevious() {
        refreshStaleMatches()
        guard !findMatches.isEmpty else { return }
        findIndex = (findIndex - 1 + findMatches.count) % findMatches.count
        navigateToCurrentMatch()
    }

    private func recomputeMatches(resetIndex: Bool) {
        findMatchesStale = false
        findMatches = TextSearch.matches(in: text, query: findQuery)
        findMatchCount = findMatches.count
        if resetIndex { findIndex = 0 }
        if findIndex >= findMatches.count { findIndex = max(0, findMatches.count - 1) }
        if findMatches.isEmpty {
            findCurrentDisplayIndex = 0
            clearFindHighlight()
        } else {
            navigateToCurrentMatch()
        }
    }

    private func navigateToCurrentMatch() {
        guard findIndex < findMatches.count else { return }
        findCurrentDisplayIndex = findIndex + 1
        findHighlightRange = findMatches[findIndex]
        findHighlightToken &+= 1
    }

    private func clearFindHighlight() {
        findHighlightRange = NSRange(location: 0, length: 0)
        findHighlightToken &+= 1
    }

    func refreshPlaceholder() {
        placeholder = Self.placeholders.randomElement() ?? Self.placeholders[0]
    }

    /// Opening the help is what marks tips seen — that's the moment
    /// they're in front of the user. `newTips` is deliberately left
    /// alone so the group stays on screen for this session.
    func openHelp() {
        showHelp = true
        guard hasUnseenTips else { return }
        hasUnseenTips = false
        UserDefaults.standard.set(Tips.version, forKey: Tips.seenKey)
    }

    func closeHelp() {
        showHelp = false
    }

    func openTour() {
        showTour = true
    }

    func dismissTour() {
        showTour = false
        showFirstRunHint = false
        UserDefaults.standard.set(true, forKey: "HasSeenFirstRunTour")
    }

    /// Force a synchronous flush — call from applicationWillTerminate so an
    /// in-flight debounced save isn't lost when the user quits.
    func flushSave() {
        saveNow()
        Snapshots.recordCheckpoint(text: text)
    }

    /// The one place that writes the scratchpad. Cancels any pending
    /// debounced save, preserves the old version if this write would
    /// collapse it, and — crucially — records the resulting mtime.
    /// Skipping that last step is what made our own writes look like
    /// somebody else's to reloadFromDiskIfChanged.
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        guard didLoad else { return }
        if noteUnavailable {
            // Try the note again on every save, not only when the panel
            // regains focus; until it reads, keep what's typed aside.
            recoverNote(at: StorageLocation.currentURL)
            if noteUnavailable { Self.keepUnsaved(text) }
            return
        }
        let newText = text
        guard newText != lastSavedText || saveFailed else { return }
        let url = StorageLocation.currentURL
        let diskMovedOn = Self.diskMovedOn(
            fileMTime: Self.fileMTime(at: url), lastLoadedMTime: lastLoadedMTime
        )
        do {
            let keptOther = try Snapshots.saveProtectingHistory(
                old: lastSavedText, new: newText, diskMovedOn: diskMovedOn, at: url
            ) {
                try Self.write(newText)
            }
            if keptOther { showNotice("Other changes kept in History") }
            lastSavedText = newText
            lastLoadedMTime = Self.fileMTime(at: StorageLocation.currentURL)
            saveFailed = false
            clearFailedDraft()
        } catch {
            // Keep lastSavedText untouched: the text stays "unsaved",
            // so the next change retries and a reload can't overwrite
            // it with the stale copy on disk.
            saveFailed = true
            if error is Snapshots.ProtectionError {
                showNotice("Couldn't keep a copy in History")
            }
            // A local copy may still succeed when History itself or a
            // chosen storage folder is unavailable. Don't claim that it
            // exists if saving the draft failed too.
            if (try? Snapshots.keepFailedDraft(text: newText, at: failedDraftURL)) != nil {
                hasFailedDraft = true
            }
        }
        // Even if the write failed: a reminder whose line was deleted,
        // ticked or changed is cancelled; one that comes back soon after
        // is revived.
        ReminderStore.shared.reconcile(noteText: newText)
    }

    private func clearFailedDraft() {
        guard hasFailedDraft else { return }
        // Only our own session's file is ours to remove.
        if (try? FileManager.default.removeItem(at: failedDraftURL)) != nil {
            hasFailedDraft = false
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    nonisolated private static func write(_ text: String) throws {
        let url = StorageLocation.currentURL
        // Only Wisp's own folder is made on demand. A chosen folder that
        // has gone is a drive ejected or a sync folder signed out of;
        // recreating it would quietly save to a place nothing syncs.
        if !StorageLocation.isCustom {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}

struct EditorView: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var updater: Updater

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                HeaderBar(headings: model.headings) { heading in
                    model.jumpTo(heading)
                }
                ZStack(alignment: .topLeading) {
                    MinimalTextEditor(
                        text: $model.text,
                        focusToken: model.focusToken,
                        scrollToken: model.scrollToken,
                        scrollTarget: model.scrollTarget,
                        findHighlightToken: model.findHighlightToken,
                        findHighlightRange: model.findHighlightRange,
                        reminderFlashToken: model.reminderFlashToken,
                        reminderFlashRange: model.reminderFlashRange,
                        fontSize: model.fontSize,
                        fontFace: model.fontFace,
                        theme: model.theme,
                        transparency: model.effectiveTransparency,
                        connect: { model.editor = $0 }
                    )
                    .padding(.horizontal, 24)
                    .padding(.top, model.headings.isEmpty ? 24 : 4)
                    .padding(.bottom, 8)
                    if model.text.isEmpty {
                        // Laid out to land exactly where the caret is: in
                        // the same centred column as the text, and pushed
                        // down by the extra leading the text view puts
                        // above its first line.
                        Text(model.placeholder)
                            .font(Font(editorFont as CTFont))
                            .foregroundStyle(.tertiary)
                            .allowsHitTesting(false)
                            .padding(.top, firstLineLead)
                            .frame(maxWidth: model.fontSize.pointSize * 34, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .top)
                            .padding(.horizontal, 24)
                            .padding(.top, model.headings.isEmpty ? 24 : 4)
                    }
                }
                BottomBar(
                    wordCount: model.wordCount,
                    notice: model.notice,
                    saveFailed: model.saveFailed,
                    noteUnavailable: model.noteUnavailable,
                    fontSize: model.fontSize,
                    onCycleFontSize: { model.cycleFontSize() },
                    themePreference: model.themePreference,
                    onCycleTheme: { model.cycleTheme() },
                    updateState: updater.state,
                    onUpdateClick: { updater.handleClick() },
                    hasUnseenTips: model.hasUnseenTips,
                    onHelpClick: {
                        withAnimation(overlayAnimation) {
                            if model.showHelp {
                                model.closeHelp()
                            } else {
                                model.openHelp()
                            }
                        }
                    }
                )
            }
            // Under the shortcuts sheet the note is gone, not dimmed: at
            // a few percent it was a ghost behind every row.
            .opacity(model.showHelp ? 0 : 1)
            if model.showFirstRunHint && !model.showTour {
                FirstRunDot {
                    withAnimation(overlayAnimation) {
                        model.openTour()
                    }
                }
                .padding(.top, 14)
                .padding(.trailing, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .transition(.opacity)
            }
            if model.showTour {
                TourOverlay(theme: model.theme, hotKey: model.hotKey.displayString) {
                    withAnimation(overlayAnimation) {
                        model.dismissTour()
                    }
                }
                .transition(overlayTransition)
            }
            if model.showHelp {
                HelpOverlay(theme: model.theme, hotKey: model.hotKey.displayString, newTips: model.newTips) {
                    withAnimation(overlayAnimation) {
                        model.closeHelp()
                    }
                }
                .transition(overlayTransition)
            }
            if model.showHotKeyCapture {
                HotKeyCaptureOverlay(
                    theme: model.theme,
                    onTryRegister: { hk in model.tryUpdateHotKey(hk) },
                    onSuccess: {
                        withAnimation(overlayAnimation) {
                            model.showHotKeyCapture = false
                        }
                    },
                    onCancel: {
                        withAnimation(overlayAnimation) {
                            model.showHotKeyCapture = false
                        }
                    }
                )
                .transition(overlayTransition)
            }
            if shouldShowUpdateOverlay {
                UpdateAvailableOverlay(
                    theme: model.theme,
                    state: updater.state,
                    highlights: updater.highlights,
                    onUpdate: { updater.startUpdateAndRestart() },
                    onLater: {
                        updater.cancelAutoApply()
                        updater.dismissCard()
                        withAnimation(overlayAnimation) {
                            model.updateDismissed = true
                        }
                    },
                    onTypePast: {
                        // Typing over a download that was asked for hides
                        // the card and nothing else: the restart still
                        // happens. Otherwise it's the same as "Later".
                        if case .downloading = updater.state {
                            model.updateDismissed = true
                        } else {
                            updater.cancelAutoApply()
                            updater.dismissCard()
                            model.updateDismissed = true
                        }
                    }
                )
                .transition(overlayTransition)
            }
            if model.showFind {
                FindBar(
                    theme: model.theme,
                    query: $model.findQuery,
                    matchCount: model.findMatchCount,
                    currentIndex: model.findCurrentDisplayIndex,
                    focusToken: model.findFocusToken,
                    onNext: { model.findNext() },
                    onPrev: { model.findPrevious() },
                    onClose: {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            model.closeFind()
                        }
                    }
                )
                .padding(.top, 12)
                .padding(.trailing, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        // ⌘/ changes this from the menu, outside any animation of ours.
        .animation(overlayAnimation, value: model.showHelp)
        .overlay {
            // A true hairline — one device pixel — rather than a 1pt
            // stroke that draws two on Retina.
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(borderColor, lineWidth: 1 / max(displayScale, 1))
                .allowsHitTesting(false)
        }
    }

    private var editorFont: NSFont {
        MinimalTextEditor.makeFont(face: model.fontFace, size: model.fontSize.pointSize)
    }

    /// The text view sets its lines at `lineHeightMultiple`, and the
    /// extra height goes above each line's glyphs — the first line
    /// included.
    private var firstLineLead: CGFloat {
        let natural = NSLayoutManager().defaultLineHeight(for: editorFont)
        return (natural * (MarkdownStyler.lineHeightMultiple - 1)).rounded()
    }

    private var overlayAnimation: Animation {
        .spring(response: 0.3, dampingFraction: 0.9)
    }

    /// Overlays settle in with a slight scale, or simply fade when the
    /// system asks for reduced motion.
    private var overlayTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98))
    }

    /// Show the update card when there's something installable, or a
    /// download under way, that this user hasn't yet answered "Later"
    /// to — once a version, after which the footer carries it. Yields
    /// to help/tour/hotkey-capture so those keep their full attention.
    private var shouldShowUpdateOverlay: Bool {
        guard !model.updateDismissed else { return false }
        guard !model.showHelp, !model.showTour, !model.showHotKeyCapture else { return false }
        return Updater.showsCard(for: updater.state, dismissedVersion: updater.dismissedVersion)
    }

    /// The dark panel needs an edge too: without one it dissolves into
    /// a dark desktop.
    private var borderColor: Color {
        let boost = contrast == .increased ? 2.0 : 1.0
        switch model.theme {
        case .light: return Color.black.opacity(0.12 * boost)
        case .dark: return Color.white.opacity(0.12 * boost)
        }
    }
}
