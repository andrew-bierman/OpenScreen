import Foundation

/// Wire-size rules shared by the sender, the receiver framing and tests.
/// The framing encoder is a default `JSONEncoder` (slashes escaped), the same one used here,
/// so sizes measured here match what `ReceiverWire.encode` produces.
public enum ReceiverWireLimit {
    public static let maximum = 16_384
    /// Room kept for the packet wrapper and session metadata around a command.
    public static let envelopeReserve = 1_024

    public static func encodedSize(of command: ReceiverCommand) -> Int? {
        (try? JSONEncoder().encode(command))?.count
    }

    /// True when the command is valid and, with the envelope reserve, fits one frame.
    public static func fits(_ command: ReceiverCommand) -> Bool {
        guard command.isValid, let size = encodedSize(of: command) else { return false }
        return size + envelopeReserve <= maximum
    }
}
