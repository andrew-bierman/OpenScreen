import SwiftUI
import GoogleCastDynamic

struct GoogleCastButton: UIViewRepresentable {
    func makeUIView(context: Context) -> GCKUICastButton {
        let button = GCKUICastButton(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        button.accessibilityIdentifier = "googleCastButton"
        button.accessibilityLabel = "Google Cast devices"
        return button
    }
    func updateUIView(_ view: GCKUICastButton, context: Context) {}
}
