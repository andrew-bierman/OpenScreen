import SwiftUI
import GoogleCastDynamic

struct GoogleCastMiniControls: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> GCKUIMiniMediaControlsViewController {
        GCKCastContext.sharedInstance().createMiniMediaControlsViewController()
    }
    func updateUIViewController(_ controller: GCKUIMiniMediaControlsViewController, context: Context) {}
}
