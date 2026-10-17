public enum PlaybackPhase: Equatable, Sendable { case idle, loading, playing, paused, disconnected, failed(String) }
