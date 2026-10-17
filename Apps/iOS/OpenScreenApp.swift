import SwiftUI

@main
struct OpenScreenApp: App {
    @UIApplicationDelegateAdaptor(CastApplicationDelegate.self) private var appDelegate
    var body: some Scene { WindowGroup { AppView() } }
}
