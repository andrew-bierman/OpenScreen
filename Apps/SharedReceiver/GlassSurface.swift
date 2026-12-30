import SwiftUI

/// Applies native Liquid Glass on iOS 26 / tvOS 26+ with an `.ultraThinMaterial` fallback on earlier releases,
/// honoring `@Environment(\.accessibilityReduceTransparency)` with accessible high-contrast opaque surfaces.
struct OpenScreenGlassSurfaceModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S
    let tint: Color?
    let includeLegacyRim: Bool
    let interactive: Bool

    init(in shape: S, tint: Color? = nil, includeLegacyRim: Bool = false, interactive: Bool = false) {
        self.shape = shape
        self.tint = tint
        self.includeLegacyRim = includeLegacyRim
        self.interactive = interactive
    }

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background {
                    shape.fill(tint.map { $0.opacity(0.88) } ?? Color.secondary.opacity(0.26))
                }
                .overlay {
                    shape.strokeBorder(
                        tint ?? Color.secondary.opacity(0.5),
                        lineWidth: 1
                    )
                }
        } else if #available(iOS 26.0, tvOS 26.0, *) {
            if let tint {
                if interactive {
                    content.glassEffect(.regular.tint(tint).interactive(), in: shape)
                } else {
                    content.glassEffect(.regular.tint(tint), in: shape)
                }
            } else if interactive {
                content.glassEffect(.regular.interactive(), in: shape)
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
        includeLegacyRim: Bool = false,
        interactive: Bool = false
    ) -> some View {
        modifier(
            OpenScreenGlassSurfaceModifier(
                in: shape,
                tint: tint,
                includeLegacyRim: includeLegacyRim,
                interactive: interactive
            )
        )
    }
}
