import Foundation
import OpenOrbitalCore

/// The pane's added recipes (docs/history/DESIGN-stage-B.md 4.3, step 6): the pane runs in System Settings' process with its own
/// registry. It reads `recipes.approved` and `Approved/` through `RecipeApprovals.read()` (writing nothing), off the main
/// thread, at start and whenever the app posts `recipesChanged`. It never adds, removes or approves.
public final class PaneRecipes: @unchecked Sendable {
    let approvals: RecipeApprovals
    let registry: RecipeRegistry
    private let queue = DispatchQueue(label: "com.kdrtt.openorbital.pane.recipes", qos: .userInitiated)
    private var observer: NSObjectProtocol?
    /// After each read (on the main thread): the General page reads the waiting files again.
    private let after: @MainActor @Sendable () -> Void

    public init(approvals: RecipeApprovals, registry: RecipeRegistry = .shared, after: @escaping @MainActor @Sendable () -> Void = {}) {
        self.approvals = approvals; self.registry = registry; self.after = after
        registry.setUserLoader { approvals.read() }
    }

    deinit { if let observer { DistributedNotificationCenter.default().removeObserver(observer) } }

    /// Reads now and from now on whenever the app says the recipes changed.
    public func start() {
        observer = DistributedNotificationCenter.default().addObserver(forName: SettingsLink.recipesChanged, object: nil, queue: nil) { [weak self] _ in
            self?.reload()
        }
        reload()
    }

    public func reload() {
        queue.async { [registry, after] in
            registry.reloadUserRecipes()
            DispatchQueue.main.async { MainActor.assumeIsolated { after() } }
        }
    }
}
