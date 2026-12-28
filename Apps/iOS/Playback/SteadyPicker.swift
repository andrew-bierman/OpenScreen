import SwiftUI

/// A menu picker that is rebuilt only when what it shows changes.
///
/// The views around it update every second or faster during playback, and rebuilding an open menu drops the tap on it.
/// The closure is not compared, so anything it captures besides reference types needs an `id` on this view.
struct SteadyPicker<Value: Hashable & Sendable>: View, Equatable {
    struct Option: Equatable, Sendable {
        let label: String
        let value: Value
    }

    let title: String
    let options: [Option]
    let selection: Value
    let onSelect: (Value) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.title == rhs.title && lhs.options == rhs.options && lhs.selection == rhs.selection
    }

    var body: some View {
        Picker(title, selection: Binding(get: { selection }, set: { onSelect($0) })) {
            ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
        }
    }
}
