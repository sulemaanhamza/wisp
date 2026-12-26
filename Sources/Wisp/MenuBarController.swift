import AppKit

@MainActor
final class MenuBarController: NSObject {
    /// Everything the menu can read or do. A struct rather than a
    /// dozen-plus init parameters — the menu kept growing and the call
    /// site had become impossible to read.
    struct Actions {
        var onOpen: () -> Void
        var onArchiveToInbox: () -> Void
        var currentFontFace: () -> FontFace
        var onSelectFontFace: (FontFace) -> Void
        var currentTransparency: () -> Transparency
        var onSelectTransparency: (Transparency) -> Void
        var currentHotKey: () -> HotKey
        var onSetHotKey: () -> Void
        var onShowAbout: () -> Void
        var currentLaunchAtLogin: () -> Bool
        var onToggleLaunchAtLogin: () -> Void
        var currentDismissOnOutsideClick: () -> Bool
        var onToggleDismissOnOutsideClick: () -> Void
        var currentOpensOnPointerScreen: () -> Bool
        var onToggleOpensOnPointerScreen: () -> Void
        var isStorageCustom: () -> Bool
        var onPickStorageLocation: () -> Void
        var onResetStorageLocation: () -> Void
        var onRevealScratchpad: () -> Void
        var onRevealInbox: () -> Void
        var onRevealHistory: () -> Void
    }

    private let statusItem: NSStatusItem
    private let actions: Actions

    init(actions: Actions) {
        self.actions = actions
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            // SF Symbol `wind` reads as "wisp" — a single curved stroke,
            // simpler and more on-brand than the default pencil glyph.
            let image = NSImage(systemSymbolName: "wind", accessibilityDescription: "Wisp")
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(handleClick)
            // Receive right-click too so we can show a context menu with Quit.
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func handleClick() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showContextMenu()
        } else {
            actions.onOpen()
        }
    }

    @objc private func openFromMenu() { actions.onOpen() }
    @objc private func handleArchive() { actions.onArchiveToInbox() }
    @objc private func handleSetHotKey() { actions.onSetHotKey() }
    @objc private func handleShowAbout() { actions.onShowAbout() }
    @objc private func handleToggleLaunchAtLogin() { actions.onToggleLaunchAtLogin() }
    @objc private func handleToggleDismissOnOutsideClick() { actions.onToggleDismissOnOutsideClick() }
    @objc private func handleToggleOpensOnPointerScreen() { actions.onToggleOpensOnPointerScreen() }
    @objc private func handlePickStorageLocation() { actions.onPickStorageLocation() }
    @objc private func handleResetStorageLocation() { actions.onResetStorageLocation() }
    @objc private func handleRevealScratchpad() { actions.onRevealScratchpad() }
    @objc private func handleRevealInbox() { actions.onRevealInbox() }
    @objc private func handleRevealHistory() { actions.onRevealHistory() }

    @objc private func selectFontFace(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let face = FontFace(rawValue: raw)
        else { return }
        actions.onSelectFontFace(face)
    }

    @objc private func selectTransparency(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let level = Transparency(rawValue: raw)
        else { return }
        actions.onSelectTransparency(level)
    }

    /// Built fresh on every right-click, so checkmarks and the shortcut
    /// are always current without any menu-delegate bookkeeping.
    /// Grouped: actions, appearance, behaviour, setup, about.
    private func showContextMenu() {
        let menu = NSMenu()

        // The global shortcut shows where macOS shows shortcuts. Keys a
        // menu can't draw that way (F-keys, arrows, Return) are spelled
        // out in the title instead, so it's never missing.
        let hotKey = actions.currentHotKey()
        let equivalent = hotKey.menuKeyEquivalent
        let open = item(
            equivalent == nil ? L10n.text("Open Wisp  (%@)", hotKey.displayString) : L10n.text("Open Wisp"),
            #selector(openFromMenu), symbol: "macwindow"
        )
        if let (key, modifiers) = equivalent {
            open.keyEquivalent = key
            open.keyEquivalentModifierMask = modifiers
        }
        menu.addItem(open)

        let archive = item(L10n.text("Archive to Inbox"), #selector(handleArchive), key: "\r", symbol: "tray.and.arrow.down")
        archive.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(archive)

        menu.addItem(NSMenuItem.separator())

        menu.addItem(submenu(L10n.text("Font"), symbol: "textformat", options: FontFace.allCases,
                             title: { $0.displayName },
                             value: { $0.rawValue },
                             isOn: { $0 == self.actions.currentFontFace() },
                             action: #selector(selectFontFace(_:))))

        menu.addItem(submenu(L10n.text("Transparency"), symbol: "square.on.square", options: Transparency.allCases,
                             title: { $0.displayName },
                             value: { $0.rawValue },
                             isOn: { $0 == self.actions.currentTransparency() },
                             action: #selector(selectTransparency(_:))))

        menu.addItem(NSMenuItem.separator())

        let launch = item(L10n.text("Launch at Login"), #selector(handleToggleLaunchAtLogin))
        launch.state = actions.currentLaunchAtLogin() ? .on : .off
        menu.addItem(launch)

        let outside = item(L10n.text("Close When Clicking Outside"), #selector(handleToggleDismissOnOutsideClick))
        outside.state = actions.currentDismissOnOutsideClick() ? .on : .off
        menu.addItem(outside)

        let pointer = item(L10n.text("Open on Pointer's Screen"), #selector(handleToggleOpensOnPointerScreen))
        pointer.state = actions.currentOpensOnPointerScreen() ? .on : .off
        menu.addItem(pointer)

        menu.addItem(NSMenuItem.separator())

        menu.addItem(item(L10n.text("Set Shortcut…"), #selector(handleSetHotKey), symbol: "command"))
        menu.addItem(item(L10n.text("Storage Location…"), #selector(handlePickStorageLocation), symbol: "folder"))
        if actions.isStorageCustom() {
            menu.addItem(item(L10n.text("Reset Storage Location"), #selector(handleResetStorageLocation)))
        }

        // One submenu instead of three top-level "Reveal …" items.
        let revealItem = NSMenuItem(title: L10n.text("Reveal in Finder"), action: nil, keyEquivalent: "")
        setSymbol("magnifyingglass", on: revealItem)
        let reveal = NSMenu(title: L10n.text("Reveal in Finder"))
        reveal.addItem(item(L10n.text("Scratchpad"), #selector(handleRevealScratchpad)))
        reveal.addItem(item(L10n.text("Inbox"), #selector(handleRevealInbox)))
        reveal.addItem(item(L10n.text("History"), #selector(handleRevealHistory)))
        revealItem.submenu = reveal
        menu.addItem(revealItem)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(item(L10n.text("About Wisp"), #selector(handleShowAbout), symbol: "info.circle"))
        let quit = NSMenuItem(
            title: L10n.text("Quit Wisp"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        setSymbol("power", on: quit)
        menu.addItem(quit)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    /// macOS 26 menus carry an icon beside each top-level command;
    /// earlier releases don't, and an icon there looks out of place.
    private func setSymbol(_ name: String?, on item: NSMenuItem) {
        guard let name, #available(macOS 26, *) else { return }
        item.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }

    private func item(
        _ title: String, _ action: Selector, key: String = "", symbol: String? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        setSymbol(symbol, on: item)
        return item
    }

    private func submenu<T>(
        _ title: String,
        symbol: String? = nil,
        options: [T],
        title titleFor: (T) -> String,
        value: (T) -> String,
        isOn: (T) -> Bool,
        action: Selector
    ) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        setSymbol(symbol, on: parent)
        let menu = NSMenu(title: title)
        for option in options {
            let child = item(titleFor(option), action)
            child.representedObject = value(option)
            child.state = isOn(option) ? .on : .off
            menu.addItem(child)
        }
        parent.submenu = menu
        return parent
    }
}
