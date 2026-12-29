import SwiftUI

/// Applies native Liquid Glass on iOS 26 / tvOS 26+ with an `.ultraThinMaterial` fallback on earlier releases.
struct OpenScreenGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let includeLegacyRim: Bool

    init(in shape: S, includeLegacyRim: Bool = false) {
        self.shape = shape
        self.includeLegacyRim = includeLegacyRim
    }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, tvOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay {
                    if includeLegacyRim {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.22), Color.white.opacity(0.05)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.25
                        )
                    }
                }
        }
    }
}

extension View {
    func openScreenGlassSurface<S: InsettableShape>(in shape: S, includeLegacyRim: Bool = false) -> some View {
        modifier(OpenScreenGlassSurfaceModifier(in: shape, includeLegacyRim: includeLegacyRim))
    }
}
