import AppKit
import Combine
import OpenOrbitalSettingsUI

/// The settings window's toolbar: General and Devices as tabs, as macOS's own settings windows have them (the owner's
/// ruling of 2026-12-19; FigCraft page "Settings · General and Devices", T01). The chosen tab follows
/// `SettingsStore.section` both ways, and the window's title is the chosen tab's name.
@MainActor
final class SettingsToolbar: NSObject, NSToolbarDelegate {
    private let store: SettingsStore
    private weak var window: NSWindow?
    private var watch: AnyCancellable?

    init(store: SettingsStore, window: NSWindow) {
        self.store = store
        self.window = window
        super.init()
        let toolbar = NSToolbar(identifier: "OpenOrbitalSettings")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window.toolbarStyle = .preference
        window.toolbar = toolbar
        watch = store.$section.sink { [weak self] section in self?.show(section) }
    }

    private static func identifier(_ section: SettingsSection) -> NSToolbarItem.Identifier { .init("section." + section.rawValue) }

    private func show(_ section: SettingsSection) {
        window?.toolbar?.selectedItemIdentifier = Self.identifier(section)
        window?.title = section.title
    }

    /// The language changed: new labels and title.
    func languageChanged() {
        for item in window?.toolbar?.items ?? [] {
            if let section = SettingsSection.allCases.first(where: { Self.identifier($0) == item.itemIdentifier }) { item.label = section.title }
        }
        window?.title = store.section.title
    }

    @objc private func choose(_ item: NSToolbarItem) {
        guard let section = SettingsSection.allCases.first(where: { Self.identifier($0) == item.itemIdentifier }) else { return }
        store.section = section
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let section = SettingsSection.allCases.first(where: { Self.identifier($0) == id }) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = section.title
        item.image = NSImage(systemSymbolName: section.symbol, accessibilityDescription: nil)
        item.target = self
        item.action = #selector(choose(_:))
        return item
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { SettingsSection.allCases.map(Self.identifier) }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { SettingsSection.allCases.map(Self.identifier) }
    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { SettingsSection.allCases.map(Self.identifier) }
}
