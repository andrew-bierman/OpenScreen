import SwiftUI

/// Applies native Liquid Glass on iOS 26 / tvOS 26+ with an `.ultraThinMaterial` fallback on earlier releases.
struct OpenScreenGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let tint: Color?
    let includeLegacyRim: Bool

    init(in shape: S, tint: Color? = nil, includeLegacyRim: Bool = false) {
        self.shape = shape
        self.tint = tint
        self.includeLegacyRim = includeLegacyRim
    }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, tvOS 26.0, *) {
            if let tint {
                content.glassEffect(.regular.tint(tint), in: shape)
            } else {
                content.glassEffect(.regular, in: shape)
            }
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        if let tint {
                            shape.fill(tint.opacity(0.18))
                        }
                    }
                }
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

/// Groups sibling Liquid Glass surfaces into a shared `GlassEffectContainer` on iOS 26 / tvOS 26+
/// so floating transport bars and badges blend cleanly without stacking redundant backdrops.
struct OpenScreenGlassContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 16, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(iOS 26.0, tvOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

extension View {
    func openScreenGlassSurface<S: InsettableShape>(
        in shape: S,
        tint: Color? = nil,
        includeLegacyRim: Bool = false
    ) -> some View {
        modifier(OpenScreenGlassSurfaceModifier(in: shape, tint: tint, includeLegacyRim: includeLegacyRim))
    }
}
