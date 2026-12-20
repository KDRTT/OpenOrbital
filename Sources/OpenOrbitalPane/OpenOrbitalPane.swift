import AppKit
import PreferencePanes
import SwiftUI
import OpenOrbitalCore
import OpenOrbitalSettingsUI

/// Open Orbital's page in System Settings. It runs inside Apple's settings host, not inside the app: it only shows and
/// saves settings (in the app's defaults domain) and tells the running app with a distributed notification.
/// It never touches a device, and never adds, reviews or removes a recipe (those buttons open the app).
/// Not affiliated with Anthropic, 3Dconnexion or Apple.
@objc(OpenOrbitalPane)
public final class OpenOrbitalPane: NSPreferencePane {
    private var recipes: PaneRecipes?

    public override func loadMainView() -> NSView {
        let (view, recipes) = MainActor.assumeIsolated { () -> (NSView, PaneRecipes?) in
            let defaults = UserDefaults(suiteName: SettingsLink.domain) ?? .standard
            let store = SettingsStore(defaults: defaults)
            let approvals = (try? AppFolders.standard()).map { RecipeApprovals(folders: $0, settings: store.settings) }
            let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: SettingsLink.domain)
            let general = GeneralStore(settings: store, manager: nil, startAtLogin: nil, approvals: approvals,
                                       assistantHelper: app.map(AssistantsModel.helper(in:)))
            let recipes = approvals.map { PaneRecipes(approvals: $0) { [weak general] in general?.refreshWaiting() } }
            recipes?.start()
            // Fixed width (fits System Settings' visible page width with room on both sides), height follows the window; the form scrolls inside.
            let hosting = NSHostingView(rootView: DeviceSettingsView(store: store, general: general)
                .frame(width: 620).frame(minHeight: 560, maxHeight: .infinity))
            hosting.frame = NSRect(x: 0, y: 0, width: 620, height: 820)
            hosting.autoresizingMask = [.height]
            return (hosting, recipes)
        }
        self.recipes = recipes
        mainView = view
        return view
    }
}
