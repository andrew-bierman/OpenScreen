import CastCore
import SwiftUI

/// The TV's queue. A TV that sends no list gets the controls that every version understands.
struct TVQueueSection: View {
    let model: NativeReceiverModel
    let status: ReceiverStatus
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Section {
            Text(status.queueCount == 1 ? "1 item in TV queue" : "\(status.queueCount) items in TV queue")
            if let queue = status.queue {
                ForEach(Array(queue.items.enumerated()), id: \.element.id) { offset, item in
                    row(item, number: queue.firstIndex + offset + 1)
                }
                if let hidden = hiddenText(queue) {
                    Text(hidden).font(.footnote).foregroundStyle(.secondary)
                }
            } else if !status.isMultiview {
                Button("Next queued source") { model.send(.next) }
                Button("Remove current source", role: .destructive) { model.send(.removeCurrent) }
            }
        } header: {
            Text("TV queue")
        } footer: {
            if status.isMultiview { Text("The queue waits until you exit Multiview.") }
        }
    }

    private func row(_ item: ReceiverQueueEntry, number: Int) -> some View {
        let isCurrent = item.id == status.currentID
        let title = item.title.isEmpty ? "Video" : item.title
        return Button {
            if !isCurrent { model.send(.playItem(item.id)) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(number)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(isCurrent ? Color.white : Color.secondary)
                    .frame(minWidth: 24, minHeight: 24)
                    .background(
                        isCurrent ? Color.accentColor : Color.secondary.opacity(0.14),
                        in: Circle()
                    )
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).foregroundStyle(status.isMultiview ? .secondary : .primary).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    if isCurrent {
                        Label("Current video", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .disabled(status.isMultiview)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(number), \(title)\(isCurrent ? ", current video" : "")")
        .accessibilityHint(isCurrent || status.isMultiview ? "" : "Plays this video on the TV")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityIdentifier("tvQueueRow")
        .swipeActions(allowsFullSwipe: false) {
            if !status.isMultiview {
                Button("Remove", role: .destructive) { model.send(.removeItem(item.id)) }
                    .accessibilityLabel("Remove \(title) from TV queue")
            }
        }
    }

    private func hiddenText(_ queue: ReceiverQueueWindow) -> String? {
        let earlier = queue.firstIndex
        let later = status.queueCount - queue.firstIndex - queue.items.count
        return switch (earlier > 0, later > 0) {
        case (true, true): "Not listed here: \(earlier) earlier and \(later) later."
        case (true, false): "Not listed here: \(earlier) earlier."
        case (false, true): "Not listed here: \(later) later."
        case (false, false): nil
        }
    }
}
