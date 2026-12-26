import AppKit

@MainActor
enum MainMenuBuilder {
    static func make(target: AnyObject) -> NSMenu {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let archiveItem = NSMenuItem(
            title: L10n.text("Archive to Inbox"),
            action: #selector(AppDelegate.archiveToInbox(_:)),
            keyEquivalent: "\r"
        )
        archiveItem.keyEquivalentModifierMask = [.command, .shift]
        archiveItem.target = target
        appMenu.addItem(archiveItem)
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(
            withTitle: L10n.text("Quit Wisp"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: L10n.text("Edit"))
        editMenu.addItem(
            withTitle: L10n.text("Undo"),
            action: NSSelectorFromString("undo:"),
            keyEquivalent: "z"
        )
        let redoItem = NSMenuItem(
            title: L10n.text("Redo"),
            action: NSSelectorFromString("redo:"),
            keyEquivalent: "z"
        )
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(
            withTitle: L10n.text("Cut"),
            action: #selector(NSText.cut(_:)),
            keyEquivalent: "x"
        )
        editMenu.addItem(
            withTitle: L10n.text("Copy"),
            action: #selector(NSText.copy(_:)),
            keyEquivalent: "c"
        )
        editMenu.addItem(
            withTitle: L10n.text("Paste"),
            action: #selector(NSText.paste(_:)),
            keyEquivalent: "v"
        )
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(
            withTitle: L10n.text("Select All"),
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )
        editMenu.addItem(NSMenuItem.separator())
        let findItem = NSMenuItem(
            title: L10n.text("Find"),
            action: #selector(AppDelegate.showFind(_:)),
            keyEquivalent: "f"
        )
        findItem.target = target
        editMenu.addItem(findItem)
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let formatMenuItem = NSMenuItem()
        let formatMenu = NSMenu(title: L10n.text("Format"))
        let boldItem = NSMenuItem(
            title: L10n.text("Bold"),
            action: #selector(AppDelegate.toggleBold(_:)),
            keyEquivalent: "b"
        )
        boldItem.target = target
        formatMenu.addItem(boldItem)
        let italicItem = NSMenuItem(
            title: L10n.text("Italic"),
            action: #selector(AppDelegate.toggleItalic(_:)),
            keyEquivalent: "i"
        )
        italicItem.target = target
        formatMenu.addItem(italicItem)
        formatMenu.addItem(NSMenuItem.separator())
        let taskItem = NSMenuItem(
            title: L10n.text("Toggle Task"),
            action: #selector(AppDelegate.toggleTask(_:)),
            keyEquivalent: "l"
        )
        taskItem.target = target
        formatMenu.addItem(taskItem)
        let dateItem = NSMenuItem(
            title: L10n.text("Insert Today's Date"),
            action: #selector(AppDelegate.insertDate(_:)),
            keyEquivalent: "d"
        )
        dateItem.keyEquivalentModifierMask = [.command, .shift]
        dateItem.target = target
        formatMenu.addItem(dateItem)
        formatMenuItem.submenu = formatMenu
        mainMenu.addItem(formatMenuItem)

        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: L10n.text("View"))
        let smallItem = NSMenuItem(
            title: L10n.text("Small Text"),
            action: #selector(AppDelegate.setSmallFont(_:)),
            keyEquivalent: "1"
        )
        smallItem.target = target
        viewMenu.addItem(smallItem)
        let mediumItem = NSMenuItem(
            title: L10n.text("Default Text Size"),
            action: #selector(AppDelegate.setMediumFont(_:)),
            keyEquivalent: "2"
        )
        mediumItem.target = target
        viewMenu.addItem(mediumItem)
        let largeItem = NSMenuItem(
            title: L10n.text("Large Text"),
            action: #selector(AppDelegate.setLargeFont(_:)),
            keyEquivalent: "3"
        )
        largeItem.target = target
        viewMenu.addItem(largeItem)
        let extraLargeItem = NSMenuItem(
            title: L10n.text("Largest Text"),
            action: #selector(AppDelegate.setExtraLargeFont(_:)),
            keyEquivalent: "4"
        )
        extraLargeItem.target = target
        viewMenu.addItem(extraLargeItem)
        viewMenu.addItem(NSMenuItem.separator())
        for (title, action, key) in [
            (L10n.text("Bigger"), #selector(AppDelegate.makeTextLarger(_:)), "="),
            (L10n.text("Bigger"), #selector(AppDelegate.makeTextLarger(_:)), "+"),
            (L10n.text("Smaller"), #selector(AppDelegate.makeTextSmaller(_:)), "-"),
            (L10n.text("Actual Size"), #selector(AppDelegate.resetTextSize(_:)), "0"),
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = target
            viewMenu.addItem(item)
        }
        viewMenu.addItem(NSMenuItem.separator())
        let centerItem = NSMenuItem(
            title: L10n.text("Center on Screen"),
            action: #selector(AppDelegate.recenterPanel(_:)),
            keyEquivalent: "c"
        )
        centerItem.keyEquivalentModifierMask = [.command, .control]
        centerItem.target = target
        viewMenu.addItem(centerItem)
        let helpItem = NSMenuItem(
            title: L10n.text("Shortcuts"),
            action: #selector(AppDelegate.toggleShortcuts(_:)),
            keyEquivalent: "/"
        )
        helpItem.target = target
        viewMenu.addItem(helpItem)
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        return mainMenu
    }
}
