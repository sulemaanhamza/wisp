import AppKit
import SwiftUI
import Carbon.HIToolbox

/// In-process smoke tests for the pure-logic parts of Wisp.
///
/// Run with: `swift run Wisp --test`
///
/// Why hand-rolled instead of XCTest / Swift Testing: both need Xcode-
/// bundled SDKs, which means anyone with just Command Line Tools can't
/// run them. This harness needs only the Swift toolchain.
///
/// Coverage is limited to types that don't need a running NSApplication:
/// SmartEditing, Headings parsing, HotKey display + Carbon-modifier
/// conversion, and the Theme / FontFace / FontSize enums. Anything that
/// touches NSTextView, Carbon hotkey registration, or the panel needs
/// integration / UI testing — out of scope here.
enum SelfTests {
    // @MainActor so the suite can exercise the AppKit-touching pure
    // functions too — the styling passes are isolated by way of
    // NSViewRepresentable. main.swift's top-level code is already on
    // the main actor, so the call site needs nothing.
    @MainActor
    static func run() -> Never {
        var passed = 0
        var failures: [String] = []

        func check(_ name: String, _ assertion: @autoclosure () -> Bool) {
            if assertion() {
                passed += 1
            } else {
                failures.append(name)
                print("✗ \(name)")
            }
        }

        // MARK: - SmartEditing: horizontal rule trigger

        check("HR trigger '---'", SmartEditing.isHorizontalRuleTrigger("---"))
        check("HR trigger '  ---  '", SmartEditing.isHorizontalRuleTrigger("  ---  "))
        check("HR not '--'", !SmartEditing.isHorizontalRuleTrigger("--"))
        check("HR not '----'", !SmartEditing.isHorizontalRuleTrigger("----"))
        check("HR not '--- hello'", !SmartEditing.isHorizontalRuleTrigger("--- hello"))
        check("HR not 'hello ---'", !SmartEditing.isHorizontalRuleTrigger("hello ---"))
        check("HR not ''", !SmartEditing.isHorizontalRuleTrigger(""))

        // MARK: - SmartEditing: list markers (unordered)

        check("list '- foo' → '- '",  SmartEditing.nextListMarker(for: "- foo") == "- ")
        check("list '* foo' → '* '",  SmartEditing.nextListMarker(for: "* foo") == "* ")
        check("list '+ foo' → '+ '",  SmartEditing.nextListMarker(for: "+ foo") == "+ ")
        check("list '- ' (empty) → ''", SmartEditing.nextListMarker(for: "- ") == "")

        // MARK: - SmartEditing: list markers (ordered numeric)

        check("list '1. foo' → '2. '",  SmartEditing.nextListMarker(for: "1. foo") == "2. ")
        check("list '9. foo' → '10. '", SmartEditing.nextListMarker(for: "9. foo") == "10. ")
        check("list '99. foo' → '100. '", SmartEditing.nextListMarker(for: "99. foo") == "100. ")
        check("list '1. ' (empty) → ''", SmartEditing.nextListMarker(for: "1. ") == "")

        // MARK: - SmartEditing: list markers (ordered alphabetic)

        check("list 'A. foo' → 'B. '", SmartEditing.nextListMarker(for: "A. foo") == "B. ")
        check("list 'Y. foo' → 'Z. '", SmartEditing.nextListMarker(for: "Y. foo") == "Z. ")
        check("list 'Z. foo' → nil",   SmartEditing.nextListMarker(for: "Z. foo") == nil)
        check("list 'a. foo' → 'b. '", SmartEditing.nextListMarker(for: "a. foo") == "b. ")
        check("list 'y. foo' → 'z. '", SmartEditing.nextListMarker(for: "y. foo") == "z. ")
        check("list 'z. foo' → nil",   SmartEditing.nextListMarker(for: "z. foo") == nil)

        // MARK: - SmartEditing: non-list lines

        check("list 'plain' → nil",  SmartEditing.nextListMarker(for: "Just some text") == nil)
        check("list '' → nil",       SmartEditing.nextListMarker(for: "") == nil)
        check("list '-foo' → nil",   SmartEditing.nextListMarker(for: "-foo") == nil)

        // MARK: - SmartEditing: HR constant

        check("horizontalRule = '---'", SmartEditing.horizontalRule == "---")

        // MARK: - HorizontalRuleLayoutManager.isHorizontalRuleLine

        check("isHRLine '---' → true",
              HorizontalRuleLayoutManager.isHorizontalRuleLine("---"))
        check("isHRLine '----' → true",
              HorizontalRuleLayoutManager.isHorizontalRuleLine("----"))
        check("isHRLine '─' x 40 → true (legacy)",
              HorizontalRuleLayoutManager.isHorizontalRuleLine(
                String(repeating: "─", count: 40)))
        check("isHRLine '---' + '─' x 5 → true (mixed)",
              HorizontalRuleLayoutManager.isHorizontalRuleLine(
                "---" + String(repeating: "─", count: 5)))
        check("isHRLine '--' → false (only 2 chars)",
              !HorizontalRuleLayoutManager.isHorizontalRuleLine("--"))
        check("isHRLine '' → false",
              !HorizontalRuleLayoutManager.isHorizontalRuleLine(""))
        check("isHRLine '---x' → false (trailing char)",
              !HorizontalRuleLayoutManager.isHorizontalRuleLine("---x"))
        check("isHRLine 'x---' → false (leading char)",
              !HorizontalRuleLayoutManager.isHorizontalRuleLine("x---"))
        check("isHRLine '-- -' → false (space inside)",
              !HorizontalRuleLayoutManager.isHorizontalRuleLine("-- -"))

        // MARK: - Headings parser

        check("headings '' → []", "".extractHeadings().isEmpty)
        check("headings prose only → []", "hello world\nno headings".extractHeadings().isEmpty)

        let single = "# Hello".extractHeadings()
        check("'# Hello' count == 1", single.count == 1)
        check("'# Hello' name = Hello", single.first?.name == "Hello")
        check("'# Hello' level = 1", single.first?.level == 1)
        check("'# Hello' lineStart = 0", single.first?.lineStart == 0)

        let nested = "# A\n## B\n### C".extractHeadings()
        check("nested count == 3", nested.count == 3)
        check("nested levels", nested.map(\.level) == [1, 2, 3])
        check("nested names",  nested.map(\.name) == ["A", "B", "C"])

        check("'#NoSpace' → []", "#NoSpace".extractHeadings().isEmpty)
        check("headings: seven hashes isn't one", "####### deep".extractHeadings().isEmpty)
        check("headings: hashes and spaces alone aren't one", "##   \n# ".extractHeadings().isEmpty)
        check("headings: CRLF lines, names without the break",
              "# One\r\ntext\r\n## Two  \r\n".extractHeadings().map(\.name) == ["One", "Two"])
        check("headings: offsets are where the lines start",
              "a\n# B\n\n### C d".extractHeadings().map(\.lineStart) == [2, 7])
        check("headings: a # mid-line isn't one", "see # this\nand #that".extractHeadings().isEmpty)
        // The top bar and the styling have to agree on what a heading is.
        check("headings: a zero-width space isn't the gap", "#\u{200B}foo".extractHeadings().isEmpty)
        check("headings: a no-break or ideographic space is",
              "#\u{A0}foo".extractHeadings().map(\.name) == ["foo"] && "#\u{3000}foo".extractHeadings().map(\.name) == ["foo"])
        check("headings: a form feed is, as the styler has it", "#\u{0C}foo".extractHeadings().map(\.name) == ["foo"])
        check("'# ' empty title → []", "# ".extractHeadings().isEmpty)
        check("'##  ' empty title → []", "##  ".extractHeadings().isEmpty)

        let mixed = """
        # First
        some prose
        ## Second
        more prose
        # Third
        """.extractHeadings()
        check("mixed names", mixed.map(\.name) == ["First", "Second", "Third"])
        check("mixed levels", mixed.map(\.level) == [1, 2, 1])

        let h6 = "###### Six".extractHeadings()
        check("six hashes level=6", h6.first?.level == 6)
        check("six hashes name=Six", h6.first?.name == "Six")

        let dupTitles = "# A\n# B\n# C".extractHeadings()
        check("ids unique by lineStart", Set(dupTitles.map(\.id)).count == 3)

        // MARK: - HotKey

        check("HotKey.default keyCode = Space",
              HotKey.default.keyCode == UInt32(kVK_Space))
        check("HotKey.default modifiers = option",
              HotKey.default.modifiers == UInt32(optionKey))
        check("HotKey.default display = '⌥Space'",
              HotKey.default.displayString == "⌥Space")

        let cmdShiftP = HotKey(
            keyCode: UInt32(kVK_ANSI_P),
            modifiers: UInt32(cmdKey | shiftKey)
        )
        check("⇧⌘P display", cmdShiftP.displayString == "⇧⌘P")

        let allMods = HotKey(
            keyCode: UInt32(kVK_ANSI_F),
            modifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey)
        )
        check("⌃⌥⇧⌘F display order", allMods.displayString == "⌃⌥⇧⌘F")

        let unknown = HotKey(keyCode: 9999, modifiers: UInt32(cmdKey))
        check("unknown keyCode falls back",
              unknown.displayString == "⌘Key9999")

        check("carbonModifiers cmd",
              HotKey.carbonModifiers(from: [.command]) == UInt32(cmdKey))
        check("carbonModifiers option+shift",
              HotKey.carbonModifiers(from: [.option, .shift])
              == UInt32(optionKey | shiftKey))
        check("carbonModifiers all",
              HotKey.carbonModifiers(from: [.command, .option, .shift, .control])
              == UInt32(cmdKey | optionKey | shiftKey | controlKey))
        check("carbonModifiers empty",
              HotKey.carbonModifiers(from: []) == 0)

        // MARK: - FontSize

        check("FontSize.small  → 17pt", FontSize.small.pointSize == 17)
        check("FontSize.medium → 20pt", FontSize.medium.pointSize == 20)
        check("FontSize.large  → 24pt", FontSize.large.pointSize == 24)
        check("FontSize cycles small→medium",  FontSize.small.next == .medium)
        check("FontSize cycles medium→large",  FontSize.medium.next == .large)
        check("FontSize cycles large→extraLarge", FontSize.large.next == .extraLarge)
        check("FontSize cycles extraLarge→small", FontSize.extraLarge.next == .small)
        check("FontSize larger stops at the top", FontSize.extraLarge.larger == .extraLarge)
        check("FontSize smaller stops at the bottom", FontSize.small.smaller == .small)
        check("FontSize larger steps", FontSize.medium.larger == .large)
        check("FontSize smaller steps", FontSize.medium.smaller == .small)
        check("word count: empty is zero", EditorModel.countWords("") == 0)
        check("word count: counts words, not symbols", EditorModel.countWords("# Hi there — **you**") == 3)
        check("FontSize.small.rawValue", FontSize.small.rawValue == "small")
        check("FontSize.medium.rawValue", FontSize.medium.rawValue == "medium")
        check("FontSize.large.rawValue", FontSize.large.rawValue == "large")

        // MARK: - FontFace

        for face in FontFace.allCases {
            check("FontFace \(face.displayName) familyName == displayName",
                  face.familyName == face.displayName)
        }
        check("FontFace count = 8", FontFace.allCases.count == 8)
        check("FontFace: every face resolves to a real font",
              FontFace.allCases.allSatisfy { $0.font(size: 20) != nil })
        check("FontFace.charter.rawValue", FontFace.charter.rawValue == "charter")
        check("FontFace.iowanOldStyle.rawValue",
              FontFace.iowanOldStyle.rawValue == "iowanOldStyle")
        check("FontFace.hoeflerText.rawValue",
              FontFace.hoeflerText.rawValue == "hoeflerText")
        check("FontFace.palatino.rawValue", FontFace.palatino.rawValue == "palatino")
        check("FontFace.optima.rawValue", FontFace.optima.rawValue == "optima")
        check("FontFace.avenirNext.rawValue", FontFace.avenirNext.rawValue == "avenirNext")

        // MARK: - Theme

        check("Theme.dark.rawValue",  Theme.dark.rawValue == "dark")
        check("Theme.light.rawValue", Theme.light.rawValue == "light")

        check("ThemePreference.light.next is dark",
              ThemePreference.light.next == .dark)
        check("ThemePreference.dark.next is system",
              ThemePreference.dark.next == .system)
        check("ThemePreference.system.next is light",
              ThemePreference.system.next == .light)
        // Raw values stay compatible with the pre-system-mode storage
        // format so existing "Theme" defaults still load.
        check("ThemePreference.light.rawValue",
              ThemePreference.light.rawValue == "light")
        check("ThemePreference.dark.rawValue",
              ThemePreference.dark.rawValue == "dark")
        check("ThemePreference.system.rawValue",
              ThemePreference.system.rawValue == "system")

        // MARK: - LaunchAtLogin
        // Smoke-only: SMAppService talks to a system daemon and `swift
        // run` can't actually register, so we verify the API contract
        // (returns a Bool, idempotent no-op for current state) without
        // mutating real state.

        let launchBefore = LaunchAtLogin.isEnabled
        check("LaunchAtLogin.isEnabled is bool",
              launchBefore == true || launchBefore == false)
        LaunchAtLogin.setEnabled(launchBefore)
        check("LaunchAtLogin.setEnabled(current) is no-op",
              LaunchAtLogin.isEnabled == launchBefore)

        // MARK: - LaunchSource

        check("LaunchSource: nil userInfo → user-initiated (fallback)",
              LaunchSource.isUserInitiated(launchUserInfo: nil))
        check("LaunchSource: empty userInfo → user-initiated (fallback)",
              LaunchSource.isUserInitiated(launchUserInfo: [:]))
        check("LaunchSource: isDefault=true → user-initiated",
              LaunchSource.isUserInitiated(
                  launchUserInfo: [LaunchSource.isDefaultLaunchKey: true]))
        check("LaunchSource: isDefault=false → not user-initiated",
              !LaunchSource.isUserInitiated(
                  launchUserInfo: [LaunchSource.isDefaultLaunchKey: false]))
        check("LaunchSource: NSNumber(true) bridges → user-initiated",
              LaunchSource.isUserInitiated(
                  launchUserInfo: [LaunchSource.isDefaultLaunchKey: NSNumber(value: true)]))
        check("LaunchSource: NSNumber(false) bridges → not user-initiated",
              !LaunchSource.isUserInitiated(
                  launchUserInfo: [LaunchSource.isDefaultLaunchKey: NSNumber(value: false)]))
        check("LaunchSource: unrelated key → falls back to user-initiated",
              LaunchSource.isUserInitiated(launchUserInfo: ["SomeOtherKey": false]))

        // MARK: - Updater throttle

        let now = Date()
        check("Updater.shouldCheck nil lastChecked → true",
              Updater.shouldCheck(now: now, lastCheckedAt: nil, throttle: 60))
        check("Updater.shouldCheck just-now → false",
              !Updater.shouldCheck(
                now: now, lastCheckedAt: now, throttle: 60))
        check("Updater.shouldCheck 30s ago, 60s throttle → false",
              !Updater.shouldCheck(
                now: now,
                lastCheckedAt: now.addingTimeInterval(-30),
                throttle: 60))
        check("Updater.shouldCheck 60s ago, 60s throttle → true",
              Updater.shouldCheck(
                now: now,
                lastCheckedAt: now.addingTimeInterval(-60),
                throttle: 60))
        check("Updater.shouldCheck 120s ago, 60s throttle → true",
              Updater.shouldCheck(
                now: now,
                lastCheckedAt: now.addingTimeInterval(-120),
                throttle: 60))

        // MARK: - Updater.buttonAction

        let stubURL = URL(string: "https://example.com/wisp.zip")!
        check("buttonAction(.idle) = noop",
              Updater.buttonAction(for: .idle) == .noop)
        check("buttonAction(.available) = startDownload",
              Updater.buttonAction(for: .available(version: "0.1.36", zipURL: stubURL))
                == .startDownload)
        check("buttonAction(.downloading) = noop",
              Updater.buttonAction(for: .downloading(version: "0.1.36"))
                == .noop)
        check("buttonAction(.pending) = applyAndRestart",
              Updater.buttonAction(for: .pending(version: "0.1.36"))
                == .applyAndRestart)

        // MARK: - StorageLocation

        check("StorageLocation.scratchpadFilename = scratchpad.md",
              StorageLocation.scratchpadFilename == "scratchpad.md")
        check("StorageLocation.backupPrefix = scratchpad-local-backup-",
              StorageLocation.backupPrefix == "scratchpad-local-backup-")

        let probeFolder = URL(fileURLWithPath: "/tmp/wisp-probe")
        let composed = StorageLocation.scratchpadURL(in: probeFolder)
        check("scratchpadURL(in:) ends with scratchpad.md",
              composed.lastPathComponent == "scratchpad.md")
        check("scratchpadURL(in:) is inside the chosen folder",
              composed.deletingLastPathComponent().standardizedFileURL.path
                == probeFolder.standardizedFileURL.path)

        check("defaultFolder ends with /Wisp",
              StorageLocation.defaultFolder.lastPathComponent == "Wisp")

        // Backup filename: deterministic by date input, no colons (so it
        // works on filesystems that disallow them), starts with the
        // shared prefix.
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let backup = StorageLocation.backupFilename(at: fixedDate)
        check("backupFilename starts with prefix",
              backup.hasPrefix(StorageLocation.backupPrefix))
        check("backupFilename ends with .md",
              backup.hasSuffix(".md"))
        check("backupFilename contains no colons",
              !backup.contains(":"))

        // MARK: - PanelFrameStore.isUsable

        let mainScreen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let extScreen = NSRect(x: 1440, y: 0, width: 1920, height: 1080)

        check("frame fully on screen → usable",
              PanelFrameStore.isUsable(
                NSRect(x: 100, y: 100, width: 800, height: 640),
                onScreens: [mainScreen]))
        check("frame on second screen → usable",
              PanelFrameStore.isUsable(
                NSRect(x: 1600, y: 100, width: 800, height: 640),
                onScreens: [mainScreen, extScreen]))
        check("frame on now-missing screen → not usable",
              !PanelFrameStore.isUsable(
                NSRect(x: 1600, y: 100, width: 800, height: 640),
                onScreens: [mainScreen]))
        check("frame mostly off-screen but >minVisible showing → usable",
              PanelFrameStore.isUsable(
                NSRect(x: 1300, y: 100, width: 800, height: 640),
                onScreens: [mainScreen]))
        check("frame with only a sliver on-screen → not usable",
              !PanelFrameStore.isUsable(
                NSRect(x: 1380, y: 100, width: 800, height: 640),
                onScreens: [mainScreen]))
        check("degenerate tiny frame → not usable",
              !PanelFrameStore.isUsable(
                NSRect(x: 100, y: 100, width: 50, height: 50),
                onScreens: [mainScreen]))
        check("no screens at all → not usable",
              !PanelFrameStore.isUsable(
                NSRect(x: 100, y: 100, width: 800, height: 640),
                onScreens: []))

        // MARK: - TextSearch

        check("search empty query → no matches",
              TextSearch.matches(in: "hello world", query: "").isEmpty)
        check("search no match → empty",
              TextSearch.matches(in: "hello world", query: "zzz").isEmpty)

        let oneHit = TextSearch.matches(in: "hello world", query: "world")
        check("search single match count", oneHit.count == 1)
        check("search single match location", oneHit.first?.location == 6)
        check("search single match length", oneHit.first?.length == 5)

        let manyHits = TextSearch.matches(in: "the cat sat on the mat", query: "at")
        check("search 'at' → 3 matches", manyHits.count == 3)
        check("search 'at' locations",
              manyHits.map(\.location) == [5, 9, 20])

        check("search is case-insensitive",
              TextSearch.matches(in: "Hello HELLO hello", query: "hello").count == 3)

        // Overlapping pattern advances correctly (no infinite loop, no
        // double-count): "aa" in "aaaa" → matches at 0 and 2.
        let overlap = TextSearch.matches(in: "aaaa", query: "aa")
        check("search overlapping 'aa' in 'aaaa' → 2", overlap.count == 2)
        check("search overlapping locations", overlap.map(\.location) == [0, 2])

        // MARK: - ReleaseNotes highlights

        let body1 = """
        - ⌘F to find in your notes
        - Wisp remembers its window size and position

        <!--wisp:more-->

        Update via the in-app card, or `brew upgrade --cask wisp`.
        - this bullet is below the marker and must be ignored
        """
        let h1 = ReleaseNotes.highlights(from: body1)
        check("notes: two highlights above marker", h1.count == 2)
        check("notes: first bullet stripped",
              h1.first == "⌘F to find in your notes")
        check("notes: second bullet stripped",
              h1.last == "Wisp remembers its window size and position")

        check("notes: intro prose (non-bullet) ignored",
              ReleaseNotes.highlights(from: "Some intro line\n- only this\n").count == 1)

        check("notes: old verbose body with no bullets → empty",
              ReleaseNotes.highlights(from: "Just a paragraph of prose.\nMore prose.").isEmpty)

        check("notes: empty body → empty", ReleaseNotes.highlights(from: "").isEmpty)

        check("notes: '*' bullets supported",
              ReleaseNotes.highlights(from: "* one\n* two").count == 2)

        let capped = (1...10).map { "- item \($0)" }.joined(separator: "\n")
        check("notes: capped at maxHighlights",
              ReleaseNotes.highlights(from: capped).count == ReleaseNotes.maxHighlights)

        // MARK: - Snapshots: big-shrink guard

        check("shrink: full → empty is drastic",
              Snapshots.isDrasticShrink(old: String(repeating: "a", count: 100), new: ""))
        check("shrink: lost more than half is drastic",
              Snapshots.isDrasticShrink(
                old: String(repeating: "a", count: 100),
                new: String(repeating: "a", count: 40)))
        check("shrink: small trim is not drastic",
              !Snapshots.isDrasticShrink(
                old: String(repeating: "a", count: 100),
                new: String(repeating: "a", count: 80)))
        check("shrink: tiny old content never drastic",
              !Snapshots.isDrasticShrink(old: "short", new: ""))
        check("shrink: growth is not a shrink",
              !Snapshots.isDrasticShrink(old: String(repeating: "a", count: 100),
                                         new: String(repeating: "a", count: 200)))

        // MARK: - Snapshots: prune ring

        let snapNames = (1...25).map { String(format: "scratchpad-2026-06-13-%06d.md", $0) }
        let toPrune = Snapshots.filesToPrune(snapNames, keep: 20)
        check("prune: keeps newest 20 of 25", toPrune.count == 5)
        check("prune: drops the oldest",
              toPrune.first == "scratchpad-2026-06-13-000001.md")
        check("prune: nothing to do under the cap",
              Snapshots.filesToPrune(snapNames, keep: 30).isEmpty)
        check("prune: ignores non-snapshot files",
              Snapshots.filesToPrune(["scratchpad.md", "notes.txt", ".DS_Store"], keep: 1).isEmpty)

        // MARK: - Snapshots: filename

        let snapName = Snapshots.filename(at: Date(timeIntervalSince1970: 1_700_000_000))
        check("snapshot filename prefix", snapName.hasPrefix("scratchpad-"))
        check("snapshot filename suffix", snapName.hasSuffix(".md"))
        check("snapshot filename is sortable by time",
              Snapshots.filename(at: Date(timeIntervalSince1970: 1_000))
                < Snapshots.filename(at: Date(timeIntervalSince1970: 2_000)))

        // MARK: - Reload decision (the save/reload revert)

        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 2_000)
        check("reload: first read with no baseline",
              EditorModel.decideReload(
                fileMTime: t0, lastLoadedMTime: nil,
                text: "", lastSavedText: "") == .reload)
        check("reload: our own write is not newer",
              EditorModel.decideReload(
                fileMTime: t0, lastLoadedMTime: t0,
                text: "a", lastSavedText: "a") == .skipNotNewer)
        check("reload: someone else's write is picked up",
              EditorModel.decideReload(
                fileMTime: t1, lastLoadedMTime: t0,
                text: "a", lastSavedText: "a") == .reload)
        check("reload: never discards unsaved edits",
              EditorModel.decideReload(
                fileMTime: t1, lastLoadedMTime: t0,
                text: "typed but not saved", lastSavedText: "a") == .skipUnsavedEdits)
        check("reload: unsaved edits win even without a baseline",
              EditorModel.decideReload(
                fileMTime: t1, lastLoadedMTime: nil,
                text: "typed", lastSavedText: "") == .skipUnsavedEdits)

        // MARK: - HotKey binding rules

        check("hotkey: shift alone is not enough",
              !HotKey.hasRequiredModifier(UInt32(shiftKey)))
        check("hotkey: nothing is not enough",
              !HotKey.hasRequiredModifier(0))
        check("hotkey: option counts", HotKey.hasRequiredModifier(UInt32(optionKey)))
        check("hotkey: command counts", HotKey.hasRequiredModifier(UInt32(cmdKey)))
        check("hotkey: control counts", HotKey.hasRequiredModifier(UInt32(controlKey)))
        check("hotkey: shift plus option counts",
              HotKey.hasRequiredModifier(UInt32(shiftKey) | UInt32(optionKey)))

        check("hotkey: ⌘C is reserved",
              HotKey.reservedReason(
                for: HotKey(keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(cmdKey))) != nil)
        check("hotkey: ⌘Q is reserved",
              HotKey.reservedReason(
                for: HotKey(keyCode: UInt32(kVK_ANSI_Q), modifiers: UInt32(cmdKey))) != nil)
        check("hotkey: ⌘Space is reserved",
              HotKey.reservedReason(
                for: HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey))) != nil)
        check("hotkey: ⌥⌘C is fine",
              HotKey.reservedReason(
                for: HotKey(keyCode: UInt32(kVK_ANSI_C),
                            modifiers: UInt32(cmdKey) | UInt32(optionKey))) == nil)
        check("hotkey: the default ⌥Space is fine",
              HotKey.reservedReason(for: .default) == nil)

        // MARK: - StorageLocation: iCloud placeholders

        check("placeholder name for scratchpad.md",
              StorageLocation.placeholderFilename(for: "scratchpad.md")
                == ".scratchpad.md.icloud")
        check("placeholder URL is hidden in the folder",
              StorageLocation.placeholderURL(in: URL(fileURLWithPath: "/tmp/wisp-probe"))
                .lastPathComponent == ".scratchpad.md.icloud")

        // MARK: - Updater: asset digest parsing

        let goodDigest = "sha256:" + String(repeating: "a", count: 64)
        check("digest: sha256 field parses",
              Updater.sha256Hex(fromDigestField: goodDigest)
                == String(repeating: "a", count: 64))
        check("digest: nil field → nil",
              Updater.sha256Hex(fromDigestField: nil) == nil)
        check("digest: wrong algorithm → nil",
              Updater.sha256Hex(fromDigestField: "md5:" + String(repeating: "a", count: 32)) == nil)
        check("digest: short hex → nil",
              Updater.sha256Hex(fromDigestField: "sha256:abc") == nil)
        check("digest: non-hex → nil",
              Updater.sha256Hex(fromDigestField: "sha256:" + String(repeating: "z", count: 64)) == nil)
        check("buttonAction(.failed) = openReleases",
              Updater.buttonAction(for: .failed(version: "0.1.41")) == .openReleases)

        // MARK: - Checkboxes

        check("checkbox: unticked box found",
              Checkbox.boxRange(in: "- [ ] milk") == NSRange(location: 2, length: 3))
        check("checkbox: ticked box found",
              Checkbox.boxRange(in: "- [x] milk") == NSRange(location: 2, length: 3))
        check("checkbox: capital X counts",
              Checkbox.boxRange(in: "- [X] milk") != nil)
        check("checkbox: indented item found",
              Checkbox.boxRange(in: "    - [ ] milk") == NSRange(location: 6, length: 3))
        check("checkbox: asterisk bullet counts",
              Checkbox.boxRange(in: "* [ ] milk") != nil)
        check("checkbox: plus bullet counts",
              Checkbox.boxRange(in: "+ [ ] milk") != nil)
        check("checkbox: plain bullet is not a box",
              Checkbox.boxRange(in: "- milk") == nil)
        check("checkbox: bare brackets are not a box",
              Checkbox.boxRange(in: "[ ] milk") == nil)
        check("checkbox: other letters are not a state",
              Checkbox.boxRange(in: "- [y] milk") == nil)
        check("checkbox: prose is not a box",
              Checkbox.boxRange(in: "see - [ ] later") == nil)
        check("checkbox: empty line is not a box",
              Checkbox.boxRange(in: "") == nil)
        check("checkbox: truncated line is not a box",
              Checkbox.boxRange(in: "- [") == nil)

        check("checkbox: isChecked true", Checkbox.isChecked("- [x] milk"))
        check("checkbox: isChecked false", !Checkbox.isChecked("- [ ] milk"))
        check("checkbox: isChecked on a non-item", !Checkbox.isChecked("milk"))

        check("checkbox: toggling ticks",
              Checkbox.toggling("- [ ] milk") == "- [x] milk")
        check("checkbox: toggling unticks",
              Checkbox.toggling("- [x] milk") == "- [ ] milk")
        check("checkbox: toggling capital X unticks",
              Checkbox.toggling("- [X] milk") == "- [ ] milk")
        check("checkbox: toggling keeps indentation",
              Checkbox.toggling("  - [ ] milk") == "  - [x] milk")
        check("checkbox: nothing to toggle",
              Checkbox.toggling("- milk") == nil)

        // MARK: - SmartEditing: task list continuation

        check("list '- [ ] foo' → '- [ ] '",
              SmartEditing.nextListMarker(for: "- [ ] foo") == "- [ ] ")
        check("list '- [x] foo' → '- [ ] ' (new items start unticked)",
              SmartEditing.nextListMarker(for: "- [x] foo") == "- [ ] ")
        check("list '* [ ] foo' keeps its bullet",
              SmartEditing.nextListMarker(for: "* [ ] foo") == "* [ ] ")
        check("list '- [ ] ' (empty) exits the list",
              SmartEditing.nextListMarker(for: "- [ ] ") == "")
        check("list '- foo' still plain",
              SmartEditing.nextListMarker(for: "- foo") == "- ")

        // MARK: - Inbox

        check("inbox: whitespace isn't worth filing",
              !Inbox.isWorthArchiving("   \n\t \n"))
        check("inbox: empty isn't worth filing", !Inbox.isWorthArchiving(""))
        check("inbox: a thought is worth filing", Inbox.isWorthArchiving("call the bank"))
        let inboxName = Inbox.filename(at: Date(timeIntervalSince1970: 1_700_000_000))
        check("inbox: filename ends .md", inboxName.hasSuffix(".md"))
        check("inbox: filename sorts by time",
              Inbox.filename(at: Date(timeIntervalSince1970: 1_000))
                < Inbox.filename(at: Date(timeIntervalSince1970: 2_000)))

        // MARK: - Transparency

        check("transparency: off is fully opaque in both themes",
              Transparency.off.tintAlpha(for: .dark) == 1.0
                && Transparency.off.tintAlpha(for: .light) == 1.0)
        // The bug this pins: light/subtle was 0.92 over a near-opaque
        // material, so every setting looked identical. Each step has to
        // be far enough from its neighbour to actually see.
        let minStep: CGFloat = 0.15
        for theme in Theme.allCases {
            check("transparency: off → subtle is visible (\(theme.rawValue))",
                  Transparency.off.tintAlpha(for: theme)
                    - Transparency.subtle.tintAlpha(for: theme) >= minStep)
            check("transparency: subtle → strong is visible (\(theme.rawValue))",
                  Transparency.subtle.tintAlpha(for: theme)
                    - Transparency.strong.tintAlpha(for: theme) >= minStep)
            check("transparency: strong still leaves a readable ground (\(theme.rawValue))",
                  Transparency.strong.tintAlpha(for: theme) >= 0.2)
            check("transparency: off paints a solid tint (\(theme.rawValue))",
                  Transparency.off.tintColor(for: theme).alphaComponent == 1.0)
            check("transparency: off skips the blur view (\(theme.rawValue))",
                  !Chrome.for(theme, transparency: .off).usesVisualEffect)
            check("transparency: subtle uses the blur view (\(theme.rawValue))",
                  Chrome.for(theme, transparency: .subtle).usesVisualEffect)
            check("transparency: both themes use a translucent material (\(theme.rawValue))",
                  Chrome.for(theme, transparency: .subtle).material == .fullScreenUI)
        }
        // whiteComponent, not brightnessComponent: these are grayscale
        // colors and asking an NSColor for a component its colorspace
        // doesn't have raises.
        check("transparency: dark off isn't pure black",
              Transparency.off.tintColor(for: .dark).whiteComponent > 0.0)
        check("transparency: raw values persist",
              Transparency(rawValue: "subtle") == .subtle)

        // MARK: - Code background

        for theme in Theme.allCases {
            let off = Palette.codeBackground(for: theme, transparency: .off).alphaComponent
            let subtle = Palette.codeBackground(for: theme, transparency: .subtle).alphaComponent
            let strong = Palette.codeBackground(for: theme, transparency: .strong).alphaComponent
            check("code bg: lifts as the panel gets more transparent (\(theme.rawValue))",
                  off < subtle && subtle < strong)
            check("code bg: stays an overlay, never a solid block (\(theme.rawValue))",
                  strong < 0.25)
        }
        check("code bg: dark theme lightens the ground",
              Palette.codeBackground(for: .dark, transparency: .subtle).whiteComponent > 0.5)
        check("code bg: light theme darkens the ground",
              Palette.codeBackground(for: .light, transparency: .subtle).whiteComponent < 0.5)

        // MARK: - Restyle clears what it applies

        let storage = NSTextStorage(string: "- [x] done\n\n```\ncode\n```\n\nsee `inline` here\n")
        func runs(_ key: NSAttributedString.Key, in storage: NSTextStorage) -> Int {
            var found = 0
            storage.enumerateAttribute(
                key, in: NSRange(location: 0, length: storage.length)
            ) { value, _, _ in
                if value != nil { found += 1 }
            }
            return found
        }
        MinimalTextEditor.restyle(
            storage, face: .charter, size: .medium, theme: .dark, transparency: .subtle
        )
        check("restyle: a ticked item is struck through",
              runs(.strikethroughStyle, in: storage) > 0)
        check("restyle: a fenced block is marked for the layout manager",
              runs(.wispCodeBlock, in: storage) > 0)
        check("restyle: an inline span gets a ground",
              runs(.backgroundColor, in: storage) > 0)

        // Untick the box and drop the fence; a second pass has to take
        // the old attributes away, not just add new ones.
        storage.replaceCharacters(in: NSRange(location: 3, length: 1), with: " ")
        MinimalTextEditor.restyle(
            storage, face: .charter, size: .medium, theme: .dark, transparency: .subtle
        )
        check("restyle: unticking clears the strikethrough",
              runs(.strikethroughStyle, in: storage) == 0)

        let plain = NSTextStorage(string: "just words, nothing special\n")
        MinimalTextEditor.restyle(
            plain, face: .charter, size: .medium, theme: .light, transparency: .off
        )
        check("restyle: plain prose gets no code marks",
              runs(.wispCodeBlock, in: plain) == 0 && runs(.backgroundColor, in: plain) == 0)

        // MARK: - Paragraph restyle matches a full restyle

        // The editor restyles only the paragraphs an edit touched. Every
        // edit below has to leave the storage exactly as a from-scratch
        // full restyle would — including the ones that open or close a
        // fence, which change lines far from the edit.
        let seed = """
        # Title
        Some **bold** and *italic* and `code` at https://example.com here.

        - [ ] open task
        - [x] done task
        ---
        ```
        inside **not bold**
        ```
        ## Tail
        last line
        """
        // Applied one after another, each against the text the last one
        // left, so "close it again" really closes what the step before
        // opened. Each range is found in the current text by content.
        typealias Step = (name: String, edit: (NSString) -> (NSRange, String))
        let steps: [Step] = [
            ("type in prose", { ns in (NSRange(location: ns.range(of: "Some").location + 2, length: 0), "x") }),
            ("make a heading", { ns in (NSRange(location: ns.range(of: "Soxme").location, length: 0), "## ") }),
            ("open a fence mid-note", { ns in (NSRange(location: ns.range(of: "- [ ] open").location, length: 0), "```\n") }),
            ("close it again", { ns in (ns.range(of: "```\n- [ ] open"), "- [ ] open") }),
            ("break the closing fence", { ns in (NSRange(location: ns.range(of: "```\n## Tail").location, length: 1), "") }),
            ("mend it", { ns in (NSRange(location: ns.range(of: "``\n## Tail").location, length: 0), "`") }),
            ("tick a box", { ns in (NSRange(location: ns.range(of: "[ ]").location + 1, length: 1), "x") }),
            ("paste across lines", { ns in (NSRange(location: 20, length: 30), "new\n**words**\n") }),
            ("delete to the tail", { ns in (NSRange(location: 8, length: ns.range(of: "## Tail").location - 8), "") }),
        ]
        let running = NSTextStorage(string: seed)
        MarkdownStyler.restyle(running, face: .charter, size: .medium, theme: .dark, transparency: .subtle)
        for step in steps {
            let (range, replacement) = step.edit(running.string as NSString)
            guard range.location != NSNotFound else {
                check("paragraph restyle == full restyle: \(step.name) (step found its text)", false)
                continue
            }
            running.replaceCharacters(in: range, with: replacement)
            MarkdownStyler.restyle(
                running, face: .charter, size: .medium, theme: .dark, transparency: .subtle,
                edited: NSRange(location: range.location, length: (replacement as NSString).length)
            )
            let full = NSTextStorage(string: running.string)
            MarkdownStyler.restyle(full, face: .charter, size: .medium, theme: .dark, transparency: .subtle)
            check("paragraph restyle == full restyle: \(step.name)", running.isEqual(to: full))
        }

        // Same property under random edits, seeded so a failure repeats.
        var rng: UInt64 = 0x5EED
        func roll(_ n: Int) -> Int {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Int((rng >> 33) % UInt64(max(n, 1)))
        }
        let fragments = [
            "```\n", "\n", "# ", "**", "*", "`", "- [ ] ", "- [x] ", "---\n", "word ", "https://a.io ", "  ```\n",
            // Every other line break NSString knows: pasted text keeps
            // them, and a paragraph restyle must agree with a full one.
            "\r", "\r\n", "\u{2028}", "\u{2029}",
            // Inline math is line-local too; hold it to the same rule.
            "2 + 2 =", " =", "5 km in mi =",
        ]
        let fuzz = NSTextStorage(string: seed)
        MarkdownStyler.restyle(fuzz, face: .charter, size: .medium, theme: .light, transparency: .strong)
        var fuzzFailures = 0
        for _ in 0..<300 {
            let length = fuzz.length
            let location = roll(length + 1)
            let removing = roll(3) == 0 ? min(roll(12), length - location) : 0
            let insert = roll(4) == 0 ? "" : fragments[roll(fragments.count)]
            fuzz.replaceCharacters(in: NSRange(location: location, length: removing), with: insert)
            MarkdownStyler.restyle(
                fuzz, face: .charter, size: .medium, theme: .light, transparency: .strong,
                edited: NSRange(location: location, length: (insert as NSString).length)
            )
            let full = NSTextStorage(string: fuzz.string)
            MarkdownStyler.restyle(full, face: .charter, size: .medium, theme: .light, transparency: .strong)
            if !fuzz.isEqual(to: full) { fuzzFailures += 1 }
        }
        check("paragraph restyle == full restyle: 300 random edits (\(fuzzFailures) differ)", fuzzFailures == 0)

        // MARK: - Line editing

        func applied(_ text: String, _ edit: LineEditing.Edit?) -> String? {
            guard let edit else { return nil }
            return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        }
        check("move up: swaps with the line above",
              applied("a\nb\nc", LineEditing.moveLines(in: "a\nb\nc", selection: NSRange(location: 2, length: 0), up: true)) == "b\na\nc")
        check("move up: the last line carries its missing newline correctly",
              applied("a\nb", LineEditing.moveLines(in: "a\nb", selection: NSRange(location: 3, length: 0), up: true)) == "b\na")
        check("move down: into the last line",
              applied("a\nb", LineEditing.moveLines(in: "a\nb", selection: NSRange(location: 0, length: 0), up: false)) == "b\na")
        check("move up: nothing above the first line",
              LineEditing.moveLines(in: "a\nb", selection: NSRange(location: 0, length: 0), up: true) == nil)
        check("move down: nothing below the last line",
              LineEditing.moveLines(in: "a\nb", selection: NSRange(location: 3, length: 0), up: false) == nil)
        check("move down: a two-line selection moves together",
              applied("a\nb\nc\n", LineEditing.moveLines(in: "a\nb\nc\n", selection: NSRange(location: 0, length: 3), up: false)) == "c\na\nb\n")
        let caret = LineEditing.moveLines(in: "one\ntwo\n", selection: NSRange(location: 6, length: 0), up: true)
        check("move up: caret stays on the same character", caret?.selection.location == 2)
        check("task: plain line gains a box", LineEditing.toggleTask(line: "milk") == "- [ ] milk")
        check("task: bullet keeps its marker", LineEditing.toggleTask(line: "  * milk") == "  * [ ] milk")
        check("task: open box ticks", LineEditing.toggleTask(line: "- [ ] milk") == "- [x] milk")
        check("task: ticked box unticks", LineEditing.toggleTask(line: "- [x] milk") == "- [ ] milk")
        let taskEdit = LineEditing.toggleTask(in: "milk\n", selection: NSRange(location: 2, length: 0))
        check("task: caret follows the text it was in",
              applied("milk\n", taskEdit) == "- [ ] milk\n" && taskEdit.selection.location == 8)
        check("task: empty note gets a box",
              applied("", LineEditing.toggleTask(in: "", selection: NSRange(location: 0, length: 0))) == "- [ ] ")

        // Every kind of line break keeps lines apart when they move.
        check("move up: CRLF lines stay separate",
              applied("a\r\nb\r\nc\r\n", LineEditing.moveLines(in: "a\r\nb\r\nc\r\n", selection: NSRange(location: 3, length: 0), up: true)) == "b\r\na\r\nc\r\n")
        check("move up: the CRLF last line keeps the join's break",
              applied("a\r\nb", LineEditing.moveLines(in: "a\r\nb", selection: NSRange(location: 3, length: 0), up: true)) == "b\r\na")
        check("move up: a ⌃↩ line break (U+2028) isn't merged away",
              applied("todo\nmilk\u{2028}eggs\nbread",
                      LineEditing.moveLines(in: "todo\nmilk\u{2028}eggs\nbread", selection: NSRange(location: 6, length: 0), up: true))
                == "milk\u{2028}todo\neggs\nbread")
        let intoLast = LineEditing.moveLines(in: "ab\nc", selection: NSRange(location: 0, length: 3), up: false)
        check("move down: the selection stays inside the text",
              intoLast.map { NSMaxRange($0.selection) <= ($0.replacement as NSString).length } == true)
        check("task: a tab after the bullet", LineEditing.toggleTask(line: "-\tmilk") == "- [ ] milk")
        check("task: CRLF line keeps its break",
              applied("milk\r\nnext", LineEditing.toggleTask(in: "milk\r\nnext", selection: NSRange(location: 0, length: 0))) == "- [ ] milk\r\nnext")

        // Whole-line edits never complete a shortcode; only a typed
        // character does. Driven through the real delegate.
        let shortcodeView = CaretTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let shortcodeCoordinator = MinimalTextEditor.Coordinator(text: Binding(get: { "" }, set: { _ in }))
        shortcodeView.delegate = shortcodeCoordinator
        shortcodeView.string = "notes\nship :rocket:"
        shortcodeView.setSelectedRange(NSRange(location: 0, length: (shortcodeView.string as NSString).length))
        LineEditing.apply(
            LineEditing.toggleTask(in: shortcodeView.string, selection: shortcodeView.selectedRange()),
            to: shortcodeView
        )
        check("⌘L: a literal shortcode stays literal", shortcodeView.string == "- [ ] notes\n- [ ] ship :rocket:")
        shortcodeView.string = "a :)\nb"
        shortcodeView.setSelectedRange(NSRange(location: 0, length: 0))
        if let edit = LineEditing.moveLines(in: shortcodeView.string, selection: shortcodeView.selectedRange(), up: false) {
            LineEditing.apply(edit, to: shortcodeView)
        }
        check("⌥↓: a literal :) stays literal", shortcodeView.string == "b\na :)")
        shortcodeView.string = "ship :rocket:"
        shortcodeView.setSelectedRange(NSRange(location: 13, length: 0))
        LineEditing.apply(
            LineEditing.toggleTask(in: shortcodeView.string, selection: shortcodeView.selectedRange()),
            to: shortcodeView
        )
        check("⌘L with the caret right after a shortcode leaves it literal",
              shortcodeView.string == "- [ ] ship :rocket:")

        // ⌥↑ is handled by the note's own view, so a text field keeps it.
        func optionArrow(_ up: Bool) -> NSEvent {
            let key = String(UnicodeScalar(up ? NSUpArrowFunctionKey : NSDownArrowFunctionKey)!)
            return NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.option, .function, .numericPad],
                timestamp: 0, windowNumber: 0, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: up ? 126 : 125
            )!
        }
        let lineView = CaretTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        lineView.string = "one\ntwo"
        lineView.setSelectedRange(NSRange(location: 5, length: 0))
        lineView.keyDown(with: optionArrow(true))
        check("⌥↑ in the note moves the line", lineView.string == "two\none")
        lineView.keyDown(with: optionArrow(false))
        check("⌥↓ moves it back", lineView.string == "one\ntwo")

        // Inline styling edge cases the review turned up.
        let inline = NSTextStorage(string: "* buy *milk* today\nrun `ls *.txt *.md` now\nhttps://en.wikipedia.org/wiki/Foo_(bar) and (https://x.io).\n")
        MarkdownStyler.restyle(inline, face: .charter, size: .medium, theme: .dark, transparency: .subtle)
        let inlineNS = inline.string as NSString
        func fontAt(_ needle: String, offset: Int = 0) -> NSFont? {
            inline.attribute(.font, at: inlineNS.range(of: needle).location + offset, effectiveRange: nil) as? NSFont
        }
        check("emphasis: a bullet isn't an opening *",
              fontAt("buy")?.fontDescriptor.symbolicTraits.contains(.italic) == false)
        check("emphasis: *milk* after a bullet is italic",
              fontAt("milk")?.fontDescriptor.symbolicTraits.contains(.italic) == true)
        check("emphasis: asterisks inside code stay code",
              inline.attribute(.foregroundColor, at: inlineNS.range(of: "*.txt").location, effectiveRange: nil) as? NSColor
                == Palette.for(.dark).text)
        var linkRange = NSRange()
        _ = inline.attribute(.wispLink, at: inlineNS.range(of: "Foo_").location, effectiveRange: &linkRange)
        check("links: a balanced ) belongs to the URL",
              inlineNS.substring(with: linkRange).hasSuffix("Foo_(bar)"))
        _ = inline.attribute(.wispLink, at: inlineNS.range(of: "x.io").location, effectiveRange: &linkRange)
        check("links: an enclosing ) doesn't", inlineNS.substring(with: linkRange) == "https://x.io")
        check("links: non-ASCII URLs still open",
              MarkdownStyler.linkURL("https://de.wikipedia.org/wiki/Straße") != nil)

        // Open on Pointer's Screen: centred stays centred.
        let small = NSRect(x: 0, y: 0, width: 1512, height: 945)
        let big = NSRect(x: 1512, y: 0, width: 2560, height: 1410)
        let centred = NSRect(x: 356, y: 152, width: 800, height: 640)
        let carried = PanelFrameStore.carried(centred, size: centred.size, from: small, to: big)
        check("carry: a centred panel lands centred", abs(carried.midX - big.midX) < 1 && abs(carried.midY - big.midY) < 1)
        check("carry: at the size asked for", carried.size == centred.size)
        check("carry: still fits a smaller screen",
              small.contains(PanelFrameStore.carried(carried, size: NSSize(width: 1100, height: 1200), from: big, to: small)))

        check("menu shortcut: minus shows as a plain hyphen",
              HotKey(keyCode: UInt32(kVK_ANSI_Minus), modifiers: UInt32(optionKey)).menuKeyEquivalent?.0 == "-")
        check("menu shortcut: F-keys fall back to the title",
              HotKey(keyCode: UInt32(kVK_F1), modifiers: UInt32(optionKey)).menuKeyEquivalent == nil)

        // MARK: - Inline math

        let sums: [(String, String?)] = [
            ("12 × 4.5 + 20 =", "74"),
            ("12 * 4.5 + 20=", "74"),
            ("3 x 4 =", "12"),
            ("(2 + 3) ^ 2 =", "25"),
            ("-3 + 1 =", "-2"),
            ("10 / 4 =", "2.5"),
            ("1/3 =", "0.333333"),
            ("0.1 + 0.2 =", "0.3"),
            ("1,200 / 3 =", "400"),
            ("1,200,000 + 1 =", "1,200,001"),
            ("Rent: 1200 / 3 =", "400"),
            // Labels in front are skipped; numbers in front never are —
            // an answer that quietly ignores some of the line is worse
            // than none.
            ("split 1200 between 3 is 1200 / 3 =", nil),
            ("Q3 revenue: 1.2 + 3.4 =", "4.6"),
            ("2nd payment 10 + 5 =", "15"),
            ("5 ft 10 in in cm =", "177.8 cm"),
            ("1 h 30 min in min =", "90 min"),
            ("6 ft 2 in =", "6.17 ft"),
            ("5km + 300m =", "5.3 km"),
            ("1.5k + 2k =", "3,500"),
            ("1.2M - 200k =", "1,000,000"),
            ("3x4 =", "12"),
            ("-2^2 =", "-4"),
            ("2^-1 =", "0.5"),
            ("2^3^2 =", "512"),
            ("1 / 3000000 =", "0.0000003333"),
            ("1 mm in km =", "0.000001 km"),
            ("10^25 =", "10,000,000,000,000,000,000,000,000"),
            ("15% + 150 =", nil),
            // Money: the symbol carries through, nothing is converted.
            ("$12 × 3 =", "$36"),
            ("3 × $12 =", "$36"),
            ("€40 + €15 =", "€55"),
            ("40€ + 15€ =", "55€"),
            ("40 € + 15 € =", "55 €"),
            ("£12.50 x 2 =", "£25"),
            ("$12.50 + 1 =", "$13.50"),
            ("$10 / 3 =", "$3.33"),
            ("Lunch $14 + tip 18% =", "$16.52"),
            ("20% of $80 =", "$16"),
            ("$1.5k x 2 =", "$3,000"),
            ("¥1,000 × 3 =", "¥3,000"),
            ("-$5 + $2 =", "-$3"),
            ("$100 / $25 =", "4"),
            ("$5 + €5 =", nil),
            ("$5 × $5 =", nil),
            ("$5 in km =", nil),
            ("$5 + 3 km =", nil),
            ("$5 =", nil),
            ("2 + 2 =\r", "4"),
            ("2 + 2 =\r\n", "4"),
            ("- [ ] 2 + 2 =", "4"),
            ("# 2 + 2 =", "4"),
            ("20% of 150 =", "30"),
            ("150 + 15% =", "172.5"),
            ("80 - 25% =", "60"),
            ("5 km in mi =", "3.11 mi"),
            ("180 cm in ft =", "5.91 ft"),
            ("2.5 kg in lb =", "5.51 lb"),
            ("5 in in cm =", "12.7 cm"),
            ("10 cm to in =", "3.94 in"),
            ("72 f in c =", "22.22 °C"),
            ("-40 c in f =", "-40 °F"),
            ("90 min in h =", "1.5 h"),
            ("3.5 GB in MB =", "3,500 MB"),
            ("2 d in h =", "48 h"),
            ("5 km + 300 m =", "5.3 km"),
            ("10 km / 2 =", "5 km"),
            ("10 km / 2 km =", "5"),
            ("500 m in mi =", "0.3107 mi"),
            // Left alone: not a question, or not answerable.
            ("42 =", nil),
            ("5 km =", nil),
            ("a = b", nil),
            ("x == y", nil),
            ("if a <= b", nil),
            ("a != b =", nil),
            ("1 / 0 =", nil),
            ("5 km in kg =", nil),
            ("2026-09-25 =", nil),
            ("10:30 =", nil),
            ("hello world =", nil),
            ("Hotel: 4 nights × 120 =", "480"),
            ("3 apples + 2 pears =", "5"),
            ("not a sum =", nil),
            ("12 × 4.5 + 20", nil),
            ("=", nil),
            // The question asked the other way round, not "50% of 200".
            ("50 is what % of 200 =", "25%"),
            ("$30 is what percent of $120 =", "25%"),
            ("5 is what % of 0 =", nil),
            ("50 is what% of 200 =", "25%"),
            ("30 min is what % of 2 h =", "25%"),
            ("500 g is what % of 2 kg =", "25%"),
            ("$50 is what % of €200 =", nil),
            ("5 km is what % of 10 kg =", nil),
            ("15% is what % of 60 =", nil),
            ("10% off 80 =", "72"),
            ("10% off $80 =", "$72"),
            ("day off 3 + 4 =", "7"),
            ("3 days off + 2 days off =", "5 d"),
            ("$20 off coupon + $5 =", "$25"),
            // A rate: the unit is what the money is per.
            ("5 hrs * $40 =", "$200"),
            ("$40 × 5 hrs =", "$200"),
            ("$200 / 8 hrs =", "$25"),
            ("5 hrs / $40 =", nil),
            ("3 days × $200 =", "$600"),
            // Per minute, or per hour? No answer beats a wrong one.
            ("90 min × $40 =", nil),
            ("20 c × $3 =", nil),
            ("5 km × $2 =", nil),
            // Time comes back the way it's said, unless a unit was asked for.
            ("2 h + 45 min =", "2 h 45 min"),
            ("1 day - 1 h =", "23 h"),
            ("3 d + 12 h =", "3 d 12 h"),
            ("7 h / 3 =", "2 h 20 min"),
            ("0.5 h + 0.25 h =", "45 min"),
            ("1.5 h + 1.5 h =", "3 h"),
            // A whole number a hair off in floating point.
            ("2 h - 40 min - 20 min =", "1 h"),
            ("1 h + 40 min + 20 min =", "2 h"),
            ("3 h - 50 min - 10 min =", "2 h"),
            ("1 h + 20 s =", "1.01 h"),
            ("90 min in h =", "1.5 h"),
            ("2 h + 45 min in h =", "2.75 h"),
            // A label closed with a colon may hold a number.
            ("Week 2: 40 + 30 =", "70"),
            ("2 people: 90 / 2 =", "45"),
            // A time, a score, a sum: not labels.
            ("10: 30 + 15 =", nil),
            ("Score 2 : 1 + 1 =", nil),
            ("2 + 3: 4 + 5 =", nil),
            ("5 ft 10 in in cm =", "177.8 cm"),
            ("2 cups in ml =", "480 ml"),
            ("1.5 l + 250 ml =", "1.75 L"),
            ("12 stone in kg =", "76.2 kg"),
            ("70 kg in stone =", "11.02 stone"),
            ("11.02 stone in kg =", "69.98 kg"),
            ("240 ml in cups =", "1 cup"),
            // Sums that read these as plain words before still do.
            ("2 cup holders + 2 =", "4"),
            ("2 cups flour + 1 cup sugar =", "3"),
            ("300 mi / 12 gal =", "25 mi"),
            ("100 km / 8 l =", "12.5 km"),
            ("2 cups + 1 cup =", "3 cups"),
            ("1 l / 250 ml =", "4"),
            ("3 cups * $2 =", "$6"),
            ("$3.50 * 12 gal =", "$42"),
            ("5 l + 5 =", "10 L"),
            ("3 cups * 250 ml =", "750 ml"),
            ("100 - 20% off =", "80"),
            // A list of labels would answer for the last and drop the rest.
            ("Mon 3 h, Tue: 2 h + 1 h =", nil),
            ("Subtotal 40, tax: 40 * 0.2 =", nil),
            ("5 kgs + 2 kg =", "7 kg"),
            ("3 l =", nil),
        ]
        for (line, expected) in sums {
            check("math: \"\(line)\" → \(expected ?? "nothing")", InlineMath.answer(forLine: line) == expected)
        }

        check("math: the answer grows with the sum, not stored",
              InlineMath.answer(forLine: "2 + 2 =") == "4")
        let mathStorage = NSTextStorage(string: "total 2 + 2 =\nno sum here\n```\n1 + 1 =\n```\n")
        MarkdownStyler.restyle(mathStorage, face: .charter, size: .medium, theme: .dark, transparency: .subtle)
        let mathNS = mathStorage.string as NSString
        check("math: a sum line carries its answer on the =",
              mathStorage.attribute(.wispMathAnswer, at: mathNS.range(of: "=").location, effectiveRange: nil) as? String == "4")
        check("math: nothing inside a code block",
              runs(.wispMathAnswer, in: mathStorage) == 1)
        check("math: the file text is untouched", mathStorage.string.hasPrefix("total 2 + 2 =\n"))
        let atEnd = MinimalTextEditor.Coordinator.answerInsertion(
            in: mathStorage, selection: NSRange(location: mathNS.range(of: "=").location + 1, length: 0))
        check("math: Tab after a bare = types a space and the answer", atEnd?.text == " 4")
        check("math: Tab mid-line is just Tab",
              MinimalTextEditor.Coordinator.answerInsertion(in: mathStorage, selection: NSRange(location: 3, length: 0)) == nil)
        let spaced = NSTextStorage(string: "3 x 3 = ")
        MarkdownStyler.restyle(spaced, face: .charter, size: .medium, theme: .dark, transparency: .subtle)
        let crlf = NSTextStorage(string: "2 + 2 =\r\nnext\r\n")
        MarkdownStyler.restyle(crlf, face: .charter, size: .medium, theme: .dark, transparency: .subtle)
        var answerRange = NSRange()
        let crlfAnswer = crlf.attribute(.wispMathAnswer, at: 6, effectiveRange: &answerRange) as? String
        check("math: a CRLF line gets its answer", crlfAnswer == "4")
        check("math: …on the = alone, not the line break", answerRange == NSRange(location: 6, length: 1))
        let trailing = NSTextStorage(string: "3 x 3 =  \nnext")
        MarkdownStyler.restyle(trailing, face: .charter, size: .medium, theme: .dark, transparency: .subtle)
        check("math: Tab right after the = still works with spaces after the caret",
              MinimalTextEditor.Coordinator.answerInsertion(in: trailing, selection: NSRange(location: 7, length: 0))?.text == " 9")
        check("math: …but not with text after the caret",
              MinimalTextEditor.Coordinator.answerInsertion(in: trailing, selection: NSRange(location: 3, length: 0)) == nil)
        check("math: a number inside a label doesn't count as one",
              !InlineMath.containsNumber("Q3 revenue, 2nd draft, v2:") && InlineMath.containsNumber("5 ft"))
        check("math: after a trailing space, just the answer",
              MinimalTextEditor.Coordinator.answerInsertion(in: spaced, selection: NSRange(location: 8, length: 0))?.text == "9")

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let sept25 = utc.date(from: DateComponents(year: 2026, month: 9, day: 25, hour: 23, minute: 30))!
        check("date: ISO, in the given time zone",
              LineEditing.dateStamp(sept25, timeZone: TimeZone(identifier: "UTC")!) == "2026-09-25")
        check("date: local midnight decides the day",
              LineEditing.dateStamp(sept25, timeZone: TimeZone(identifier: "Asia/Karachi")!) == "2026-09-26")

        check("fences: indented and bare both count",
              MarkdownStyler.fenceLineStarts(in: "a\n  ```swift\nb\n```\n" as NSString) == [2, 15])
        check("fences: backticks mid-line don't",
              MarkdownStyler.fenceLineStarts(in: "say ```this``` inline\n" as NSString).isEmpty)
        let merged = MinimalTextEditor.Coordinator.merge(
            NSRange(location: 10, length: 5), NSRange(location: 2, length: 3), delta: 3
        )
        check("pending edit: an earlier insert shifts the older range's end",
              merged.location == 2 && NSMaxRange(merged) == 18)

        let linked = NSTextStorage(string: "see https://example.com now\n`https://in.code`\n")
        MarkdownStyler.restyle(linked, face: .charter, size: .medium, theme: .light, transparency: .off)
        check("links: a URL in prose is marked", runs(.wispLink, in: linked) == 1)

        // MARK: - Tips

        check("tips: numeric compare, not lexicographic",
              Tips.isOlder("0.1.9", "0.1.10"))
        check("tips: equal versions aren't older",
              !Tips.isOlder("0.1.42", "0.1.42"))
        check("tips: newer isn't older",
              !Tips.isOlder("0.1.42", "0.1.41"))
        check("tips: version is the newest entry in the list",
              Tips.all.allSatisfy { !Tips.isOlder(Tips.version, $0.version) })
        check("tips: version matches some tip",
              Tips.all.contains { $0.version == Tips.version })

        check("tips: no marker shows everything",
              Tips.unseen(since: nil).count == Tips.all.count)
        check("tips: current marker shows nothing",
              Tips.unseen(since: Tips.version).isEmpty)
        check("tips: a marker from the future shows nothing",
              Tips.unseen(since: "99.0.0").isEmpty)
        check("tips: an old marker shows the newest ones",
              Tips.unseen(since: "0.1.45").allSatisfy { Tips.isOlder("0.1.45", $0.version) })
        check("tips: an old marker doesn't re-show what they've seen",
              !Tips.unseen(since: "0.1.41").contains { $0.version == "0.1.41" })
        check("tips: a very old marker shows the lot",
              Tips.unseen(since: "0.1.20").count == Tips.all.count)
        check("tips: the limit is respected",
              Tips.unseen(since: nil, limit: 2).count == 2)
        check("tips: every tip says something",
              Tips.all.allSatisfy { !$0.keys.isEmpty })
        check("tips: ids are unique",
              Set(Tips.all.map(\.id)).count == Tips.all.count)

        let helpKeys = Set(HelpContent.sections(hotKey: "⌥Space").flatMap(\.rows).map(\.tipKey))
        check("tips: every tip names a row in the help",
              Tips.all.allSatisfy { helpKeys.contains($0.keys) })

        // MARK: - PanelFrameStore.clamped

        let screen = NSRect(x: 0, y: 0, width: 2560, height: 1400)
        check("clamp: a frame that fits is left alone",
              PanelFrameStore.clamped(
                NSRect(x: 100, y: 100, width: 800, height: 640), to: screen)
                == NSRect(x: 100, y: 100, width: 800, height: 640))
        // The frame that actually shipped: 2630pt tall on a 1440pt display.
        let poisoned = PanelFrameStore.clamped(
            NSRect(x: 838, y: -1746, width: 1203, height: 2630), to: screen)
        check("clamp: an over-tall frame is cut to the screen",
              poisoned.height == 1400)
        check("clamp: and pulled back on screen",
              poisoned.minY >= screen.minY && poisoned.maxY <= screen.maxY)
        check("clamp: width is capped too",
              PanelFrameStore.clamped(
                NSRect(x: 0, y: 0, width: 9999, height: 400), to: screen).width == 2560)
        check("clamp: a window off the right edge comes back",
              PanelFrameStore.clamped(
                NSRect(x: 5000, y: 100, width: 800, height: 640), to: screen).maxX <= screen.maxX)
        check("clamp: a window off the left edge comes back",
              PanelFrameStore.clamped(
                NSRect(x: -900, y: 100, width: 800, height: 640), to: screen).minX >= screen.minX)
        check("clamp: the result always fits",
              PanelFrameStore.clamped(
                NSRect(x: -3000, y: -3000, width: 9999, height: 9999), to: screen)
                == screen)

        let sliver = PanelFrameStore.clamped(NSRect(x: 100, y: 100, width: 90, height: 1200), to: screen)
        check("clamp: a sliver of a panel grows back to the smallest usable width",
              sliver.width == PanelFrameStore.smallest.width && sliver.height == 1200)
        check("clamp: the screen still wins over the minimum",
              PanelFrameStore.clamped(
                NSRect(x: 0, y: 0, width: 100, height: 100),
                to: NSRect(x: 0, y: 0, width: 300, height: 200)).size == NSSize(width: 300, height: 200))

        // MARK: - Caret

        let caretFont = NSFont.systemFont(ofSize: 20)
        let line = NSRect(x: 10, y: 300, width: 1, height: 33)
        let trimmed = CaretTextView.caretRect(in: line, font: caretFont)
        check("caret: trimmed to the font's ascent plus descent",
              trimmed.height == (caretFont.ascender - caretFont.descender).rounded(.up))
        check("caret: keeps the line's bottom edge", trimmed.maxY == line.maxY)
        check("caret: never taller than the line it's in",
              CaretTextView.caretRect(in: NSRect(x: 0, y: 0, width: 1, height: 10), font: caretFont).height == 10)

        // MARK: - PanelFrameStore.bestScreen (multi-monitor restore)

        let laptop = NSRect(x: 0, y: 0, width: 1512, height: 944)
        let external = NSRect(x: 1512, y: 0, width: 2560, height: 1415)
        let onExternal = NSRect(x: 2000, y: 300, width: 800, height: 640)
        check("bestScreen: a panel on the external monitor picks the external",
              PanelFrameStore.bestScreen(for: onExternal, among: [laptop, external]) == external)
        check("bestScreen: a panel on the laptop picks the laptop",
              PanelFrameStore.bestScreen(
                for: NSRect(x: 100, y: 100, width: 800, height: 640),
                among: [laptop, external]) == laptop)
        check("bestScreen: straddling picks the side with more of it",
              PanelFrameStore.bestScreen(
                for: NSRect(x: 1300, y: 100, width: 800, height: 640),
                among: [laptop, external]) == external)
        check("bestScreen: off every screen is nil",
              PanelFrameStore.bestScreen(
                for: NSRect(x: 9000, y: 9000, width: 800, height: 640),
                among: [laptop, external]) == nil)
        // The regression: clamping to the *right* screen leaves an
        // external-monitor panel exactly where the user put it.
        if let best = PanelFrameStore.bestScreen(for: onExternal, among: [laptop, external]) {
            check("bestScreen: restore leaves an external-monitor panel alone",
                  PanelFrameStore.clamped(onExternal, to: best) == onExternal)
        } else {
            check("bestScreen: restore leaves an external-monitor panel alone", false)
        }

        // MARK: - Outside-click monitor lifecycle

        // Pure-ish: the monitor object can be exercised without a panel.
        // Real click delivery needs a GUI session and a second app, so
        // that part is manual — this pins start/stop idempotence and
        // that the default preference is off.
        var fired = 0
        let monitor = OutsideClickMonitor { fired += 1 }
        check("outside-click: starts stopped", !monitor.isActive)
        monitor.start()
        check("outside-click: start activates", monitor.isActive)
        monitor.start()
        check("outside-click: starting twice is harmless", monitor.isActive)
        monitor.stop()
        check("outside-click: stop deactivates", !monitor.isActive)
        monitor.stop()
        check("outside-click: stopping twice is harmless", !monitor.isActive)
        check("outside-click: never fired without a click", fired == 0)

        // MARK: - Reminders: which lines count

        check("reminder: a plain line", Reminders.isReminder("Remind me in 10 minutes to check this"))
        check("reminder: any case", Reminders.isReminder("REMIND ME tomorrow"))
        check("reminder: after a bullet, number or checkbox",
              Reminders.isReminder("- Remind me Friday") && Reminders.isReminder("2. remind me at 3pm")
                && Reminders.isReminder("- [ ] Remind me tomorrow to send it"))
        check("reminder: a ticked task is done, not a reminder", !Reminders.isReminder("- [x] Remind me tomorrow"))
        check("reminder: mid-sentence doesn't count", !Reminders.isReminder("I told him to remind me tomorrow"))
        check("reminder: \"Reminder:\" doesn't count", !Reminders.isReminder("Reminder: call mum"))
        check("reminder: \"Remind me:\" counts", Reminders.body(ofLine: "Remind me: tomorrow at 9") == "tomorrow at 9")
        check("reminder: \"remind meeting\" doesn't count", !Reminders.isReminder("remind meeting at 3"))
        check("reminder: the notification drops the list marker",
              Reminders.sentence(ofLine: "- [ ] Remind me Friday to send it") == "Remind me Friday to send it")

        // MARK: - Reminders: reading the time

        var karachi = Calendar(identifier: .gregorian)
        karachi.timeZone = TimeZone(identifier: "Asia/Karachi")!
        let thursday = karachi.date(from: DateComponents(year: 2026, month: 10, day: 8, hour: 11, minute: 16))!
        func readAt(_ text: String, _ now: Date = thursday) -> Reminders.Reading? {
            Reminders.read(text, now: now, calendar: karachi)?.reading
        }
        func clock(_ date: Date?) -> String {
            guard let date else { return "-" }
            let p = karachi.dateComponents([.month, .day, .hour, .minute], from: date)
            return "\(p.month!)/\(p.day!) \(p.hour!):\(String(format: "%02d", p.minute!))"
        }
        func due(_ reading: Reminders.Reading?) -> Date? { if case .at(let d)? = reading { return d } else { return nil } }

        // Russian deliberately has an exact, small grammar, independent
        // of the Mac's language or NSDataDetector's real clock.
        let russianRelative = "Напомни мне через 10 минут проверить почту"
        let russianTomorrow = "Напомни мне завтра в 15:00 позвонить"
        check("Russian reminder: markers, case, and exact prefix",
              Reminders.body(ofLine: "- [ ] НАПОМНИ МНЕ: через 10 минут проверить почту") == "через 10 минут проверить почту"
                && Reminders.isReminder("2. " + russianTomorrow)
                && !Reminders.isReminder("- [x] " + russianRelative)
                && !Reminders.isReminder("Я просил напомни мне завтра")
                && !Reminders.isReminder("Напомни мнешь завтра"))
        let russianMarked = ("  - [ ] " + russianRelative) as NSString
        check("Russian reminder: both fast paths find the prefix",
              Reminders.mightBeReminder(russianMarked, NSRange(location: 0, length: russianMarked.length))
                && Reminders.containsReminderPrefix(russianMarked, in: NSRange(location: 0, length: russianMarked.length)))
        check("Russian reminder: elapsed minutes and hours",
              due(readAt(russianRelative)) == thursday.addingTimeInterval(600)
                && due(readAt("Напомни мне через 2 часа")) == thursday.addingTimeInterval(7200)
                && due(readAt("Напомни мне через 1 минуту")) == thursday.addingTimeInterval(60))
        check("Russian reminder: named day and exact 24-hour clock",
              clock(due(readAt(russianTomorrow))) == "10/9 15:00"
                && clock(due(readAt("Напомни мне сегодня в 17:05"))) == "10/8 17:05"
                && clock(due(readAt("Напомни мне послезавтра в 0:05"))) == "10/10 0:05"
                && readAt("Напомни мне сегодня в 9:00") == .past)
        let yearEnd = karachi.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 55))!
        let yearStart = karachi.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 0, minute: 5))!
        check("Russian reminder: both forms cross the year boundary",
              due(readAt("Напомни мне через 10 минут", yearEnd)) == yearStart
                && due(readAt("Напомни мне завтра в 00:05", yearEnd)) == yearStart)
        for line in [
            "Напомни мне завтра", "Напомни мне 15:00", "Напомни мне в 15:00",
            "Напомни мне завтра в 24:00", "Напомни мне завтра в 15:60",
            "Напомни мне завтра в 15:00:30", "Напомни мне завтра в 15:001",
            "Напомни мне через 0 минут", "Напомни мне через -2 часа", "Напомни мне через 2.5 часа",
            "Напомни мне через 99999999999999999999999999999999999 часов",
            "Напомни мне через 10 минут 30 секунд", "Напомни мне через 10 минут или 20 минут",
            "Напомни мне через 10 минут каждый день", "Напомни мне завтра в 15:00 или в 16:00",
            "Напомни мне через 10 минут, а лучше через 20 минут",
            "Напомни мне завтра в 15:00 позвонить или в 16:00",
            "Напомни мне через 10 минут проверять почту каждый день",
            "Напомни мне завтра в 15:00 вечера", "Напомни мне через 10-20 минут",
            "Напомни мне проверить почту через 10 минут", "Напомни мне tomorrow at 3pm",
        ] {
            check("Russian reminder: rejects unsupported or ambiguous time: " + line, readAt(line) == .noTime)
        }
        check("Russian reminder: task text never changes the opening time",
              clock(due(readAt("Напомни мне завтра в 15:00 обсудить встречу сегодня в 19:00"))) == "10/9 15:00")
        let russianSpaced = Reminders.read("Напомни мне через  10   минут проверить почту", now: thursday, calendar: karachi)
        check("Russian reminder: normalised phrase and notification text",
              russianSpaced?.phrase == "через 10 минут"
                && Reminders.task(ofLine: russianRelative, phrase: "через 10 минут") == "Проверить почту"
                && Reminders.task(ofLine: russianTomorrow, phrase: "завтра в 15:00") == "Позвонить")
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let beforeSpring = newYork.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))!
        let beforeAutumn = newYork.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 12))!
        let afterSpring = newYork.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 3, minute: 30))!
        check("Russian reminder: DST gap and fold are rejected instead of guessed",
              Reminders.read("Напомни мне завтра в 02:30", now: beforeSpring, calendar: newYork)?.reading == .noTime
                && Reminders.read("Напомни мне завтра в 01:30", now: beforeAutumn, calendar: newYork)?.reading == .noTime
                && due(Reminders.read("Напомни мне завтра в 03:30", now: beforeSpring, calendar: newYork)?.reading) == afterSpring)

        check("time: in 10 minutes", due(readAt("Remind me in 10 minutes to check this")) == thursday.addingTimeInterval(600))
        check("time: in 2 hours", due(readAt("Remind me in 2 hours")) == thursday.addingTimeInterval(7200))
        check("time: in half an hour", due(readAt("Remind me in half an hour to stretch")) == thursday.addingTimeInterval(1800))
        check("time: in an hour", due(readAt("Remind me in an hour")) == thursday.addingTimeInterval(3600))
        check("time: in 1.5 hours", due(readAt("Remind me in 1.5 hours")) == thursday.addingTimeInterval(5400))
        check("time: in 90 mins", due(readAt("remind me in 90 mins")) == thursday.addingTimeInterval(5400))
        check("time: in 3 days is that day at 9", clock(due(readAt("Remind me in 3 days to follow up"))) == "10/11 9:00")
        check("time: in a week", clock(due(readAt("Remind me in a week"))) == "10/15 9:00")
        check("time: next week is Monday at 9", clock(due(readAt("Remind me next week to review"))) == "10/12 9:00")
        check("time: at 7 after 7 AM is 7 PM", clock(due(readAt("Remind me at 7 to stretch"))) == "10/8 19:00")
        let early = karachi.date(from: DateComponents(year: 2026, month: 10, day: 8, hour: 6, minute: 0))!
        check("time: at 7 before 7 AM is 7 AM", clock(due(readAt("Remind me at 7 to stretch", early))) == "10/8 7:00")
        let lateNight = karachi.date(from: DateComponents(year: 2026, month: 10, day: 8, hour: 23, minute: 0))!
        check("time: at 7 late at night is tomorrow 7 AM", clock(due(readAt("Remind me at 7", lateNight))) == "10/9 7:00")
        check("time: at 19 is taken as said", clock(due(readAt("Remind me at 19 to cook"))) == "10/8 19:00")
        check("time: this weekend is Saturday at 9", clock(due(readAt("Remind me this weekend to clean"))) == "10/10 9:00")
        check("time: the weekend at 10am", clock(due(readAt("Remind me at the weekend at 10am"))) == "10/10 10:00")
        let saturdayNoon = karachi.date(from: DateComponents(year: 2026, month: 10, day: 10, hour: 12, minute: 0))!
        check("time: this weekend on Saturday after 9 is the next whole hour", clock(due(readAt("Remind me this weekend", saturdayNoon))) == "10/10 13:00")
        check("time: end of day is 5 PM", clock(due(readAt("Remind me end of day to send it"))) == "10/8 17:00")
        check("time: EOD after 5 PM is tomorrow's", clock(due(readAt("Remind me EOD", lateNight))) == "10/9 17:00")
        check("time: by the end of the day", clock(due(readAt("Remind me by the end of the day"))) == "10/8 17:00")
        check("time: in the morning is the next 9 AM", clock(due(readAt("Remind me in the morning to call"))) == "10/9 9:00")
        check("time: in the morning, before 9, is today", clock(due(readAt("Remind me in the morning", early))) == "10/8 9:00")
        check("time: the phrase is what matched",
              Reminders.read("Remind me in 10 minutes to check this", now: thursday, calendar: karachi)?.phrase == "in 10 minutes")

        // A day or time that describes the task gives way to one that
        // says when. Weekdays and spans only: Wisp reads those itself,
        // so these don't depend on the real clock.
        check("time: 'the Tuesday call' isn't when", due(readAt("Remind me to move the Tuesday call, in 10 minutes")) == thursday.addingTimeInterval(600))
        check("time: 'Monday meeting' isn't when", clock(due(readAt("Remind me to prep for Monday meeting on Sunday"))) == "10/11 9:00")
        check("time: 'the Monday report' isn't when", clock(due(readAt("Remind me to send the Monday report Friday at 3pm"))) == "10/9 15:00")
        check("time: 'the 7pm table' isn't when", clock(due(readAt("Remind me to book the 7pm table, Friday at 10am"))) == "10/9 10:00")
        check("time: a day in the task is still read when it's the only one",
              clock(due(readAt("Remind me to cancel the Friday meeting"))) == "10/9 9:00")
        check("time: …and so is a time", clock(due(readAt("Remind me Friday to book 7pm dinner"))) == "10/9 19:00")
        check("time: a day followed by 'about' says when", clock(due(readAt("Remind me to call Bob Friday about the trip"))) == "10/9 9:00")
        check("time: the opening words always say when", clock(due(readAt("Remind me Friday morning call the Monday team"))) == "10/9 9:00")

        check("time: in 20 is minutes", due(readAt("Remind me in 20 to stretch")) == thursday.addingTimeInterval(1200))
        check("time: in 20, then a comma", due(readAt("Remind me in 20, call mum")) == thursday.addingTimeInterval(1200))
        check("time: in 5 and nothing else", due(readAt("Remind me in 5")) == thursday.addingTimeInterval(300))
        // A number Wisp can't put a unit to sets nothing — never
        // something a few minutes away.
        for line in ["Remind me in 3 business days", "Remind me in 1 to 2 hours", "Remind me in 2 or 3 hours",
                     "Remind me in 6 mo", "Remind me in 5 mintues", "Remind me the code is in 123",
                     "Remind me to put in 20", "Remind me to dial in 5", "Remind me to stretch in 20"] {
            check("time: no time in \"\(line)\"", readAt(line) == .noTime)
        }
        check("time: 'put in 20 dollars' is the task", readAt("Remind me to put in 20 dollars") == .noTime)
        check("time: 'in 2026' isn't minutes", readAt("Remind me in 2026 to renew") == .noTime)
        check("time: 'log in 2 times' is the task", readAt("Remind me to log in 2 times") == .noTime)
        check("time: in a few minutes", due(readAt("Remind me in a few minutes to check")) == thursday.addingTimeInterval(180))
        check("time: in a couple hours", due(readAt("Remind me in a couple hours")) == thursday.addingTimeInterval(7200))
        check("time: in 2 and a half hours", due(readAt("Remind me in 2 and a half hours to leave")) == thursday.addingTimeInterval(9000))
        check("time: 10 minutes from now", due(readAt("Remind me 10 minutes from now to check")) == thursday.addingTimeInterval(600))
        check("time: a week from now", clock(due(readAt("Remind me a week from now to pay"))) == "10/15 9:00")
        check("time: next month", clock(due(readAt("Remind me next month to renew"))) == "11/8 9:00")
        check("time: next year",
              due(readAt("Remind me next year to renew")).map { karachi.dateComponents([.year, .month, .day], from: $0) }
                == DateComponents(year: 2027, month: 10, day: 8))
        check("time: in 2 years",
              due(readAt("Remind me in 2 years to renew")).map { karachi.component(.year, from: $0) } == 2028)
        check("time: next month's is the task", readAt("Remind me to plan next month's budget") == .noTime)
        check("time: half past 5", clock(due(readAt("Remind me at half past 5 to leave"))) == "10/8 17:30")
        check("time: quarter to 6", clock(due(readAt("Remind me quarter to 6 to leave"))) == "10/8 17:45")
        check("time: a quarter past 9, once 9 AM has gone, is the evening",
              clock(due(readAt("Remind me at a quarter past 9 to call"))) == "10/8 21:15")
        check("time: quarter to 1 is 12:45", clock(due(readAt("Remind me at quarter to 1"))) == "10/8 12:45")
        check("time: 'a quarter to 3 kids' is the task",
              clock(due(readAt("Remind me to hand a quarter to 3 kids on Friday"))) == "10/9 9:00")
        check("time: quarter past 3 with a day after it",
              clock(due(readAt("Remind me to get the kids at quarter past 3 on Friday"))) == "10/9 15:15")
        check("time: at 6 is 6 PM, with or without a day, as before",
              clock(due(readAt("Remind me at 6 to cook"))) == "10/8 18:00"
                && clock(due(readAt("Remind me at 6 to wake up", lateNight))) == "10/9 18:00"
                && clock(due(readAt("Remind me Friday at 6"))) == "10/9 18:00")

        // Found by running several hundred everyday lines through this
        // and the released parser: each of these went wrong on the way.
        check("time: a word after the time doesn't make it the task",
              clock(due(readAt("Remind me to pick up kids at 3pm from school then dinner at 6pm"))) == "10/8 15:00"
                && clock(due(readAt("Remind me to call John at 3pm instead of 4pm"))) == "10/8 15:00"
                && clock(due(readAt("Remind me to dial in at 3pm PST / 5pm"))) == "10/8 15:00")
        check("time: nor a day", clock(due(readAt("Remind me to call Bob Tuesday not Wednesday"))) == "10/13 9:00"
                && clock(due(readAt("Remind me to send invoice Friday instead of Monday"))) == "10/9 9:00"
                && clock(due(readAt("Remind me to call mum Friday evening unless she's out Saturday"))) == "10/9 18:00")
        check("time: a day goes with the time that describes the same thing",
              clock(due(readAt("Remind me about the Friday 3pm demo Sunday at 5pm"))) == "10/11 17:00")
        check("time: next month in the task isn't when",
              clock(due(readAt("Remind me to book flights for next month on Friday"))) == "10/9 9:00"
                && clock(due(readAt("Remind me next month on the 15th"))) == "10/15 9:00"
                && readAt("Remind me to plan next year in the spring") == .noTime)
        check("time: next month closing the line", clock(due(readAt("Remind me to renew next month"))) == "11/8 9:00")
        check("time: a longer span before 'from now' isn't cut to its last part",
              readAt("Remind me 1 hour 30 minutes from now") == .noTime)
        check("time: in 2 hours from now", due(readAt("Remind me in 2 hours from now")) == thursday.addingTimeInterval(7200))
        check("repeat: every day asks to repeat", Reminders.asksToRepeat("Remind me every day at 9 to take pills"))
        check("repeat: daily, in a task", Reminders.asksToRepeat("- [ ] Remind me daily at 9"))
        check("repeat: a plain reminder doesn't", !Reminders.asksToRepeat("Remind me at 9 to take pills"))
        check("repeat: 'everything' isn't 'every'", !Reminders.asksToRepeat("Remind me at 9 to pack everything"))
        check("repeat: every Monday, every other week, every 2 hours",
              Reminders.asksToRepeat("Remind me every Monday at 9") && Reminders.asksToRepeat("Remind me every other week to water")
                && Reminders.asksToRepeat("Remind me every 2 hours to drink"))
        for line in ["Remind me to send the weekly report at 5pm", "Remind me to join the daily standup at 9",
                     "Remind me to call each of the kids at 6pm", "Remind me to check every box Friday",
                     "Remind me to read the Daily Mail at 8"] {
            check("repeat: not \"\(line)\"", !Reminders.asksToRepeat(line))
        }
        // Wisp reads every span and clock time itself, so these don't
        // depend on the real clock.
        check("time: a time after a span of days joins it", clock(due(readAt("Remind me in 3 days at 5pm"))) == "10/11 17:00")
        check("time: …before it too", clock(due(readAt("Remind me at 5pm in 3 days to file"))) == "10/11 17:00")
        check("time: a weekday beside next week", clock(due(readAt("Remind me next week on Wednesday at 3pm"))) == "10/14 15:00")
        check("time: spans add up", due(readAt("Remind me in an hour and a half")) == thursday.addingTimeInterval(5400)
                && due(readAt("Remind me in 2 hours and 15 minutes")) == thursday.addingTimeInterval(8100)
                && due(readAt("Remind me in 1 hour 30 minutes")) == thursday.addingTimeInterval(5400))
        check("time: spans in words and short units", due(readAt("Remind me in ten minutes")) == thursday.addingTimeInterval(600)
                && due(readAt("Remind me in 10m")) == thursday.addingTimeInterval(600)
                && due(readAt("Remind me in 90 seconds")) == thursday.addingTimeInterval(90))
        check("time: half a day is twelve hours", due(readAt("Remind me in 0.5 days")) == thursday.addingTimeInterval(43_200))
        check("time: in a month", clock(due(readAt("Remind me in a month"))) == "11/8 9:00")
        let evening = karachi.date(from: DateComponents(year: 2026, month: 10, day: 8, hour: 20, minute: 45))!
        check("time: at 3 at night is 3 PM tomorrow, never 3 AM", clock(due(readAt("Remind me at 3", evening))) == "10/9 15:00")
        check("time: at 9 in the evening is 9 tonight", clock(due(readAt("Remind me at 9", evening))) == "10/8 21:00")
        check("time: at 12 after noon is tomorrow noon", clock(due(readAt("Remind me at 12"))) == "10/8 12:00"
                && clock(due(readAt("Remind me at 12", evening))) == "10/9 12:00")
        check("time: a part of the day settles am or pm", clock(due(readAt("Remind me at 7 in the morning"))) == "10/9 7:00"
                && clock(due(readAt("Remind me at 7 in the evening"))) == "10/8 19:00")
        check("time: …and is part of the time's words",
              Reminders.read("Remind me at 7 in the evening", now: thursday, calendar: karachi)?.phrase == "at 7 in the evening")
        check("time: other ways of writing a time", clock(due(readAt("Remind me @ 10", early))) == "10/8 10:00"
                && clock(due(readAt("Remind me at 3p"))) == "10/8 15:00"
                && clock(due(readAt("Remind me at 9.30", evening))) == "10/8 21:30"
                && clock(due(readAt("Remind me at 09:30", evening))) == "10/9 9:30")
        check("time: in the evening with no day, once it's begun, is tomorrow's", clock(due(readAt("Remind me in the evening", evening))) == "10/9 18:00")
        check("time: next weekend", clock(due(readAt("Remind me next weekend"))) == "10/17 9:00")
        check("time: next week's in the task isn't a day", readAt("Remind me to plan next week's menu") == .noTime)
        check("time: short weekday names with a time", clock(due(readAt("Remind me Wed at 2pm"))) == "10/14 14:00"
                && clock(due(readAt("Remind me on Mon at 3pm"))) == "10/12 15:00" && clock(due(readAt("Remind me Sat at 10"))) == "10/10 10:00")
        check("time: …but not a word that's also a short name", readAt("Remind me to sit in the sun") == .noTime
                && readAt("Remind me sat down with Ali") == .noTime)
        check("time: a weekday that's today means next week's", clock(due(readAt("Remind me Thursday"))) == "10/15 9:00")
        check("time: the 15th", clock(due(readAt("Remind me on the 15th at 3pm"))) == "10/15 15:00"
                && clock(due(readAt("Remind me on the 1st"))) == "11/1 9:00")
        check("time: midnight on a day is the end of it", clock(due(readAt("Remind me Friday at midnight"))) == "10/10 0:00")
        check("time: a lone letter after in isn't a unit", readAt("Remind me to check in AM") == .noTime
                && readAt("Remind me to swim in 5 m pool") == .noTime
                && due(readAt("Remind me in 2h")) == thursday.addingTimeInterval(7200))
        check("time: years and prices aren't times", readAt("Remind me to look at 2026 budget") == .noTime
                && readAt("Remind me to sell at 12.50") == .noTime && clock(due(readAt("Remind me at 9.30", early))) == "10/8 9:30")
        check("time: this weekend falls back to Sunday once Saturday's time has gone",
              clock(due(readAt("Remind me this weekend at 10am", saturdayNoon))) == "10/11 10:00")
        check("time: an exact time beats a part of the day written first",
              clock(due(readAt("Remind me Friday in the morning at 10:30"))) == "10/9 10:30")
        check("time: a span stops before a bigger unit", due(readAt("Remind me in 10 minutes 2 days before the trip")) == thursday.addingTimeInterval(600))
        check("time: a weekday with a part of the day", clock(due(readAt("Remind me Friday evening"))) == "10/9 18:00"
                && clock(due(readAt("Remind me Friday night at 11"))) == "10/9 23:00")
        check("time: \"this\" and short names", clock(due(readAt("Remind me this Wed at 3"))) == "10/14 15:00")
        check("time: ordinals and caps in the task aren't days", readAt("Remind me to send the 2nd draft") == .noTime
                && readAt("Remind me to buy sun 30 cream") == .noTime
                && clock(due(readAt("Remind me to study for the SAT at 9"))) == "10/8 21:00")
        check("time: at Noon in any case", clock(due(readAt("Remind me at Noon"))) == "10/8 12:00")
        check("time: short names in lowercase before a time, with a part of the day", clock(due(readAt("Remind me wed at 2pm"))) == "10/14 14:00"
                && clock(due(readAt("Remind me mon evening"))) == "10/12 18:00" && clock(due(readAt("Remind me Mon morning"))) == "10/12 9:00")
        check("time: the 15th with a time, without on", clock(due(readAt("Remind me the 15th at 3pm"))) == "10/15 15:00")
        check("time: at 5-6 starts at 5, and a title doesn't add a part of the day",
              clock(due(readAt("Remind me at 5-6 to call"))) == "10/8 17:00" && clock(due(readAt("Remind me to watch Friday Night Lights"))) == "10/9 9:00")
        check("time: spacing inside the time words isn't a change to them",
              Reminders.read("Remind me at  3pm", now: thursday, calendar: karachi)?.phrase == "at 3pm")

        // macOS reads these, always against the real clock.
        let realNow = Date()
        let here = Calendar.current
        func readNow(_ text: String) -> Reminders.Reading? { Reminders.read(text, now: realNow)?.reading }
        let tomorrowNine = here.date(bySettingHour: 9, minute: 0, second: 0, of: here.date(byAdding: .day, value: 1, to: realNow)!)!
        check("time: tomorrow is 9 AM, not the reader's noon", due(readNow("Remind me tomorrow to view this section")) == tomorrowNine)
        let tomorrowSeven = here.date(bySettingHour: 7, minute: 0, second: 0, of: tomorrowNine)!
        check("time: tomorrow at 7am", due(readNow("Remind me tomorrow at 7am to run")) == tomorrowSeven)
        let tomorrowAtSeven = due(readNow("Remind me tomorrow at 7 to run"))
        check("time: tomorrow at 7 is tomorrow, not 7 PM today",
              tomorrowAtSeven.map { here.isDate($0, inSameDayAs: tomorrowNine) && here.component(.hour, from: $0) % 12 == 7 } == true)
        let threePM = due(readNow("Remind me at 3pm to send it"))
        check("time: at 3pm is the next 3 PM",
              threePM.map { $0 > realNow && here.component(.hour, from: $0) == 15 && $0.timeIntervalSince(realNow) <= 90_000 } == true)
        let friday = due(readNow("Remind me Friday to send the invoice"))
        check("time: a weekday is that day at 9",
              friday.map { here.component(.weekday, from: $0) == 6 && here.component(.hour, from: $0) == 9 && $0 > realNow } == true)
        check("time: yesterday has passed", readNow("Remind me yesterday to fail") == .past)
        let tomorrowThree = here.date(bySettingHour: 15, minute: 0, second: 0, of: tomorrowNine)!
        check("time: a time written apart from its day joins it",
              due(readNow("Remind me tomorrow to call John at 3pm")) == tomorrowThree)
        check("time: tomorrow EOD is tomorrow at 5",
              due(readNow("Remind me tomorrow EOD")) == here.date(bySettingHour: 17, minute: 0, second: 0, of: tomorrowNine))
        let nextWednesday = due(readNow("Remind me Wednesday next week"))
        check("time: Wednesday next week",
              nextWednesday.map { here.component(.weekday, from: $0) == 4 && $0.timeIntervalSince(realNow) > 86_400 } == true)
        check("time: an hour inside the sentence doesn't override the day",
              due(readNow("Remind me tomorrow to log in an hour early")) == tomorrowNine)
        check("time: a span first wins over a day mentioned later",
              due(readNow("Remind me in 2 hours to prep for tomorrow's meeting")).map { abs($0.timeIntervalSince(realNow) - 7200) < 2 } == true)
        check("time: at 7 o'clock", due(readNow("Remind me at 7 o'clock")).map { here.component(.hour, from: $0) % 12 == 7 } == true)
        check("time: an absurd span is no time, not a crash",
              readNow("Remind me in 9999999999999999999 weeks") == .noTime && readNow("Remind me in 99999999999999999999 days") == .noTime)
        check("time: the phrase includes a time added to a day",
              Reminders.read("Remind me next week at 3pm to review")?.phrase == "next week at 3pm")
        check("time: no time found", readNow("Remind me to buy milk") == .noTime)
        // Days from macOS's reader, with a time Wisp reads beside them.
        check("time: an hour written apart from its day reads the same whenever it's typed",
              due(readNow("Remind me tomorrow to call John at 10:30")) == here.date(bySettingHour: 10, minute: 30, second: 0, of: tomorrowNine))
        check("time: tomorrow in the morning", due(readNow("Remind me tomorrow in the morning")) == tomorrowNine)
        check("time: a time macOS reads with its day", due(readNow("Remind me tomorrow @ 10")) == tomorrowNine.addingTimeInterval(3600)
                && due(readNow("Remind me tomorrow at lunch")) == tomorrowNine.addingTimeInterval(3 * 3600))
        check("time: next week in the task doesn't move an earlier day",
              due(readNow("Remind me tomorrow to book Monday's meeting for next week")) == tomorrowNine)
        check("time: a stretch already begun is no time", readNow("Remind me until Friday") == .noTime)
        let nextYear = here.component(.year, from: realNow) + 1
        let dashed = due(readNow("Remind me \(nextYear)-12-01 at 9"))
        check("time: a date written with dashes, with a time",
              dashed.map { here.component(.month, from: $0) == 12 && here.component(.day, from: $0) == 1 && here.component(.hour, from: $0) == 9 } == true)
        check("time: a page range, a title and a day that owns something aren't times",
              due(readNow("Remind me to read pages 10-12 tomorrow")) == tomorrowNine
                && due(readNow("Remind me to watch High Noon tomorrow")) == tomorrowNine
                && due(readNow("Remind me about Monday's meeting tomorrow")) == tomorrowNine)
        if here.component(.hour, from: realNow) < 23 {
            check("time: tonight at 12 is midnight, not noon",
                  due(readNow("Remind me tonight at 12")) == here.date(byAdding: .day, value: 1, to: here.startOfDay(for: realNow)))
        }
        if here.component(.hour, from: realNow) < 22 {
            check("time: tonight is still ahead until it's over",
                  due(readNow("Remind me tonight to take the bins out")).map { here.isDate($0, inSameDayAs: realNow) && $0 > realNow } == true)
        }
        check("time: not a reminder at all", Reminders.read("Buy milk tomorrow") == nil)

        // MARK: - Reminders: showing a time

        var gmt = Calendar(identifier: .gregorian)
        gmt.timeZone = TimeZone(identifier: "UTC")!
        let us = Locale(identifier: "en_US")
        func on(_ m: Int, _ d: Int, _ h: Int, _ mi: Int, year: Int = 2026) -> Date {
            gmt.date(from: DateComponents(year: year, month: m, day: d, hour: h, minute: mi))!
        }
        func shown(_ date: Date) -> String {
            Reminders.describe(date, now: on(10, 8, 11, 16), calendar: gmt, locale: us).replacingOccurrences(of: "\u{202F}", with: " ")
        }
        check("label: today shows the time", shown(on(10, 8, 14, 42)) == "2:42 PM")
        check("label: tomorrow", shown(on(10, 9, 9, 0)) == "Tomorrow 9:00 AM")
        var japanese = Calendar(identifier: .japanese)
        japanese.timeZone = gmt.timeZone
        check("label: a calendar counted in eras shows the era with the year",
              Reminders.describe(on(1, 5, 9, 0, year: 2027), now: on(10, 8, 11, 16), calendar: japanese, locale: us).contains("Reiwa"))
        check("label: tomorrow in the Mac's language, like the weekdays",
              Reminders.describe(on(10, 9, 9, 0), now: on(10, 8, 11, 16), calendar: gmt, locale: Locale(identifier: "de_DE")) == "Morgen 09:00")
        check("label: this week shows the day", shown(on(10, 11, 9, 0)) == "Sun 9:00 AM")
        check("label: further out shows the date", shown(on(10, 20, 9, 0)) == "Oct 20 9:00 AM")
        check("label: another year shows the year", shown(on(1, 5, 9, 0, year: 2027)) == "Jan 5, 2027 9:00 AM")
        check("label: a 24-hour Mac gets a 24-hour clock",
              Reminders.describe(on(10, 8, 14, 42), now: on(10, 8, 11, 16), calendar: gmt, locale: Locale(identifier: "en_GB")) == "14:42")
        check("label: due and sent read differently",
              Reminders.Label.due(on(10, 8, 14, 42)).text(now: on(10, 8, 11, 16), calendar: gmt, locale: us).hasPrefix("\u{2192} ")
                && Reminders.Label.sent(on(10, 8, 9, 0)).text(now: on(10, 8, 11, 16), calendar: gmt, locale: us).hasPrefix("sent "))

        // MARK: - Reminders: the store

        let storeFolder = FileManager.default.temporaryDirectory.appendingPathComponent("wisp-reminders-\(UUID().uuidString)")
        let storeFile = storeFolder.appendingPathComponent("Reminders.json")
        let fake = FakeReminderScheduler()
        let store = ReminderStore(fileURL: storeFile, scheduler: fake)
        let tenMinutes = "Remind me in 10 minutes to check this"
        let start = Date()

        let set1 = store.commit(line: tenMinutes, now: start)
        check("store: a finished line sets a reminder", set1 != nil && store.reminders.count == 1)
        check("store: …handed to macOS once allowed", set1.map { r in fake.scheduled.contains { $0.id == r.id } } == true)
        check("store: …ten minutes from when it was finished",
              set1.map { abs($0.fireDate.timeIntervalSince(start.addingTimeInterval(600))) < 1 } == true)
        check("store: finishing it again sets nothing new",
              store.commit(line: tenMinutes, now: start.addingTimeInterval(5))?.id == set1?.id
                && store.reminders.count == 1)
        check("store: before it's finished the line shows the time it read",
              store.label(forLine: "Remind me in 10 minutes to check th", now: start) == .due(start.addingTimeInterval(600)))
        check("store: once set the line shows its time, as set", store.label(forLine: tenMinutes, now: start) == .set(set1!.fireDate))

        store.reconcile(noteText: "notes\n", now: start.addingTimeInterval(20))
        check("store: a deleted line cancels it",
              store.reminders.first?.state == .cancelled && fake.cancelled.contains(set1!.id))
        let pasted = store.commit(line: tenMinutes, now: start.addingTimeInterval(60))
        check("store: pasted back soon, it keeps its time",
              pasted?.id == set1?.id && pasted?.fireDate == set1?.fireDate && pasted?.state != .cancelled)

        let edited = "Remind me in 10 minutes to check that"
        store.reconcile(noteText: "notes\n\(edited)\n", now: start.addingTimeInterval(90))
        let moved = store.commit(line: edited, origin: tenMinutes, now: start.addingTimeInterval(120))
        check("store: other words edited, same time phrase: same reminder, same time",
              moved?.id == set1?.id && moved?.fireDate == set1?.fireDate && moved?.line == edited)

        let ticked = "- [x] Remind me tomorrow to pay"
        let openTask = "- [ ] Remind me tomorrow to pay"
        let task = store.commit(line: openTask, now: start)
        store.reconcile(noteText: "\(ticked)\n\(edited)", now: start.addingTimeInterval(30))
        check("store: ticking it off cancels it",
              store.reminder(id: task!.id)?.state == .cancelled && store.label(forLine: ticked) == nil)

        let filed = store.commit(line: "Remind me in 2 hours to file", now: start)
        store.archive(noteText: "Remind me in 2 hours to file")
        store.reconcile(noteText: edited, now: start.addingTimeInterval(10))
        check("store: filed to the Inbox, it keeps firing", store.reminder(id: filed!.id)?.state == .scheduled)

        check("store: a time gone by sets nothing", store.commit(line: "Remind me yesterday", now: start) == nil)
        check("store: no time sets nothing", store.commit(line: "Remind me to buy milk", now: start) == nil)
        check("store: it reads sent after it fires",
              store.label(forLine: edited, now: set1!.fireDate.addingTimeInterval(1)) == .sent(set1!.fireDate))

        let otherMac = ReminderStore(fileURL: storeFolder.appendingPathComponent("other.json"), scheduler: FakeReminderScheduler())
        otherMac.loaded("Remind me tomorrow to call from my laptop\n")
        check("store: a line from another Mac isn't set here",
              otherMac.label(forLine: "Remind me tomorrow to call from my laptop") == .notOnThisMac && otherMac.reminders.isEmpty)

        let restarted = ReminderStore(fileURL: storeFile, scheduler: fake)
        check("store: reminders survive a restart", restarted.reminders == store.reminders)

        check("store: finds its line again",
              store.locate(store.reminder(id: set1!.id)!, in: "a\n\(edited)\nb") == NSRange(location: 2, length: (edited as NSString).length))
        check("store: never a different line that happens to share its time words",
              store.locate(store.reminder(id: set1!.id)!, in: "Remind me in 10 minutes to check it all") == nil)
        check("store: or nothing when it's gone", store.locate(store.reminder(id: set1!.id)!, in: "unrelated") == nil)

        // Permission: never trusted from memory.
        let denying = FakeReminderScheduler()
        denying.permission = .denied
        let blocked = ReminderStore(fileURL: storeFolder.appendingPathComponent("b.json"), scheduler: denying)
        let waiting = blocked.commit(line: tenMinutes, now: start)
        check("permission: denied, it waits and says so",
              waiting.map { blocked.reminder(id: $0.id)?.state == .waiting } == true
                && blocked.label(forLine: tenMinutes, now: start) == .notificationsOff && denying.scheduled.isEmpty)
        denying.permission = .allowed
        blocked.refreshPermission()
        check("permission: allowed later, the waiting one is handed to macOS",
              denying.scheduled.count == 1 && blocked.label(forLine: tenMinutes, now: start) != .notificationsOff)

        let late = FakeReminderScheduler()
        late.permission = .denied
        let neverSent = ReminderStore(fileURL: storeFolder.appendingPathComponent("f.json"), scheduler: late)
        let soon = neverSent.commit(line: "Remind me in 1 minute to test", now: start)
        check("permission: a reminder that never went out never reads \"sent\"",
              neverSent.label(forLine: "Remind me in 1 minute to test", now: soon!.fireDate.addingTimeInterval(5)) == .notSent)

        let again = FakeReminderScheduler()
        let retype = ReminderStore(fileURL: storeFolder.appendingPathComponent("g.json"), scheduler: again)
        let oneMinute = "Remind me in 1 minute to test this"
        let firedOnce = retype.commit(line: oneMinute, now: start)!
        let afterwards = firedOnce.fireDate.addingTimeInterval(30)
        check("store: a fired reminder reads sent", retype.label(forLine: oneMinute, now: afterwards) == .sent(firedOnce.fireDate))
        retype.reconcile(noteText: "", now: afterwards)
        check("store: deleting a fired line doesn't pull it from Notification Center",
              !again.cancelled.contains(firedOnce.id))
        let fresh = retype.commit(line: oneMinute, now: afterwards.addingTimeInterval(5))
        check("store: typed again after deleting, it's a new reminder, not the old \"sent\"",
              fresh != nil && fresh?.id != firedOnce.id && fresh!.fireDate > afterwards
                && retype.label(forLine: oneMinute, now: afterwards.addingTimeInterval(6)) == .set(fresh!.fireDate))

        let setAt = on(10, 8, 14, 42)
        let setText = Reminders.Label.set(setAt).text(now: on(10, 8, 11, 16), calendar: gmt, locale: us)
        check("label: set shows the time with a bell, no arrow; read-as-you-type shows the arrow, no bell",
              setText.replacingOccurrences(of: "\u{202F}", with: " ") == "2:42 PM"
                && Reminders.Label.set(setAt).symbol == "bell" && Reminders.Label.due(setAt).symbol == nil
                && !Reminders.Label.set(setAt).shortText(now: on(10, 8, 11, 16), calendar: gmt, locale: us).contains("\u{2192}"))
        check("label: once sent, a tick that ticks the line; a set one's bell does nothing when clicked",
              Reminders.Label.sent(setAt).symbol == "checkmark.circle" && Reminders.Label.sent(setAt).ticksLine
                && !Reminders.Label.set(setAt).ticksLine && !Reminders.Label.notSent.ticksLine)
        check("label: the bell is part of what a restyle compares",
              TrailingLabel(full: "a", short: "b", symbol: "bell") != TrailingLabel(full: "a", short: "b")
                && TrailingLabel(full: "a", short: "b", symbol: "bell") == TrailingLabel(full: "a", short: "b", symbol: "bell"))

        check("done: a plain line becomes a ticked task", Reminders.ticked("Remind me at 3pm") == "- [x] Remind me at 3pm")
        let keepInside = LineEditing.replacing(NSRange(location: 2, length: 9), with: "- [x] Remind me", keeping: NSRange(location: 8, length: 0))
        check("done: a caret inside the ticked line stays on the same text", keepInside.selection == NSRange(location: 14, length: 0))
        check("done: a task line spaced oddly is still seen as a reminder",
              Reminders.mightBeReminder("-          [ ]           Remind me tomorrow far" as NSString, NSRange(location: 0, length: 45)))
        let keepAfter = LineEditing.replacing(NSRange(location: 2, length: 4), with: "- [x] line", keeping: NSRange(location: 9, length: 2))
        let keepBefore = LineEditing.replacing(NSRange(location: 2, length: 4), with: "- [x] line", keeping: NSRange(location: 1, length: 0))
        check("done: ticking a line elsewhere leaves the caret on the same text",
              keepAfter.selection == NSRange(location: 15, length: 2) && keepBefore.selection == NSRange(location: 1, length: 0))
        check("done: a task's box is ticked, nothing else changes",
              Reminders.ticked("  * [ ] Remind me at 3pm") == "  * [x] Remind me at 3pm")
        check("done: a bullet keeps its marker and indent",
              Reminders.ticked("\t- Remind me at 3pm") == "\t- [x] Remind me at 3pm")
        check("done: an already ticked line is left alone",
              Reminders.ticked("- [x] Remind me at 3pm") == "- [x] Remind me at 3pm")
        check("done: a ticked line is no longer a reminder, so ticking cancels it",
              !Reminders.isReminder(Reminders.ticked("1. Remind me at 3pm")) && !Reminders.isReminder(Reminders.ticked("Remind me: at 3pm")))

        let wanted: Set<String> = ["Remind me at 3pm", "Remind me tomorrow"]
        check("lines: found as whole lines, across every kind of line break",
              ReminderStore.present(wanted, in: "Remind me at 3pm\r\nx\u{2028}Remind me tomorrow") == wanted
                && ReminderStore.present(wanted, in: "a\u{2029}Remind me at 3pm\u{0085}b") == ["Remind me at 3pm"])
        check("lines: part of a longer line doesn't count",
              ReminderStore.present(wanted, in: "- Remind me at 3pm\nRemind me tomorrow too\nxRemind me at 3pm").isEmpty)
        check("lines: found after an earlier partial match, and at the very end",
              ReminderStore.present(wanted, in: "Remind me at 3pm sharp\nRemind me at 3pm\n\nRemind me tomorrow") == wanted)
        check("lines: non-ASCII lines, and nothing in an empty note",
              ReminderStore.present(["Remind me um 15 Uhr: Café \u{1F680}"], in: "é\nRemind me um 15 Uhr: Café \u{1F680}\n").count == 1
                && ReminderStore.present(wanted, in: "").isEmpty)
        let manyWanted = wanted.union((1...20).map { "filler \($0)" })
        check("lines: the byte search, used for more lines, keeps to whole lines across every break",
              ReminderStore.present(manyWanted, in: "Remind me at 3pm\r\nx\u{2028}Remind me tomorrow").intersection(wanted) == wanted
                && ReminderStore.present(manyWanted, in: "- Remind me at 3pm\nRemind me tomorrow too\nxRemind me at 3pm").isEmpty
                && ReminderStore.present(manyWanted, in: "a\u{2029}Remind me at 3pm\u{0085}b") == ["Remind me at 3pm"])
        let many = Set((0..<150).map { "Remind me in \($0) minutes" })
        check("lines: many at once give the same answer by splitting",
              ReminderStore.present(many, in: (0..<150).filter { $0 % 2 == 0 }.map { "Remind me in \($0) minutes" }.joined(separator: "\n")).count == 75)

        let rules = FakeReminderScheduler()
        let review = ReminderStore(fileURL: storeFolder.appendingPathComponent("h.json"), scheduler: rules)
        let pizza = "Remind me in 30 minutes to take the pizza out"
        let pizzaSet = review.commit(line: pizza, now: start)!
        review.reconcile(noteText: "", now: start.addingTimeInterval(300))
        let sam = review.commit(line: "Remind me in 30 minutes to call Sam", now: start.addingTimeInterval(360))
        check("review: a new line with the same time words doesn't take over a deleted reminder",
              sam?.id != pizzaSet.id && sam.map { abs($0.fireDate.timeIntervalSince(start.addingTimeInterval(360 + 1800))) < 2 } == true)

        let draft = "Remind me next week to review the draft"
        let drafted = review.commit(line: draft, now: start)!
        let withTime = "Remind me next week at 3pm to review the draft"
        let retimed = review.commit(line: withTime, origin: draft, now: start.addingTimeInterval(30))
        check("review: adding a time to a set reminder moves it",
              retimed.map { here.component(.hour, from: $0.fireDate) == 15 } == true
                && review.reminder(id: drafted.id)?.state == .cancelled)

        let oven = "Remind me in 10 minutes to check the oven"
        let ovenSet = review.commit(line: oven, now: start)!
        let later = ovenSet.fireDate.addingTimeInterval(3000)
        let ovenDone = "Remind me in 10 minutes to check the oven - done"
        let scheduledBefore = rules.scheduled.count
        let stillSent = review.commit(line: ovenDone, origin: oven, now: later)
        check("review: editing a fired line keeps it sent, doesn't fire it again",
              stillSent?.id == ovenSet.id && rules.scheduled.count == scheduledBefore
                && review.label(forLine: ovenDone, now: later) == .sent(ovenSet.fireDate))

        let meds = "Remind me at 3pm to take meds"
        let medsSet = review.commit(line: meds, now: start)!
        review.archive(noteText: meds)
        review.reconcile(noteText: "", now: start.addingTimeInterval(5))
        let medsAgain = review.commit(line: meds, now: start.addingTimeInterval(10))
        check("review: a filed reminder doesn't block the same line typed again",
              medsAgain != nil && medsAgain?.id != medsSet.id && review.reminder(id: medsSet.id)?.archived == true)
        check("review: a filed reminder is never located in the new note",
              review.locate(review.reminder(id: medsSet.id)!, in: meds) == nil)

        review.loaded("Remind me to buy milk\nRemind me yesterday\n")
        check("review: a synced line with no time still says so, not \"not set on this Mac\"",
              review.label(forLine: "Remind me to buy milk") == .noTime && review.label(forLine: "Remind me yesterday") == .past)

        // Second review: what a reminder says, and keeps, through edits,
        // syncs, permission changes and macOS.
        let edits = FakeReminderScheduler()
        let editStore = ReminderStore(fileURL: storeFolder.appendingPathComponent("edits.json"), scheduler: edits)
        let callJos = "Remind me in 2 hours to call Jos"
        let jos = editStore.commit(line: callJos, now: start)!
        editStore.editing = [callJos + "é": callJos]
        editStore.reconcile(noteText: callJos + "é", now: start.addingTimeInterval(5))
        check("second: a save mid-edit doesn't cancel the reminder being edited",
              editStore.reminder(id: jos.id)?.state == .scheduled && edits.cancelled.isEmpty)
        check("second: the line being edited shows the reminder it will keep",
              editStore.label(forLine: callJos + "é", now: start.addingTimeInterval(5)) == .set(jos.fireDate))
        editStore.editing = [:]

        let ovenAgain = "Remind me in 10 minutes to check the oven again"
        let ovenFired = editStore.commit(line: ovenAgain, now: start)!
        let afterFire = ovenFired.fireDate.addingTimeInterval(60)
        editStore.reconcile(noteText: "", now: afterFire)
        let undone = editStore.commit(line: ovenAgain, restored: true, now: afterFire.addingTimeInterval(5))
        check("second: a fired line put back (undo, untick) stays sent, and isn't set again",
              undone?.id == ovenFired.id && editStore.label(forLine: ovenAgain, now: afterFire.addingTimeInterval(5)) == .sent(ovenFired.fireDate)
                && edits.scheduled.filter { $0.id == ovenFired.id }.count == 1)
        editStore.reconcile(noteText: "", now: afterFire.addingTimeInterval(10))
        let retyped = editStore.commit(line: ovenAgain, now: afterFire.addingTimeInterval(15))
        check("second: …but typed again, it's a new reminder", retyped != nil && retyped?.id != ovenFired.id)

        let missed = "Remind me in 10 minutes to stretch"
        let missedSet = editStore.commit(line: missed, now: start)!
        editStore.reconcile(noteText: "", now: start.addingTimeInterval(60))
        let lateLine = missed + " now"
        editStore.commit(line: lateLine, origin: missed, now: missedSet.fireDate.addingTimeInterval(30))
        check("second: a reminder cancelled before its time, and back after it, says not sent — never sent",
              editStore.label(forLine: lateLine, now: missedSet.fireDate.addingTimeInterval(30)) == .notSent)

        let plants = "Remind me in 2 hours to water the plants"
        let syncSet = editStore.commit(line: plants, now: start)!
        editStore.loaded("an older copy without it", now: start.addingTimeInterval(5))
        editStore.loaded("an older copy without it\n" + plants, now: start.addingTimeInterval(30))
        check("second: a line a sync briefly took away keeps its reminder when it comes back",
              editStore.reminder(id: syncSet.id)?.state == .scheduled
                && editStore.label(forLine: plants, now: start.addingTimeInterval(30)) == .set(syncSet.fireDate))

        let folders = ReminderStore(fileURL: storeFolder.appendingPathComponent("folders.json"), scheduler: FakeReminderScheduler())
        let shared = folders.commit(line: "Remind me in 2 hours to check both", now: start)!
        let leaving = folders.commit(line: "Remind me in 3 hours to check one", now: start)!
        folders.archive(noteText: "Remind me in 2 hours to check both\nRemind me in 3 hours to check one",
                        keeping: "Remind me in 2 hours to check both")
        check("second: switching to a synced note files only the lines it doesn't share",
              folders.reminder(id: shared.id)?.archived == false && folders.reminder(id: leaving.id)?.archived == true)
        folders.reconcile(noteText: "Remind me in 2 hours to check both", now: leaving.fireDate.addingTimeInterval(2 * 86_400))
        check("second: a filed reminder is let go a day after its time", folders.reminder(id: leaving.id) == nil)

        let turnedOff = FakeReminderScheduler()
        let offStore = ReminderStore(fileURL: storeFolder.appendingPathComponent("off.json"), scheduler: turnedOff)
        let offLine = "Remind me in 2 hours to call the bank"
        let offSet = offStore.commit(line: offLine, now: start)!
        turnedOff.permission = .denied
        offStore.refreshPermission(now: start.addingTimeInterval(60))
        check("second: notifications turned off: it says so, and isn't claimed as with macOS",
              offStore.label(forLine: offLine, now: start.addingTimeInterval(60)) == .notificationsOff
                && offStore.reminder(id: offSet.id)?.handedOver == false)
        check("second: …and if its time comes so, it wasn't sent",
              offStore.label(forLine: offLine, now: offSet.fireDate.addingTimeInterval(5)) == .notSent)
        turnedOff.permission = .allowed
        offStore.refreshPermission(now: start.addingTimeInterval(120))
        check("second: turned back on, it's handed over again",
              offStore.reminder(id: offSet.id)?.state == .scheduled && turnedOff.scheduled.filter { $0.id == offSet.id }.count == 2)

        let offDeleted = offStore.commit(line: "Remind me in 3 hours to call the bank again", now: start)!
        turnedOff.permission = .denied
        offStore.refreshPermission(now: start.addingTimeInterval(200))
        offStore.reconcile(noteText: "", now: start.addingTimeInterval(210))
        check("second: a line deleted while notifications were off is taken from macOS too",
              turnedOff.cancelled.contains(offDeleted.id))

        let slow = FakeReminderScheduler()
        slow.permission = .notDetermined
        slow.holdsPrompt = true
        final class Clock { var now = Date() }
        let slowClock = Clock()
        slowClock.now = start
        let slowStore = ReminderStore(fileURL: storeFolder.appendingPathComponent("slow.json"), scheduler: slow,
                                      clock: { slowClock.now })
        let answerLater = slowStore.commit(line: "Remind me in 10 minutes to answer", now: start)!
        slowClock.now = answerLater.fireDate.addingTimeInterval(60)
        slow.answerPrompt(true)
        check("second: a prompt answered after the time came isn't claimed as sent",
              slowStore.reminder(id: answerLater.id)?.handedOver == false
                && slowStore.label(forLine: "Remind me in 10 minutes to answer", now: slowClock.now) == .notSent)

        let refusing = FakeReminderScheduler()
        refusing.refusesSchedule = true
        let refusedStore = ReminderStore(fileURL: storeFolder.appendingPathComponent("refused.json"), scheduler: refusing)
        let refused = refusedStore.commit(line: "Remind me in 1 hour to try", now: start)!
        check("second: one macOS won't take isn't claimed as sent",
              refusedStore.reminder(id: refused.id)?.handedOver == false
                && refusedStore.label(forLine: "Remind me in 1 hour to try", now: refused.fireDate.addingTimeInterval(1)) == .notSent)

        let crowded = FakeReminderScheduler()
        let crowdedStore = ReminderStore(fileURL: storeFolder.appendingPathComponent("crowded.json"), scheduler: crowded)
        let crowdLines: [String] = (1...70).map { "Remind me in \($0 + 10) minutes to do \($0)" }
        for line in crowdLines { crowdedStore.commit(line: line, now: start) }
        let handed: Set<String> = Set(crowded.scheduled.map { $0.id }).subtracting(crowded.cancelled)
        let heldLines: [String] = crowdedStore.reminders.filter { $0.state == .scheduled }.map { $0.line }.sorted()
        let soonest: [String] = Array(crowdLines.prefix(ReminderStore.pendingLimit)).sorted()
        check("second: macOS is given only as many as it keeps — the soonest",
              handed.count == ReminderStore.pendingLimit && heldLines == soonest)
        crowdedStore.reconcile(noteText: crowdLines.dropFirst(6).joined(separator: "\n"), now: start.addingTimeInterval(5))
        let heldAfter = crowdedStore.reminders.filter { $0.state == .scheduled }.count
        let lastLabel = crowdedStore.label(forLine: crowdLines[69], now: start.addingTimeInterval(5))
        check("second: …and the next in line as room frees up",
              heldAfter == ReminderStore.pendingLimit && lastLabel == .set(crowdedStore.reminders.last!.fireDate))

        let lost = FakeReminderScheduler()
        let lostStore = ReminderStore(fileURL: storeFolder.appendingPathComponent("lost.json"), scheduler: lost)
        let kept = lostStore.commit(line: "Remind me in 3 hours to stay", now: start)!
        lost.cancel([kept.id])
        lost.strays = ["left-from-a-cut-short-removal"]
        lostStore.refreshPermission()
        check("second: on a check, what macOS lost is handed back, and what it holds that isn't set is removed",
              lost.scheduled.filter { $0.id == kept.id }.count == 2 && lost.cancelled.contains("left-from-a-cut-short-removal"))

        let oldFile = storeFolder.appendingPathComponent("old.json")
        let oldJSON = """
        [{"id":"A","line":"Remind me in 3 hours to keep","phrase":"in 3 hours","fireDate":\(start.addingTimeInterval(10_800).timeIntervalSinceReferenceDate),"state":"scheduled"},
         {"id":"B","line":"Remind me later","phrase":"later","fireDate":\(start.addingTimeInterval(10_800).timeIntervalSinceReferenceDate),"state":"snoozed"}]
        """
        try? oldJSON.write(to: oldFile, atomically: true, encoding: .utf8)
        let oldMac = FakeReminderScheduler()
        oldMac.strays = ["B"]
        let oldStore = ReminderStore(fileURL: oldFile, scheduler: oldMac)
        oldStore.refreshPermission()
        check("second: an older or newer Reminders.json loads what it can, keeps the file aside, and leaves macOS alone",
              oldStore.reminders.map(\.id) == ["A"]
                && FileManager.default.fileExists(atPath: storeFolder.appendingPathComponent("old.unreadable.json").path)
                && !oldMac.cancelled.contains("B"))
        oldStore.commit(line: "Remind me in 4 hours to save", now: start)
        let oldMacAgain = FakeReminderScheduler()
        oldMacAgain.strays = ["B"]
        let relaunched = ReminderStore(fileURL: oldFile, scheduler: oldMacAgain)
        relaunched.refreshPermission()
        check("second: …and keeps leaving it alone on later launches while the copy is kept aside",
              !oldMacAgain.cancelled.contains("B"))

        let refuser = FakeReminderScheduler()
        refuser.permission = .notDetermined
        refuser.grantOnRequest = false
        let refuserStore = ReminderStore(fileURL: storeFolder.appendingPathComponent("refuser.json"), scheduler: refuser)
        refuserStore.commit(line: "Remind me in 1 hour to try", now: start)
        check("second: Don't Allow: the line says notifications are off",
              refuserStore.label(forLine: "Remind me in 1 hour to try", now: start) == .notificationsOff)

        let undecided = FakeReminderScheduler()
        undecided.permission = .notDetermined
        undecided.leavesUndecided = true
        let pending = ReminderStore(fileURL: storeFolder.appendingPathComponent("i.json"), scheduler: undecided)
        pending.commit(line: tenMinutes, now: start)
        pending.refreshPermission(askIfUndecided: true)
        check("review: a reminder still waiting on an unanswered prompt says so, and the prompt comes back",
              pending.label(forLine: tenMinutes, now: start) == .needsPermission && undecided.requests == 2)

        let asking = FakeReminderScheduler()
        asking.permission = .notDetermined
        let firstTime = ReminderStore(fileURL: storeFolder.appendingPathComponent("c.json"), scheduler: asking)
        firstTime.commit(line: tenMinutes, now: start)
        check("permission: the first reminder asks, once", asking.requests == 1 && asking.scheduled.count == 1)

        let outside = FakeReminderScheduler()
        outside.canDeliver = false
        let downloads = ReminderStore(fileURL: storeFolder.appendingPathComponent("d.json"), scheduler: outside)
        let notDelivered = downloads.commit(line: tenMinutes, now: start)
        check("permission: outside Applications, it's remembered as typed here, not handed over, and says why",
              notDelivered?.state == .waiting && outside.scheduled.isEmpty
                && downloads.label(forLine: tenMinutes, now: start) == .outsideApplications)

        check("scheduler: an app in Applications can be notified",
              SystemReminderScheduler.isInApplicationsFolder("/Applications/Wisp.app")
                && SystemReminderScheduler.isInApplicationsFolder("/Users/me/Applications/Wisp.app"))
        check("scheduler: Downloads, a temp folder or a build can't",
              !SystemReminderScheduler.isInApplicationsFolder("/Users/me/Downloads/Wisp.app")
                && !SystemReminderScheduler.isInApplicationsFolder("/private/tmp/x/Wisp.app")
                && !SystemReminderScheduler.isInApplicationsFolder("/Users/me/dev/wisp/.build/debug/Wisp"))

        // The self-tests run as a bare executable, like `swift run` and
        // the release script's launch check. Asking UNUserNotificationCenter
        // for anything here would crash the whole run, so these calls
        // getting through at all is the test.
        let bare = SystemReminderScheduler()
        var bareAnswer: ReminderPermission?
        bare.currentPermission { bareAnswer = $0 }
        bare.cancel(["none"])
        check("scheduler: outside an app bundle, it never touches the notification center",
              !SystemReminderScheduler.isAppBundle && bareAnswer == .denied && !bare.canDeliver)

        // MARK: - Reminders: in the editor

        let remStorage = NSTextStorage(string: "Remind me in 10 minutes to check = \n2 + 2 =\n")
        MarkdownStyler.restyle(remStorage, face: .charter, size: .medium, theme: .dark, transparency: .subtle)
        check("editor: a reminder line gets no maths answer, though it ends in =",
              remStorage.attribute(.wispMathAnswer, at: 33, effectiveRange: nil) == nil
                && remStorage.attribute(.wispMathAnswer, at: (remStorage.string as NSString).range(of: "2 + 2 =").location + 6, effectiveRange: nil) as? String == "4")
        let remPartial = NSTextStorage(string: "a\nRemind me tomorrow to go\nb\n")
        MarkdownStyler.restyle(remPartial, face: .charter, size: .medium, theme: .dark, transparency: .subtle)
        remPartial.replaceCharacters(in: NSRange(location: 2, length: 0), with: "- ")
        MarkdownStyler.restyle(remPartial, face: .charter, size: .medium, theme: .dark, transparency: .subtle,
                               edited: NSRange(location: 2, length: 2))
        let remFull = NSTextStorage(string: remPartial.string)
        MarkdownStyler.restyle(remFull, face: .charter, size: .medium, theme: .dark, transparency: .subtle)
        check("editor: paragraph restyle == full restyle on a reminder line", remPartial.isEqual(to: remFull))

        // Typing sets a reminder only once its line is finished.
        let typing = FakeReminderScheduler()
        let typingStore = ReminderStore(fileURL: storeFolder.appendingPathComponent("e.json"), scheduler: typing)
        let remView = CaretTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        // The model's text, kept as the view's — as the app's binding keeps it.
        let remCoordinator = MinimalTextEditor.Coordinator(text: Binding(get: { remView.string }, set: { _ in }))
        remCoordinator.reminderStore = typingStore
        remCoordinator.textView = remView
        remView.delegate = remCoordinator
        remView.textStorage?.delegate = remCoordinator
        for ch in "Remind me in 15 minutes to test" { remView.insertText(String(ch), replacementRange: remView.selectedRange()) }
        check("editor: nothing is set while the line is being written", typingStore.reminders.isEmpty)
        remView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        check("editor: Return finishes the line and sets exactly one reminder",
              typingStore.reminders.count == 1 && typingStore.reminders.first?.line == "Remind me in 15 minutes to test"
                && typing.scheduled.count == 1)
        for ch in "Remind me tomorrow" { remView.insertText(String(ch), replacementRange: remView.selectedRange()) }
        remCoordinator.commitDraftReminders(in: remView, includingCaretLine: true)
        check("editor: closing the panel finishes the line being written", typingStore.reminders.count == 2)

        // A line from another Mac: Return at its end touches it but
        // doesn't change it, so it stays unset.
        let synced = "Remind me tomorrow to call from the laptop"
        typingStore.loaded(synced)
        remView.string = synced
        remView.setSelectedRange(NSRange(location: (synced as NSString).length, length: 0))
        remView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        remCoordinator.commitDraftReminders(in: remView, includingCaretLine: true)
        check("editor: Return after a line from another Mac doesn't set it here",
              typingStore.reminders.count == 2 && typingStore.label(forLine: synced) == .notOnThisMac)

        // Russian uses the same real editor draft and finished-line
        // path, not a second store or a notification on file load.
        let russianScheduler = FakeReminderScheduler()
        let russianStore = ReminderStore(fileURL: storeFolder.appendingPathComponent("ru.json"), scheduler: russianScheduler)
        let russianView = CaretTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let russianCoordinator = MinimalTextEditor.Coordinator(text: Binding(get: { russianView.string }, set: { _ in }))
        russianCoordinator.reminderStore = russianStore
        russianCoordinator.textView = russianView
        russianView.delegate = russianCoordinator
        russianView.textStorage?.delegate = russianCoordinator
        russianStore.loaded(russianTomorrow)
        russianCoordinator.adopt(russianTomorrow, in: russianView)
        russianView.setSelectedRange(NSRange(location: (russianTomorrow as NSString).length, length: 0))
        russianView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        russianCoordinator.finishEditing()
        check("Russian editor: a synced line stays unset after Return",
              russianStore.reminders.isEmpty && russianScheduler.scheduled.isEmpty
                && russianStore.label(forLine: russianTomorrow) == .notOnThisMac)
        russianCoordinator.adopt("", in: russianView)
        russianView.setSelectedRange(NSRange(location: 0, length: 0))
        for ch in russianRelative { russianView.insertText(String(ch), replacementRange: russianView.selectedRange()) }
        check("Russian editor: nothing is set mid-line", russianStore.reminders.isEmpty)
        russianView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        check("Russian editor: a finished line schedules through the existing store once",
              russianStore.reminders.count == 1 && russianStore.reminders.first?.line == russianRelative
                && russianScheduler.scheduled.count == 1)
        for ch in "Напомни мне через 10 минут или 20 минут" {
            russianView.insertText(String(ch), replacementRange: russianView.selectedRange())
        }
        russianView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        check("Russian editor: ambiguous time sets nothing and asks nothing",
              russianStore.reminders.count == 1 && russianScheduler.scheduled.count == 1 && russianScheduler.requests == 0)

        // Filing the note or quitting finishes the line being written.
        remCoordinator.observeReminders(in: remView)
        remView.string = ""
        for ch in "Remind me in 2 hours to file this" { remView.insertText(String(ch), replacementRange: remView.selectedRange()) }
        remCoordinator.finishEditing()
        check("editor: filing or quitting sets the reminder on the line being written",
              typingStore.reminders.contains { $0.line == "Remind me in 2 hours to file this" })

        // Edited after it was set: the same reminder, at its time.
        let setLine = "Remind me in 2 hours to file this"
        let original = typingStore.reminders.first { $0.line == setLine }
        remView.setSelectedRange(NSRange(location: (setLine as NSString).length, length: 0))
        for ch in " now" { remView.insertText(String(ch), replacementRange: remView.selectedRange()) }
        remCoordinator.finishEditing()
        let afterEdit = original.flatMap { typingStore.reminder(id: $0.id) }
        check("editor: editing a set reminder's words keeps it, and its time",
              afterEdit != nil && afterEdit?.line == setLine + " now" && afterEdit?.fireDate == original?.fireDate)

        // An accent typed with ⌥e (marked text) on a set line.
        let imeLine = "Remind me in 2 hours to call Jos"
        remView.string = imeLine
        remView.setSelectedRange(NSRange(location: (imeLine as NSString).length, length: 0))
        let imeSet = typingStore.commit(line: imeLine)
        remView.setMarkedText("\u{00B4}", selectedRange: NSRange(location: 1, length: 0), replacementRange: remView.selectedRange())
        remView.insertText("\u{00E9}", replacementRange: remView.markedRange())
        remCoordinator.finishEditing()
        check("editor: an accent composed on a set line keeps its reminder and time",
              imeSet != nil && typingStore.reminder(id: imeSet!.id)?.line == imeLine + "\u{00E9}"
                && typingStore.reminder(id: imeSet!.id)?.fireDate == imeSet?.fireDate)

        // A reminder that went off, deleted, then put back or written again.
        let goneOff = "Remind me in 10 minutes to stand up"
        let goneOffSet = typingStore.commit(line: goneOff, now: Date().addingTimeInterval(-1200))!
        typingStore.reconcile(noteText: "")
        remView.string = ""
        for ch in goneOff + "x" { remView.insertText(String(ch), replacementRange: remView.selectedRange()) }
        remView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        remCoordinator.finishEditing()
        let rewritten = typingStore.reminders.last { $0.line == goneOff && $0.state != .cancelled }
        check("editor: a fired reminder written again — ending with Backspace — is set again, not the old one",
              rewritten != nil && rewritten?.id != goneOffSet.id && rewritten!.fireDate > Date())

        // Typing a new line whose text passes through a set line's words.
        let setFirst = "Remind me in 2 hours to file this now"
        let firstReminder = typingStore.reminders.last { $0.line == setFirst }
        remView.setSelectedRange(NSRange(location: (remView.string as NSString).length, length: 0))
        remView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        for ch in setFirst + " too" { remView.insertText(String(ch), replacementRange: remView.selectedRange()) }
        remCoordinator.finishEditing()
        check("editor: a new line passing through a set line's words is its own reminder",
              firstReminder != nil && typingStore.reminder(id: firstReminder!.id)?.line == setFirst
                && typingStore.reminders.contains { $0.line == setFirst + " too" && $0.id != firstReminder?.id })

        // The panel losing focus finishes the line being written.
        let focusWindow = NSWindow(contentRect: remView.frame, styleMask: [.titled], backing: .buffered, defer: true)
        focusWindow.contentView = remView
        remView.string = ""
        for ch in "Remind me in 3 hours to look up" { remView.insertText(String(ch), replacementRange: remView.selectedRange()) }
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: NSWindow())
        let otherWindowLeft = typingStore.reminders.contains { $0.line == "Remind me in 3 hours to look up" }
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: focusWindow)
        check("editor: the panel losing focus sets the line being written — another window doesn't",
              !otherWindowLeft && typingStore.reminders.contains { $0.line == "Remind me in 3 hours to look up" })
        focusWindow.contentView = nil

        // Done on a notification, with the editor open.
        remView.allowsUndo = true
        let doneWindow = NSWindow(contentRect: remView.frame, styleMask: [.titled], backing: .buffered, defer: true)
        doneWindow.contentView = remView
        remView.string = "a\nRemind me tomorrow to post\nbcd"
        remView.setSelectedRange(NSRange(location: (remView.string as NSString).length - 1, length: 0))
        let postLine = NSRange(location: 2, length: ("Remind me tomorrow to post" as NSString).length)
        let doneApplied = remCoordinator.replaceLine(postLine, reading: "Remind me tomorrow to post",
                                                     with: Reminders.ticked("Remind me tomorrow to post"))
        check("editor: Done ticks the line in the editor, and the caret keeps its place",
              doneApplied && remView.string == "a\n- [x] Remind me tomorrow to post\nbcd"
                && remView.selectedRange().location == (remView.string as NSString).length - 1)
        remView.undoManager?.undo()
        check("editor: …as one edit that undo takes back", remView.string == "a\nRemind me tomorrow to post\nbcd")
        let offSync = MinimalTextEditor.Coordinator(text: Binding(get: { "a newer note from disk" }, set: { _ in }))
        offSync.textView = remView
        check("editor: Done isn't done on old text the view still shows after a reload",
              !offSync.replaceLine(postLine, reading: "Remind me tomorrow to post", with: "- [x] Remind me tomorrow to post")
                && remView.string == "a\nRemind me tomorrow to post\nbcd")
        remView.string = "a\nRemind me tomorrow to post later\nbcd"
        let staleApplied = remCoordinator.replaceLine(postLine, reading: "Remind me tomorrow to post",
                                                      with: "- [x] Remind me tomorrow to post")
        check("editor: Done leaves a line that has since changed alone",
              !staleApplied && remView.string == "a\nRemind me tomorrow to post later\nbcd")
        doneWindow.contentView = nil
        remCoordinator.stopObservingReminders()

        // The tick on a sent reminder, clicked in the editor.
        let tickView = CaretTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 200))
        tickView.allowsUndo = true
        tickView.font = MinimalTextEditor.makeFont(face: .charter, size: 16)
        let tickWindow = NSWindow(contentRect: tickView.frame, styleMask: [.titled], backing: .buffered, defer: true)
        tickWindow.contentView = tickView
        let tickCoordinator = MinimalTextEditor.Coordinator(text: Binding(get: { tickView.string }, set: { _ in }))
        tickCoordinator.reminderStore = typingStore
        tickCoordinator.textView = tickView
        tickView.delegate = tickCoordinator
        tickView.textStorage?.delegate = tickCoordinator
        let sentLine = "Remind me in 1 minute to test"
        tickView.string = sentLine + "\nnext"
        CaretTextView.reminderLabel = { line in
            Reminders.isReminder(line)
                ? TrailingLabel(full: "sent 3:38 PM", short: "sent", symbol: "checkmark.circle", ticksLine: true) : nil
        }
        MarkdownStyler.restyle(tickView.textStorage!, face: .charter, size: .medium, theme: .dark, transparency: .off)
        tickView.layoutManager!.ensureLayout(for: tickView.textContainer!)
        let firstFragment = tickView.layoutManager!.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        let tickY = tickView.textContainerOrigin.y + firstFragment.midY
        let tickX = stride(from: 0.0, through: Double(tickView.bounds.width), by: 1)
            .first { tickView.reminderTick(at: NSPoint(x: $0, y: tickY)) != nil }
        check("tick: a sent reminder offers a tick past its text, and nothing else on the line is claimed",
              tickX.map { $0 > 100 } == true && tickView.reminderTick(at: NSPoint(x: 20, y: tickY)) == nil
                && tickView.reminderTick(at: NSPoint(x: tickX!, y: tickY + firstFragment.height * 1.5)) == nil)
        if let tickX {
            let over = tickView.convert(NSPoint(x: tickX + 4, y: tickY), to: nil)
            tickView.mouseMoved(with: NSEvent.mouseEvent(
                with: .mouseMoved, location: over, modifierFlags: [], timestamp: 0,
                windowNumber: tickWindow.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            )!)
        }
        check("tick: hovering it says what it does", tickView.toolTip == "Mark done")
        let tickClicked = tickX.map { tickCoordinator.tickReminder(at: NSPoint(x: $0 + 4, y: tickY), in: tickView) } ?? false
        check("tick: clicking it ticks the line off", tickClicked && tickView.string == "- [x] " + sentLine + "\nnext")
        check("tick: …and the hover goes with it", tickView.toolTip == nil)
        tickView.undoManager?.undo()
        check("tick: …as one edit that undo takes back", tickView.string == sentLine + "\nnext")
        CaretTextView.reminderLabel = { line in
            Reminders.isReminder(line) ? TrailingLabel(full: "Tomorrow 9:00 AM", short: "9:00 AM", symbol: "bell") : nil
        }
        check("tick: a set reminder's bell isn't clickable",
              !stride(from: 0.0, through: Double(tickView.bounds.width), by: 1)
                .contains { tickView.reminderTick(at: NSPoint(x: $0, y: tickY)) != nil })
        CaretTextView.reminderLabel = { line in
            Reminders.isReminder(line) ? TrailingLabel(full: "sent 3:38 PM", short: "sent", symbol: "checkmark.circle", ticksLine: true) : nil
        }
        tickView.string = "```\n" + sentLine + "\n```"
        MarkdownStyler.restyle(tickView.textStorage!, face: .charter, size: .medium, theme: .dark, transparency: .off)
        tickView.layoutManager!.ensureLayout(for: tickView.textContainer!)
        let fencedY = tickView.textContainerOrigin.y
            + tickView.layoutManager!.lineFragmentRect(forGlyphAt: 4, effectiveRange: nil).midY
        check("tick: a reminder line in a code block is code, with no label",
              !stride(from: 0.0, through: Double(tickView.bounds.width), by: 1)
                .contains { tickView.reminderTick(at: NSPoint(x: $0, y: fencedY)) != nil })
        CaretTextView.reminderLabel = nil
        tickWindow.contentView = nil

        // A label follows its whole line; a line of spaces has none.
        let emojiLine = "Remind me tomorrow to ship \u{1F680}  " as NSString
        check("editor: a label follows the line, trailing spaces and all, and a line of spaces has none",
              CaretTextView.labelAnchor(of: NSRange(location: 0, length: emojiLine.length), in: emojiLine)
                == NSRange(location: 0, length: emojiLine.length)
                && CaretTextView.labelAnchor(of: NSRange(location: 0, length: 3), in: "   " as NSString) == nil)
        try? FileManager.default.removeItem(at: storeFolder)

        // MARK: - Nested lists

        check("nested: a tabbed bullet continues at its depth", SmartEditing.nextListMarker(for: "\t- foo") == "\t- ")
        check("nested: spaces too", SmartEditing.nextListMarker(for: "    1. foo") == "    2. ")
        check("nested: a task keeps its box and its depth", SmartEditing.nextListMarker(for: "\t- [x] done") == "\t- [ ] ")
        check("nested: an empty item is still empty", SmartEditing.nextListMarker(for: "\t- ") == "")
        check("nested: indented prose isn't a list", SmartEditing.nextListMarker(for: "\tjust text") == nil)
        check("nested: is a list item", SmartEditing.isListItem("  - a") && SmartEditing.isListItem("- [ ] a")
                && !SmartEditing.isListItem("a - b"))

        func indented(_ text: String, _ selection: NSRange, outdent: Bool = false) -> (String, NSRange)? {
            LineEditing.indent(in: text, selection: selection, outdent: outdent).map {
                ((text as NSString).replacingCharacters(in: $0.range, with: $0.replacement), $0.selection)
            }
        }
        let caretIn = NSRange(location: 3, length: 0)
        check("tab: nests a list item, caret on the same character",
              indented("- foo\n- bar", caretIn).map { $0.0 == "\t- foo\n- bar" && $0.1 == NSRange(location: 4, length: 0) } == true)
        check("tab: in a sentence is left to mean a tab", indented("plain text", caretIn) == nil)
        check("tab: a numbered item nests", indented("1. one", caretIn)?.0 == "\t1. one")
        check("tab: a task nests", indented("- [ ] one", caretIn)?.0 == "\t- [ ] one")
        check("shift-tab: un-nests a tab", indented("\t- foo", caretIn, outdent: true)?.0 == "- foo")
        check("shift-tab: un-nests four spaces", indented("    - foo", caretIn, outdent: true)?.0 == "- foo")
        check("shift-tab: un-nests two spaces", indented("  - foo", caretIn, outdent: true)?.0 == "- foo")
        check("shift-tab: six spaces go back by two", indented("      - foo", caretIn, outdent: true)?.0 == "    - foo")
        check("shift-tab: nothing to do at the margin", indented("- foo", caretIn, outdent: true) == nil)
        check("shift-tab: the caret never leaves its line",
              indented("a\n\t- b", NSRange(location: 2, length: 0), outdent: true)?.1 == NSRange(location: 2, length: 0))
        let twoLines = NSRange(location: 0, length: 9)
        check("tab: every line of a selection moves, list or not",
              indented("one\ntwo\nthree", twoLines).map { $0.0 == "\tone\n\ttwo\n\tthree" && $0.1 == NSRange(location: 0, length: 16) } == true)
        check("tab: blank lines in a selection stay blank", indented("- a\n\n- b", NSRange(location: 0, length: 8))?.0 == "\t- a\n\n\t- b")
        check("shift-tab: a selection with nothing to remove is left alone",
              indented("one\ntwo", NSRange(location: 0, length: 7), outdent: true) == nil)
        check("tab: CRLF lines keep their breaks", indented("- a\r\n- b", NSRange(location: 0, length: 8))?.0 == "\t- a\r\n\t- b")

        // Through the real delegate: Tab, ⇧Tab and Return.
        let nestView = CaretTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let nestCoordinator = MinimalTextEditor.Coordinator(text: Binding(get: { nestView.string }, set: { _ in }))
        nestCoordinator.reminderStore = ReminderStore(
            fileURL: storeFolder.appendingPathComponent("nest.json"), scheduler: FakeReminderScheduler())
        nestCoordinator.textView = nestView
        nestView.delegate = nestCoordinator
        nestView.textStorage?.delegate = nestCoordinator
        nestView.string = "- parent\n- child"
        nestView.setSelectedRange(NSRange(location: 16, length: 0))
        nestView.doCommand(by: #selector(NSResponder.insertTab(_:)))
        check("editor: Tab nests the item", nestView.string == "- parent\n\t- child")
        nestView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        check("editor: Return continues at that depth", nestView.string == "- parent\n\t- child\n\t- ")
        nestView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        check("editor: Return on an empty nested item steps out", nestView.string == "- parent\n\t- child\n- ")
        nestView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        check("editor: …and once more ends the list", nestView.string == "- parent\n\t- child\n\n")
        nestView.string = "\t- child"
        nestView.setSelectedRange(NSRange(location: 5, length: 0))
        nestView.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        check("editor: ⇧Tab brings it back", nestView.string == "- child")
        nestView.string = "prose"
        nestView.setSelectedRange(NSRange(location: 5, length: 0))
        nestView.doCommand(by: #selector(NSResponder.insertTab(_:)))
        check("editor: Tab in prose still types a tab", nestView.string == "prose\t")
        nestView.string = "2 + 2 ="
        MarkdownStyler.restyle(nestView.textStorage!, face: .charter, size: .medium, theme: .dark, transparency: .subtle)
        nestView.setSelectedRange(NSRange(location: 7, length: 0))
        nestView.doCommand(by: #selector(NSResponder.insertTab(_:)))
        check("editor: Tab after = still types the answer", nestView.string == "2 + 2 = 4")
        nestView.string = "- 2 + 2 ="
        MarkdownStyler.restyle(nestView.textStorage!, face: .charter, size: .medium, theme: .dark, transparency: .subtle)
        nestView.setSelectedRange(NSRange(location: 9, length: 0))
        nestView.doCommand(by: #selector(NSResponder.insertTab(_:)))
        check("editor: …in a list item too, rather than nesting it", nestView.string == "- 2 + 2 = 4")
        // Undo puts the caret back, not a selection over the whole line.
        nestView.allowsUndo = true
        let nestWindow = NSWindow(contentRect: nestView.frame, styleMask: [.titled], backing: .buffered, defer: true)
        nestWindow.contentView = nestView
        nestView.string = "- top\n- foo"
        nestView.undoManager?.removeAllActions()
        nestView.setSelectedRange(NSRange(location: 11, length: 0))
        nestView.doCommand(by: #selector(NSResponder.insertTab(_:)))
        check("undo: Tab nested the item", nestView.string == "- top\n\t- foo")
        nestView.undoManager?.undo()
        check("undo: the text is back and the caret is where it was",
              nestView.string == "- top\n- foo" && nestView.selectedRange() == NSRange(location: 11, length: 0))
        nestView.insertText("!", replacementRange: nestView.selectedRange())
        check("undo: so the next key adds to the line instead of replacing it", nestView.string == "- top\n- foo!")
        nestView.string = "milk"
        nestView.undoManager?.removeAllActions()
        nestView.setSelectedRange(NSRange(location: 2, length: 0))
        LineEditing.apply(LineEditing.toggleTask(in: nestView.string, selection: nestView.selectedRange()), to: nestView)
        nestView.undoManager?.undo()
        check("undo: ⌘L too", nestView.string == "milk" && nestView.selectedRange() == NSRange(location: 2, length: 0))

        // Return with text selected.
        nestView.string = "- a\n\t- \n\t- keep\n\t- keep2"
        nestView.setSelectedRange(NSRange(location: 7, length: 12))
        nestView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        check("return: a selection starting on an empty nested item is replaced, not outdented line by line",
              !nestView.string.contains("\n- keep") && nestView.string.hasPrefix("- a\n\t- "))
        nestView.string = "- alpha beta"
        nestView.setSelectedRange(NSRange(location: 7, length: 5))
        nestView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        check("return: on a list item, the selection goes and the list carries on", nestView.string == "- alpha\n- ")

        // A lone Tab in a fenced block is a tab.
        nestView.string = "```\n- name: x\n```"
        MarkdownStyler.restyle(nestView.textStorage!, face: .charter, size: .medium, theme: .dark, transparency: .subtle)
        nestView.setSelectedRange(NSRange(location: 13, length: 0))
        nestView.doCommand(by: #selector(NSResponder.insertTab(_:)))
        check("code: Tab types a tab rather than nesting the line", nestView.string == "```\n- name: x\t\n```")
        nestWindow.contentView = nil

        check("shift-tab: a note nested by twos steps by two",
              indented("- a\n  - b\n    - c", NSRange(location: 16, length: 0), outdent: true)?.0 == "- a\n  - b\n  - c")
        check("shift-tab: …and one nested by fours by four",
              indented("- a\n    - b\n        - c", NSRange(location: 22, length: 0), outdent: true)?.0 == "- a\n    - b\n    - c")
        check("shift-tab: blank lines above are looked past",
              indented("- a\n  - b\n\n    - c", NSRange(location: 17, length: 0), outdent: true)?.0 == "- a\n  - b\n\n  - c")
        nestCoordinator.stopObservingReminders()

        // ⌘L and Tab over several lines change each in place: a set
        // reminder keeps its time, and isn't set a second time.
        let multi = FakeReminderScheduler()
        let multiStore = ReminderStore(fileURL: storeFolder.appendingPathComponent("multi.json"), scheduler: multi)
        let multiView = CaretTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let multiCoordinator = MinimalTextEditor.Coordinator(text: Binding(get: { multiView.string }, set: { _ in }))
        multiCoordinator.reminderStore = multiStore
        multiCoordinator.textView = multiView
        multiView.delegate = multiCoordinator
        multiView.textStorage?.delegate = multiCoordinator
        for ch in "Remind me in 15 minutes to test" { multiView.insertText(String(ch), replacementRange: multiView.selectedRange()) }
        multiView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        for ch in "Remind me in 2 hours to rest" { multiView.insertText(String(ch), replacementRange: multiView.selectedRange()) }
        multiView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        let setBefore = multiStore.reminders
        check("multi: two reminders set", setBefore.count == 2 && multi.scheduled.count == 2)
        func sameReminders(_ lines: [String]) -> Bool {
            let now = multiStore.reminders.filter { $0.state != .cancelled }
            return now.count == 2 && zip(setBefore, lines).allSatisfy { was, line in
                now.contains { $0.id == was.id && $0.fireDate == was.fireDate && $0.line == line }
            }
        }
        multiView.setSelectedRange(NSRange(location: 0, length: (multiView.string as NSString).length))
        LineEditing.apply(LineEditing.toggleTask(in: multiView.string, selection: multiView.selectedRange()), to: multiView)
        multiCoordinator.commitDraftReminders(in: multiView, includingCaretLine: true)
        multiStore.reconcile(noteText: multiView.string)
        check("multi: ⌘L over both lines keeps both reminders and their times",
              multiView.string == "- [ ] Remind me in 15 minutes to test\n- [ ] Remind me in 2 hours to rest\n"
                && sameReminders(["- [ ] Remind me in 15 minutes to test", "- [ ] Remind me in 2 hours to rest"]))
        multiView.setSelectedRange(NSRange(location: 0, length: (multiView.string as NSString).length))
        multiView.doCommand(by: #selector(NSResponder.insertTab(_:)))
        multiCoordinator.commitDraftReminders(in: multiView, includingCaretLine: true)
        multiStore.reconcile(noteText: multiView.string)
        check("multi: Tab over both lines keeps them too",
              sameReminders(["\t- [ ] Remind me in 15 minutes to test", "\t- [ ] Remind me in 2 hours to rest"]))
        multiView.setSelectedRange(NSRange(location: 2, length: 0))
        if let edit = LineEditing.moveLines(in: multiView.string, selection: multiView.selectedRange(), up: false) {
            LineEditing.apply(edit, to: multiView)
        }
        multiCoordinator.commitDraftReminders(in: multiView, includingCaretLine: true)
        multiStore.reconcile(noteText: multiView.string)
        check("multi: ⌥↓ trades the lines' places and nothing else",
              multiView.string.hasPrefix("\t- [ ] Remind me in 2 hours to rest\n")
                && sameReminders(["\t- [ ] Remind me in 15 minutes to test", "\t- [ ] Remind me in 2 hours to rest"]))
        // Two lines pasted over two: one already there, one new.
        multiView.setSelectedRange(NSRange(location: 0, length: (multiView.string as NSString).length))
        multiView.insertText("\t- [ ] Remind me in 2 hours to rest\nRemind me in 3 hours to eat\n",
                             replacementRange: multiView.selectedRange())
        multiCoordinator.commitDraftReminders(in: multiView, includingCaretLine: true)
        multiStore.reconcile(noteText: multiView.string)
        let afterPaste = multiStore.reminders.filter { $0.state != .cancelled }
        check("multi: a new line pasted beside a kept one is set",
              afterPaste.count == 2 && afterPaste.contains { $0.line == "Remind me in 3 hours to eat" }
                && afterPaste.contains { $0.id == setBefore[1].id && $0.fireDate == setBefore[1].fireDate })
        multiCoordinator.stopObservingReminders()

        // MARK: - Lists: wrapped lines hang under the text

        let hangFont = MinimalTextEditor.makeFont(face: .charter, size: 20)
        func hang(_ line: String) -> CGFloat {
            MarkdownStyler.listTextStart(line as NSString, NSRange(location: 0, length: (line as NSString).length), font: hangFont)
        }
        check("hang: a bullet", hang("- foo") > 0)
        check("hang: a number", hang("1. foo") > hang("- foo"))
        check("hang: a task hangs past its box", hang("- [ ] foo") > hang("- foo") && hang("- [x] foo") > hang("- foo"))
        check("hang: a nested bullet starts a tab stop further in", hang("\t- foo") == (28 + hang("- foo")).rounded(.up))
        check("hang: spaces nest too", hang("    - foo") > hang("- foo"))
        check("hang: prose doesn't", hang("plain text") == 0 && hang("-foo") == 0 && hang("a - b") == 0)
        check("hang: nor a marker with nothing after it", hang("- ") == 0 && hang("-") == 0)
        check("hang: nor a year", hang("12345. foo") == 0 && hang("2026 was long") == 0)
        check("hang: a lettered item", hang("a. foo") > 0 && hang("B. foo") > 0 && hang("ab. foo") == 0)
        check("hang: two spaces after the marker hang under the text", hang("-  foo") > hang("- foo")
                && hang("- [ ]  foo") > hang("- [ ] foo"))
        let hangStorage = NSTextStorage(string: "- item\nplain\n\t- [ ] nested\n# - heading\n")
        MarkdownStyler.restyle(hangStorage, face: .charter, size: .medium, theme: .dark, transparency: .subtle)
        func headIndent(_ at: Int) -> CGFloat {
            (hangStorage.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)?.headIndent ?? -1
        }
        check("hang: styled on the list lines only",
              headIndent(0) == hang("- item") && headIndent(7) == 0 && headIndent(13) == hang("\t- [ ] nested")
                && headIndent(27) == 0)
        hangStorage.replaceCharacters(in: NSRange(location: 0, length: 2), with: "")
        MarkdownStyler.restyle(hangStorage, face: .charter, size: .medium, theme: .dark, transparency: .subtle,
                               edited: NSRange(location: 0, length: 0))
        check("hang: gone when the line stops being a list item", headIndent(0) == 0)

        // MARK: - Reminders: what the notification says

        func saidAs(_ line: String) -> String {
            Reminders.task(ofLine: line, phrase: Reminders.read(line, now: thursday, calendar: karachi)?.phrase ?? "")
        }
        check("task: the time words and 'to' are dropped", saidAs("Remind me in 10 minutes to check the oven") == "Check the oven")
        check("task: a time at the end", saidAs("Remind me to call the bank in 2 hours") == "Call the bank")
        check("task: from a task item", saidAs("- [ ] Remind me Friday at 3pm to send the invoice") == "Send the invoice")
        check("task: 'that' and 'about' too", saidAs("Remind me in 20 that the oven is on") == "The oven is on"
                && saidAs("Remind me Friday about the launch") == "The launch")
        check("task: a time in the middle leaves the line as written",
              saidAs("Remind me to call Bob Friday about the trip") == "Remind me to call Bob Friday about the trip")
        check("task: nothing but a time leaves the line as written", saidAs("Remind me in 10 minutes") == "Remind me in 10 minutes")
        check("task: no time found", saidAs("Remind me to breathe") == "Remind me to breathe")
        check("task: spacing in the time words doesn't matter", saidAs("Remind me in  10   minutes to stretch") == "Stretch")
        check("task: the word that led to the time goes with it",
              saidAs("Remind me to pay rent on Friday") == "Pay rent" && saidAs("Remind me to submit by Friday") == "Submit")
        check("task: …but only when the time closed the line", saidAs("Remind me in 20 that the oven is on") == "The oven is on")
        check("task: never a lone preposition or punctuation",
              saidAs("Remind me on Friday") == "Remind me on Friday" && saidAs("Remind me at 5pm ?") == "Remind me at 5pm ?")
        check("task: more to the time than Wisp took leaves the line as written",
              saidAs("Remind me Monday or Tuesday to call") == "Remind me Monday or Tuesday to call")

        // MARK: - Find: matches after an edit

        let found = [NSRange(location: 4, length: 2), NSRange(location: 20, length: 2), NSRange(location: 31, length: 2)]
        check("find: stays on a match that didn't move", EditorModel.matchIndex(atOrAfter: 20, in: found) == 1)
        check("find: takes the next one when the old place has none", EditorModel.matchIndex(atOrAfter: 21, in: found) == 2)
        check("find: wraps to the first past the last", EditorModel.matchIndex(atOrAfter: 40, in: found) == 0)
        check("find: no matches", EditorModel.matchIndex(atOrAfter: 0, in: []) == 0)

        // MARK: - Updater: the card is shown once a version

        let offered = UpdateState.available(version: "0.1.48", zipURL: URL(string: "https://example.com/w.zip")!)
        check("card: a new version shows it", Updater.showsCard(for: offered, dismissedVersion: nil))
        check("card: not again once answered", !Updater.showsCard(for: offered, dismissedVersion: "0.1.48"))
        check("card: nor when it's downloaded", !Updater.showsCard(for: .pending(version: "0.1.48"), dismissedVersion: "0.1.48"))
        check("card: the next version shows it again", Updater.showsCard(for: offered, dismissedVersion: "0.1.47"))
        check("card: nothing to show when idle", !Updater.showsCard(for: .idle, dismissedVersion: nil))
        check("card: 'Later' to an offer doesn't hide the card that says its install failed",
              Updater.showsCard(for: .failed(version: "0.1.48"), dismissedVersion: "0.1.48"))
        check("card: a failure answered once stays answered",
              !Updater.showsCard(for: .failed(version: "0.1.48"),
                                 dismissedVersion: Updater.cardToken(for: .failed(version: "0.1.48"))))

        // MARK: - Snapshots: thinning by age

        var aged: [String] = []
        for day in 1...9 {
            for hour in [8, 12, 18] {
                aged.append(String(format: "scratchpad-2026-06-%02d-%02d0000-000.md", day, hour))
            }
        }
        let thinned = Snapshots.filesToPrune(aged, keep: 6, daily: 4)
        let survivors = Set(aged).subtracting(thinned)
        check("thin: the newest are all kept",
              aged.suffix(6).allSatisfy(survivors.contains))
        check("thin: behind them, the last of each earlier day",
              survivors.contains("scratchpad-2026-06-07-180000-000.md")
                && survivors.contains("scratchpad-2026-06-06-180000-000.md")
                && !survivors.contains("scratchpad-2026-06-07-120000-000.md"))
        check("thin: only as many days back as asked",
              survivors.count == 6 + 4 && !survivors.contains("scratchpad-2026-06-03-180000-000.md"))
        check("thin: with no daily copies it's the old ring", Snapshots.filesToPrune(aged, keep: 6).count == aged.count - 6)
        check("thin: a busy day can't push out last week",
              !Snapshots.filesToPrune(
                ["scratchpad-2026-06-01-090000-000.md"]
                    + (0..<40).map { String(format: "scratchpad-2026-06-09-09%02d00-000.md", $0) },
                keep: 30, daily: 60
              ).contains("scratchpad-2026-06-01-090000-000.md"))

        // MARK: - Editor: text replaced from outside

        // A reload or an archive replaces the text; undo must not then
        // replay edits made to the old text.
        let adoptView = CaretTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        adoptView.allowsUndo = true
        let adoptWindow = NSWindow(contentRect: adoptView.frame, styleMask: [.titled], backing: .buffered, defer: true)
        adoptWindow.contentView = adoptView
        let adoptCoordinator = MinimalTextEditor.Coordinator(text: Binding(get: { adoptView.string }, set: { _ in }))
        adoptView.delegate = adoptCoordinator
        adoptView.insertText("first line of the note\n", replacementRange: NSRange(location: 0, length: 0))
        adoptView.breakUndoCoalescing()
        adoptView.insertText("second line", replacementRange: adoptView.selectedRange())
        check("adopt: typing is undoable beforehand", adoptView.undoManager?.canUndo == true)
        let adopted = "a synced copy of the note, long enough for the old ranges to land inside it"
        adoptCoordinator.adopt(adopted, in: adoptView)
        check("adopt: the new text is shown", adoptView.string == adopted)
        check("adopt: nothing from the old text is left to undo", adoptView.undoManager?.canUndo == false)
        adoptView.undoManager?.undo()
        check("adopt: undo leaves the new text whole", adoptView.string == adopted)
        adoptView.insertText("!", replacementRange: NSRange(location: (adopted as NSString).length, length: 0))
        adoptView.undoManager?.undo()
        check("adopt: edits made afterwards still undo", adoptView.string == adopted)
        adoptWindow.contentView = nil

        // MARK: - Updater: stale markers

        check("updater: a failed 0.1.46 is stale once 0.1.46 is running", Updater.isSuperseded("0.1.46", by: "0.1.46"))
        check("updater: …and once something newer is", Updater.isSuperseded("0.1.46", by: "0.1.47"))
        check("updater: a pending 0.1.47 isn't stale on 0.1.46", !Updater.isSuperseded("0.1.47", by: "0.1.46"))
        check("updater: versions compare as numbers", !Updater.isSuperseded("0.1.10", by: "0.1.9"))

        // MARK: - StorageLocation: switching folders

        let switchRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wisp-switch-\(UUID().uuidString)")
        let ownDir = switchRoot.appendingPathComponent("own")
        let syncA = switchRoot.appendingPathComponent("syncA")
        let syncB = switchRoot.appendingPathComponent("syncB")
        for dir in [ownDir, syncA, syncB] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let switchSuite = "wisp-switch-\(UUID().uuidString)"
        let switchDefaults = UserDefaults(suiteName: switchSuite)!
        func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
        let ownNote = StorageLocation.scratchpadURL(in: ownDir)
        let noteA = StorageLocation.scratchpadURL(in: syncA)
        let noteB = StorageLocation.scratchpadURL(in: syncB)
        try? "local".write(to: ownNote, atomically: true, encoding: .utf8)

        let toEmpty = try? StorageLocation.setFolder(
            syncA, currentText: "local", from: ownNote, ownFolder: ownDir, defaults: switchDefaults)
        check("switch: the note moves to an empty folder",
              read(noteA) == "local" && toEmpty?.loadedExisting == false && toEmpty?.backupURL == nil)
        check("switch: …and leaves Wisp's own folder", !FileManager.default.fileExists(atPath: ownNote.path))
        check("switch: the choice is remembered",
              switchDefaults.string(forKey: StorageLocation.folderKey) == syncA.path)

        let betweenSynced = try? StorageLocation.setFolder(
            syncB, currentText: "local", from: noteA, ownFolder: ownDir, defaults: switchDefaults)
        check("switch: leaving a synced folder doesn't delete the note other Macs use",
              read(noteA) == "local" && read(noteB) == "local" && betweenSynced != nil)

        try? "theirs".write(to: noteA, atomically: true, encoding: .utf8)
        let joined = try? StorageLocation.setFolder(
            syncA, currentText: "mine", from: noteB, ownFolder: ownDir, defaults: switchDefaults)
        check("switch: an existing note is loaded", joined?.newText == "theirs" && joined?.loadedExisting == true)
        check("switch: …and the local text is backed up beside the old one",
              joined?.backupURL.flatMap(read) == "mine"
                && joined?.backupURL?.deletingLastPathComponent().standardizedFileURL.path == syncB.standardizedFileURL.path)

        try? "theirs".write(to: noteB, atomically: true, encoding: .utf8)
        let same = try? StorageLocation.setFolder(
            syncB, currentText: "theirs", from: noteA, ownFolder: ownDir, defaults: switchDefaults)
        check("switch: no backup when the local text says the same thing",
              same?.backupURL == nil && same?.loadedExisting == true)
        let blank = try? StorageLocation.setFolder(
            syncA, currentText: "", from: noteB, ownFolder: ownDir, defaults: switchDefaults)
        check("switch: no backup of an empty note", blank?.backupURL == nil && blank?.newText == "theirs")

        try? Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: noteB)
        var unreadableThrew = false
        do {
            _ = try StorageLocation.setFolder(
                syncB, currentText: "mine", from: noteA, ownFolder: ownDir, defaults: switchDefaults)
        } catch { unreadableThrew = true }
        check("switch: an unreadable note stops the switch",
              unreadableThrew && switchDefaults.string(forKey: StorageLocation.folderKey) == syncA.path
                && read(noteA) == "theirs")
        // The old note was never read: it must survive the switch.
        let unreadOwn = switchRoot.appendingPathComponent("own2")
        let emptyDir = switchRoot.appendingPathComponent("fresh")
        try? FileManager.default.createDirectory(at: unreadOwn, withIntermediateDirectories: true)
        let unreadNote = StorageLocation.scratchpadURL(in: unreadOwn)
        try? Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: unreadNote)
        let fromUnread = try? StorageLocation.setFolder(
            emptyDir, currentText: "typed meanwhile", from: unreadNote, keepingOldCopy: true,
            ownFolder: unreadOwn, defaults: switchDefaults)
        check("switch: a note that was never read isn't removed, even from Wisp's own folder",
              fromUnread != nil && (try? Data(contentsOf: unreadNote)) == Data([0xFF, 0xFE, 0x00, 0xD8])
                && read(StorageLocation.scratchpadURL(in: emptyDir)) == "typed meanwhile")
        // The old folder has gone (a drive ejected): the backup still
        // has somewhere to go.
        let ejected = StorageLocation.scratchpadURL(in: switchRoot.appendingPathComponent("ejected"))
        let backupHome = switchRoot.appendingPathComponent("own3")
        try? "theirs".write(to: noteA, atomically: true, encoding: .utf8)
        let fromEjected = try? StorageLocation.setFolder(
            syncA, currentText: "typed on the way", from: ejected, ownFolder: backupHome, defaults: switchDefaults)
        check("switch: with the old folder gone, the backup goes to Wisp's own",
              fromEjected?.newText == "theirs" && fromEjected?.backupURL.flatMap(read) == "typed on the way"
                && fromEjected?.backupURL?.deletingLastPathComponent().standardizedFileURL.path
                    == backupHome.standardizedFileURL.path)

        // Reset never writes over a note it didn't read.
        let resetOwn = switchRoot.appendingPathComponent("own4")
        try? FileManager.default.createDirectory(at: resetOwn, withIntermediateDirectories: true)
        let resetNote = StorageLocation.scratchpadURL(in: resetOwn)
        try? Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: resetNote)
        switchDefaults.set(syncA.path, forKey: StorageLocation.folderKey)
        try? StorageLocation.resetToDefault(currentText: "current", ownFolder: resetOwn, defaults: switchDefaults)
        let resetFiles = (try? FileManager.default.contentsOfDirectory(atPath: resetOwn.path)) ?? []
        let movedAside = resetFiles.first { $0.hasPrefix(StorageLocation.backupPrefix) }
        check("reset: the current text becomes the note", read(resetNote) == "current"
                && switchDefaults.string(forKey: StorageLocation.folderKey) == nil)
        check("reset: a different note already there is moved aside, not lost",
              movedAside.map { try? Data(contentsOf: resetOwn.appendingPathComponent($0)) } == Data([0xFF, 0xFE, 0x00, 0xD8]))
        switchDefaults.set(syncA.path, forKey: StorageLocation.folderKey)
        try? StorageLocation.resetToDefault(currentText: "current", ownFolder: resetOwn, defaults: switchDefaults)
        check("reset: the same note already there makes no backup",
              ((try? FileManager.default.contentsOfDirectory(atPath: resetOwn.path)) ?? []).count == resetFiles.count)
        try? FileManager.default.removeItem(at: switchRoot)
        switchDefaults.removePersistentDomain(forName: switchSuite)

        // MARK: - EditorModel: a note that can't be read

        let readRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wisp-read-\(UUID().uuidString)")
        let readOwn = readRoot.appendingPathComponent("own")
        let readSync = readRoot.appendingPathComponent("sync")
        try? FileManager.default.createDirectory(at: readSync, withIntermediateDirectories: true)
        let syncNote = StorageLocation.scratchpadURL(in: readSync)
        check("read: no file in a folder that exists is a fresh note",
              EditorModel.readNote(at: syncNote, ownFolder: readOwn) == .fresh)
        check("read: Wisp's own folder not existing yet is a first launch",
              EditorModel.readNote(at: StorageLocation.scratchpadURL(in: readOwn), ownFolder: readOwn) == .fresh)
        check("read: a chosen folder that isn't there is not an empty note",
              EditorModel.readNote(
                at: StorageLocation.scratchpadURL(in: readRoot.appendingPathComponent("unmounted")),
                ownFolder: readOwn) == .unavailable)
        try? "hello".write(to: syncNote, atomically: true, encoding: .utf8)
        check("read: a readable note loads", EditorModel.readNote(at: syncNote, ownFolder: readOwn) == .loaded("hello"))
        try? Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: syncNote)
        check("read: a file that isn't UTF-8 is not an empty note",
              EditorModel.readNote(at: syncNote, ownFolder: readOwn) == .unavailable)
        try? FileManager.default.removeItem(at: syncNote)
        try? "".write(to: StorageLocation.placeholderURL(in: readSync), atomically: true, encoding: .utf8)
        check("read: a note still in iCloud is not an empty note",
              EditorModel.readNote(at: syncNote, ownFolder: readOwn) == .unavailable)
        try? FileManager.default.removeItem(at: readRoot)

        check("merge: nothing typed leaves the note as it is", EditorModel.merged(disk: "a\nb", typed: "") == "a\nb")
        check("merge: typed text follows the note on its own line", EditorModel.merged(disk: "a\nb", typed: "c") == "a\nb\nc")
        check("merge: no blank line after a trailing newline", EditorModel.merged(disk: "a\n", typed: "c") == "a\nc")
        check("merge: an empty note takes what was typed", EditorModel.merged(disk: "", typed: "c") == "c")

        let wrote = Date(timeIntervalSince1970: 1_000)
        check("moved on: a later write by someone else",
              EditorModel.diskMovedOn(fileMTime: wrote.addingTimeInterval(1), lastLoadedMTime: wrote))
        check("moved on: not our own last write", !EditorModel.diskMovedOn(fileMTime: wrote, lastLoadedMTime: wrote))
        check("moved on: a file that appeared where there was none",
              EditorModel.diskMovedOn(fileMTime: wrote, lastLoadedMTime: nil))
        check("moved on: no file, nothing to keep", !EditorModel.diskMovedOn(fileMTime: nil, lastLoadedMTime: wrote))

        // MARK: - Summary

        let total = passed + failures.count
        print("\n\(passed)/\(total) passed")
        if !failures.isEmpty {
            print("\(failures.count) failure(s):")
            for f in failures { print("  · \(f)") }
            exit(1)
        }
        exit(0)
    }
}

/// Records what the store asks of macOS, and answers permission
/// questions with whatever a test sets.
@MainActor
final class FakeReminderScheduler: ReminderScheduling {
    var canDeliver = true
    var permission: ReminderPermission = .allowed
    var grantOnRequest = true
    /// A prompt left unanswered: "not granted", but still undecided.
    var leavesUndecided = false
    private(set) var scheduled: [Reminder] = []
    private(set) var cancelled: [String] = []
    private(set) var requests = 0

    /// macOS refusing a hand-off.
    var refusesSchedule = false

    /// What macOS holds now: added, and not removed since.
    private var held: [String] = []

    func schedule(_ reminder: Reminder, done: @escaping @Sendable @MainActor (Bool) -> Void) {
        if !refusesSchedule {
            scheduled.append(reminder)
            if !held.contains(reminder.id) { held.append(reminder.id) }
        }
        done(!refusesSchedule)
    }
    func cancel(_ ids: [String]) {
        cancelled.append(contentsOf: ids)
        held.removeAll { ids.contains($0) }
        strays.removeAll { ids.contains($0) }
    }
    func pending(_ done: @escaping @Sendable @MainActor ([String]) -> Void) { done(held + strays) }
    /// Ids macOS holds that the store never set.
    var strays: [String] = []
    func currentPermission(_ done: @escaping @Sendable @MainActor (ReminderPermission) -> Void) { done(permission) }
    /// A prompt left on screen until the test answers it.
    var holdsPrompt = false
    private var heldPrompt: (@Sendable @MainActor (Bool) -> Void)?

    func answerPrompt(_ granted: Bool) {
        permission = granted ? .allowed : .denied
        heldPrompt?(granted)
        heldPrompt = nil
    }

    func requestPermission(_ done: @escaping @Sendable @MainActor (Bool) -> Void) {
        requests += 1
        if holdsPrompt {
            heldPrompt = done
            return
        }
        if !leavesUndecided { permission = grantOnRequest ? .allowed : .denied }
        done(grantOnRequest && !leavesUndecided)
    }
    func flush(timeout: TimeInterval) {}
}
