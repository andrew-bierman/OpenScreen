import SwiftUI

#if QUALIFICATION_SYNTHETIC_PERSISTENCE
#if !DEBUG || !targetEnvironment(simulator)
#error("Synthetic persistence qualification is restricted to Debug simulator builds")
#endif

// A deliberately empty test host: no delegate, AppView, controllers, or persisted state.
@main
struct OpenScreenApp: App {
    @MainActor private(set) static var syntheticHostInitialized = false

    init() {
        precondition(ProcessInfo.processInfo.environment["OPENSCREEN_SYNTHETIC_PERSISTENCE"] == "1",
                     "Synthetic host requires explicit qualification test environment")
        Self.syntheticHostInitialized = true
    }

    var body: some Scene { WindowGroup { Color.clear } }
}
#else
@main
struct OpenScreenApp: App {
    @UIApplicationDelegateAdaptor(CastApplicationDelegate.self) private var appDelegate
    var body: some Scene { WindowGroup { AppView() } }
}
#endif
