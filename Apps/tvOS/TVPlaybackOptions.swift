import SwiftUI
import CastCore

/// Subtitle and queue controls under the single player, for a viewer without the phone in hand.
struct TVPlaybackOptions: View {
    let host: ReceiverHost

    static func isNeeded(for host: ReceiverHost) -> Bool {
        !host.subtitleChoices.isEmpty || host.sessionAuthority.queue.items.count > 1
    }

    /// What VoiceOver reads as the menu's value.
    static func selectedName(_ index: Int?, in choices: [String]) -> String {
        guard let index, choices.indices.contains(index) else { return "Off" }
        return choices[index]
    }

    var body: some View {
        let choices = host.subtitleChoices
        if !choices.isEmpty, let itemID = host.sessionAuthority.currentItemID {
            Menu("Subtitles", systemImage: "captions.bubble") {
                Picker("Subtitles", selection: Binding(
                    get: { host.selectedSubtitleIndex },
                    set: { host.chooseSubtitleOnTV($0, itemID: itemID) }
                )) {
                    Text("Off").tag(Int?.none)
                    ForEach(Array(choices.enumerated()), id: \.offset) { index, name in
                        Text(name).tag(Int?.some(index))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            .accessibilityValue(Self.selectedName(host.selectedSubtitleIndex, in: choices))
            .accessibilityHint("Chooses a subtitle track or turns subtitles off")
            .accessibilityIdentifier("tvSubtitleMenu")
        }
        if host.sessionAuthority.queue.items.count > 1 {
            // Icons only, because the bar also holds the connection, the queue position and the phones.
            Button("Previous Video", systemImage: "backward.end.fill") { host.playPreviousOnTV() }
                .labelStyle(.iconOnly)
                .disabled(!host.canPlayPrevious)
                .accessibilityHint("Plays the previous video in the queue")
                .accessibilityIdentifier("tvPreviousVideo")
            Button("Next Video", systemImage: "forward.end.fill") { host.playNextOnTV() }
                .labelStyle(.iconOnly)
                .disabled(!host.canPlayNext)
                .accessibilityHint("Plays the next video in the queue")
                .accessibilityIdentifier("tvNextVideo")
        }
    }
}
