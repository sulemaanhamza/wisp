import AppKit
import Carbon.HIToolbox
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, UNUserNotificationCenterDelegate {
    let model = EditorModel()
    let updater = Updater()
    private var menuBarController: MenuBarController?
    private var panelController: PanelController?
    private let hotKey = HotKeyMonitor()
    /// A reminder clicked before the panel existed — the click that
    /// launched Wisp. Opened once launching finishes.
    private var pendingReminderID: String?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Set before launching finishes, or a click that launched Wisp
        // never arrives (seen in the spike). Only in a real app bundle:
        // anywhere else, merely asking for the center kills the process.
        if SystemReminderScheduler.isAppBundle {
            UNUserNotificationCenter.current().delegate = self
        }
        SystemReminderScheduler.registerActions()
        CaretTextView.reminderLabel = { line in
            ReminderStore.shared.label(forLine: line).map {
                TrailingLabel(
                    full: $0.text() + ($0.namesTime && Reminders.asksToRepeat(line) ? L10n.text(", once") : ""),
                    short: $0.shortText(), symbol: $0.symbol, ticksLine: $0.ticksLine
                )
            }
        }
        updater.beforeExit = { [weak self] in self?.prepareToExit() }
        let timeChanged: @Sendable (Notification) -> Void = { _ in
            MainActor.assumeIsolated { ReminderStore.shared.timeChanged() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: timeChanged
        )
        NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main, using: timeChanged)
        NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main, using: timeChanged)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenuBuilder.make(target: self)
        let panel = PanelController(model: model, updater: updater)
        panelController = panel
        menuBarController = MenuBarController(actions: .init(
            onOpen: { [weak panel] in panel?.toggle() },
            onArchiveToInbox: { [weak self, weak panel] in
                panel?.openIfNeeded()
                self?.model.archiveToInbox()
            },
            currentFontFace: { [weak self] in self?.model.fontFace ?? .charter },
            onSelectFontFace: { [weak self] face in self?.model.fontFace = face },
            currentTransparency: { [weak self] in self?.model.transparency ?? .subtle },
            onSelectTransparency: { [weak self] level in self?.model.transparency = level },
            currentHotKey: { [weak self] in self?.model.hotKey ?? .default },
            onSetHotKey: { [weak self, weak panel] in
                panel?.openIfNeeded()
                self?.model.showHotKeyCapture = true
            },
            onShowAbout: { [weak self, weak panel] in
                // The Wisp panel is .floating-level so the standard
                // about panel (which opens at .normal) gets stuck
                // behind it. Dismissing first gives the about panel
                // the screen; user re-summons Wisp afterwards.
                panel?.dismiss()
                self?.showStandardAboutPanel()
            },
            currentLaunchAtLogin: { LaunchAtLogin.isEnabled },
            onToggleLaunchAtLogin: {
                LaunchAtLogin.setEnabled(!LaunchAtLogin.isEnabled)
            },
            currentDismissOnOutsideClick: { [weak self] in self?.model.dismissOnOutsideClick ?? false },
            onToggleDismissOnOutsideClick: { [weak self] in
                self?.model.dismissOnOutsideClick.toggle()
            },
            currentOpensOnPointerScreen: { [weak self] in self?.model.opensOnPointerScreen ?? false },
            onToggleOpensOnPointerScreen: { [weak self] in
                self?.model.opensOnPointerScreen.toggle()
            },
            isStorageCustom: { StorageLocation.isCustom },
            onPickStorageLocation: { [weak self] in
                self?.pickStorageLocation()
            },
            onResetStorageLocation: { [weak self] in
                self?.resetStorageLocation()
            },
            onRevealScratchpad: {
                NSWorkspace.shared.activateFileViewerSelecting([StorageLocation.currentURL])
            },
            onRevealInbox: { Inbox.revealInFinder() },
            onRevealHistory: { Snapshots.revealInFinder() }
        ))

        // Initial registration uses whatever the model loaded from
        // UserDefaults (or HotKey.default if it's a fresh install). If
        // even this fails — e.g. user's saved binding is now claimed by
        // some other app — we leave the app without a hotkey; the user
        // can rebind via the right-click menu.
        _ = registerHotKey(model.hotKey)

        // Mediator the capture overlay calls when the user picks a
        // combo. Tries Carbon registration; on failure we restore the
        // previous binding and surface a user-readable error.
        model.tryUpdateHotKey = { [weak self] hk in
            guard let self else { return L10n.text("Internal error") }
            if self.registerHotKey(hk) {
                self.model.hotKey = hk
                return nil
            }
            // New binding rejected by Carbon — usually means another
            // app or macOS itself owns it. Re-register the previous
            // one so the user isn't left without any hotkey.
            _ = self.registerHotKey(self.model.hotKey)
            return L10n.text("%@ is already used by another app or macOS. Try another combo.", hk.displayString)
        }

        Task { await updater.check() }

        // Open the panel for user-initiated launches (clicked from
        // Applications, Spotlight, Finder). When macOS auto-launches us
        // at login the key is false — we stay quiet in the menu bar so
        // login isn't noisy.
        if LaunchSource.isUserInitiated(launchUserInfo: notification.userInfo) {
            presentForUserAction()
        }
        // A reminder left waiting on an unanswered prompt asks again.
        ReminderStore.shared.refreshPermission(askIfUndecided: true)
        if let id = pendingReminderID {
            pendingReminderID = nil
            openReminder(id: id)
        }
    }

    // MARK: Reminders

    /// A reminder's notification was clicked: open the panel on its line.
    private func openReminder(id: String) {
        guard panelController != nil else {
            pendingReminderID = id
            return
        }
        presentForUserAction()
        model.showReminder(id: id)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let id = response.notification.request.identifier
        let done = response.actionIdentifier == SystemReminderScheduler.doneAction
        completionHandler()
        Task { @MainActor in
            // Done ticks the line and leaves Wisp where it was; the
            // notification itself opens Wisp on the line.
            if done {
                self.model.markReminderDone(id: id)
            } else {
                self.openReminder(id: id)
            }
        }
    }

    /// Due while Wisp is running: still shown as a banner, and its line
    /// now reads "sent".
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
        Task { @MainActor in ReminderStore.shared.changed() }
    }

    /// Re-launching the app while it's already running (Spotlight,
    /// Finder double-click) hits this. Treat it as "open the panel."
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        presentForUserAction()
        return true
    }

    /// Bring Wisp to the front and show the panel. Used on first
    /// user-initiated launch and on re-activation. The hotkey-summon
    /// path stays separate (toggle()) so it doesn't steal focus from
    /// whatever app the user was in when they pressed ⌥Space.
    private func presentForUserAction() {
        NSApp.activate(ignoringOtherApps: true)
        panelController?.openIfNeeded()
    }

    @discardableResult
    private func registerHotKey(_ hk: HotKey) -> Bool {
        hotKey.register(keyCode: hk.keyCode, modifiers: hk.modifiers) { [weak self] in
            self?.panelController?.toggle()
        }
    }

    @objc func archiveToInbox(_ sender: Any?) {
        panelController?.openIfNeeded()
        model.archiveToInbox()
    }

    @objc func showFind(_ sender: Any?) {
        panelController?.openIfNeeded()
        model.openFind()
    }

    @objc func toggleShortcuts(_ sender: Any?) {
        panelController?.openIfNeeded()
        if model.showHelp { model.closeHelp() } else { model.openHelp() }
    }

    @objc func recenterPanel(_ sender: Any?) {
        panelController?.openIfNeeded()
        panelController?.recenter()
    }

    @objc func setSmallFont(_ sender: Any?) { model.fontSize = .small }
    @objc func setMediumFont(_ sender: Any?) { model.fontSize = .medium }
    @objc func setLargeFont(_ sender: Any?) { model.fontSize = .large }
    @objc func setExtraLargeFont(_ sender: Any?) { model.fontSize = .extraLarge }
    @objc func makeTextLarger(_ sender: Any?) { model.makeTextLarger() }
    @objc func makeTextSmaller(_ sender: Any?) { model.makeTextSmaller() }
    @objc func resetTextSize(_ sender: Any?) { model.resetTextSize() }

    @objc func insertDate(_ sender: Any?) {
        guard let textView = scratchpadTextView() else { return }
        textView.insertText(LineEditing.dateStamp(), replacementRange: textView.selectedRange())
    }

    /// ⌘L and ⇧⌘D act only on the note, not on the find field.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleTask(_:)), #selector(insertDate(_:)):
            return scratchpadTextView() != nil
        default:
            return true
        }
    }

    @objc func toggleTask(_ sender: Any?) {
        guard let textView = scratchpadTextView() else { return }
        LineEditing.apply(
            LineEditing.toggleTask(in: textView.string, selection: textView.selectedRange()),
            to: textView
        )
    }

    /// The scratchpad's text view, or nil when focus is somewhere else.
    /// The find field is an NSTextView too — without the field-editor
    /// check, hitting Bold while searching wrapped the *query* in
    /// asterisks.
    private func scratchpadTextView() -> NSTextView? {
        guard let textView = NSApp.keyWindow?.firstResponder as? NSTextView,
              !textView.isFieldEditor else { return nil }
        return textView
    }

    @objc func toggleBold(_ sender: Any?) {
        guard let textView = scratchpadTextView() else { return }
        MarkdownWrap.toggle(in: textView, marker: "**")
    }

    @objc func toggleItalic(_ sender: Any?) {
        guard let textView = scratchpadTextView() else { return }
        MarkdownWrap.toggle(in: textView, marker: "*")
    }

    func applicationWillTerminate(_ notification: Notification) {
        prepareToExit()
    }

    /// Everything that must happen before Wisp goes — quitting, or
    /// restarting into an update, which exits without terminating:
    /// finish the line being written (setting its reminder), flush the
    /// pending save, and give macOS a moment to take any reminder just
    /// handed over.
    private func prepareToExit() {
        model.editor?.finishEditing()
        model.flushSave()
        ReminderStore.shared.flush()
    }

    /// Open an NSOpenPanel for the user to pick a folder. If the
    /// chosen folder already contains a scratchpad.md, confirm before
    /// adopting it (the local text gets backed up either way). The
    /// panel's sidebar shows iCloud Drive as a one-click destination,
    /// so users wanting iCloud sync just navigate there.
    private func pickStorageLocation() {
        // Make sure the panel is open and active so NSOpenPanel attaches
        // somewhere visible; otherwise it can sit behind the desktop.
        panelController?.openIfNeeded()
        NSApp.activate(ignoringOtherApps: true)

        let openPanel = NSOpenPanel()
        openPanel.title = L10n.text("Choose Wisp's Storage Folder")
        openPanel.prompt = L10n.text("Choose")
        openPanel.message = L10n.text("Pick a folder for scratchpad.md. One inside iCloud Drive or Dropbox syncs it across Macs; one inside an Obsidian vault makes it a note there.")
        openPanel.canChooseFiles = false
        openPanel.canChooseDirectories = true
        openPanel.canCreateDirectories = true
        openPanel.allowsMultipleSelection = false
        openPanel.directoryURL = StorageLocation.currentFolder

        guard openPanel.runModal() == .OK, let folder = openPanel.url else { return }

        if StorageLocation.hasScratchpad(in: folder) {
            let alert = NSAlert()
            alert.messageText = L10n.text("A scratchpad already exists in this folder")
            alert.informativeText = L10n.text("Use the existing one? Your current text will be saved as a backup file in the previous location.")
            alert.addButton(withTitle: L10n.text("Use Existing"))
            alert.addButton(withTitle: L10n.text("Cancel"))
            alert.alertStyle = .informational
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        do {
            let result = try StorageLocation.setFolder(
                folder, currentText: model.text, keepingOldCopy: model.noteUnavailable
            )
            if result.loadedExisting {
                model.adoptLoadedText(result.newText)
            } else {
                // Refresh mtime baseline so the next reloadFromDiskIfChanged
                // doesn't trip on the file we just wrote.
                model.adoptLoadedText(model.text)
            }
            if let backupURL = result.backupURL {
                let alert = NSAlert()
                alert.messageText = L10n.text("Local text saved as backup")
                alert.informativeText = L10n.text("Your previous scratchpad was saved to:\n%@", backupURL.path)
                alert.addButton(withTitle: L10n.text("OK"))
                alert.alertStyle = .informational
                _ = alert.runModal()
            }
        } catch {
            let alert = NSAlert(error: error)
            _ = alert.runModal()
        }
    }

    private func resetStorageLocation() {
        do {
            try StorageLocation.resetToDefault(currentText: model.text)
            model.adoptLoadedText(model.text)
        } catch {
            let alert = NSAlert(error: error)
            _ = alert.runModal()
        }
    }

    private func showStandardAboutPanel() {
        let credits = NSMutableAttributedString(
            string: L10n.text("A scratchpad one keypress away. MIT licensed.\n"),
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        credits.append(NSAttributedString(
            string: "github.com/sulemaanhamza/wisp",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .link: URL(string: "https://github.com/sulemaanhamza/wisp")!,
            ]
        ))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        credits.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: credits.length))
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Wisp",
            .applicationVersion: version,
            .credits: credits,
            .init(rawValue: "Copyright"): "© 2026 Suleman Hamza",
        ])
    }
}
