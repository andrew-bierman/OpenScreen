import SwiftUI
import UIKit

/// Hides private playback while its scene is not active, so the app switcher never shows it.
/// A window of its own also covers anything the player presents, such as system full screen, which sits above
/// every SwiftUI overlay.
@MainActor
final class PrivatePlaybackCover: NSObject {
    private var isNeeded: () -> Bool = { false }
    private var window: UIWindow?
    private var started = false

    func start(isNeeded: @escaping () -> Bool) {
        self.isNeeded = isNeeded
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sceneWillDeactivate), name: UIScene.willDeactivateNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneDidActivate), name: UIScene.didActivateNotification, object: nil)
    }

    @objc private func sceneWillDeactivate(_ notification: Notification) {
        guard window == nil, isNeeded(), let scene = notification.object as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: Text("Private playback")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background, ignoresSafeAreaEdges: .all))
        window.isHidden = false
        self.window = window
    }

    @objc private func sceneDidActivate(_ notification: Notification) {
        window?.isHidden = true
        window = nil
    }
}
