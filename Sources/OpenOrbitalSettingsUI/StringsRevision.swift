import Combine
import Foundation
import OpenOrbitalCore

/// The revision of a `Strings` for SwiftUI: a root view holds one as `@StateObject` and reads `revision` (or just
/// observes it), so a language change redraws the view without a restart (docs/history/DESIGN-languages.md, "Changing language
/// without a restart").
@MainActor
public final class StringsRevision: ObservableObject {
    @Published public private(set) var revision: Int
    private var subscription: AnyCancellable?

    public init(_ strings: Strings = .shared) {
        revision = strings.revision
        subscription = NotificationCenter.default.publisher(for: Strings.didChange, object: strings)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.revision = strings.revision }
            }
    }
}
