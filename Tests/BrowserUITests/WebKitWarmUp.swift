import XCTest

@MainActor enum WebKitWarmUp {
    /// The first page load after a simulator boots can stall: `Media: 0` outlasted a 300 s wait in run 51717706646,
    /// and every later launch in that run found the video. Absorb that load here, without asserting,
    /// so each test still requires discovery from its own launch.
    static func run() {
        let app = XCUIApplication()
        app.launchArguments = ["--fixture-url", "http://127.0.0.1:8765/dynamic"]
        app.launch()
        _ = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Media:' AND label != 'Media: 0'"))
            .firstMatch.waitForExistence(timeout: 240)
        app.terminate()
    }
}
