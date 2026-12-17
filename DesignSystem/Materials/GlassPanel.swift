import SwiftUI

/// Liquid Glass surface that becomes opaque under Reduce Transparency and gains a border under Increased Contrast.
struct GlassPanel<Content: View>: View {
    var radius: CGFloat = 16
    var padding: CGFloat = 14
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let inner = content.padding(padding)
        Group {
            if opaque { inner.background(Color(nsColor: .controlBackgroundColor), in: shape) }
            else { inner.glassEffect(.regular, in: shape) }
        }
        .overlay(shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.45 : 0.07)))
    }
}

#Preview { GlassPanel { Text("Glass panel") }.padding(40) }
