import SwiftUI
import AVKit

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = true
        view.accessibilityLabel = "Choose an AirPlay TV"
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
