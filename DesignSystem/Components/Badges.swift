import SwiftUI

struct ContextChip: View {
    var symbol: String
    var text: String
    var onRemove: (() -> Void)?
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(Theme.accent)
            Text(text).lineLimit(1).truncationMode(.middle)
            if let onRemove {
                Button(action: onRemove) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Remove \(text)")
            }
        }
        .font(.caption).padding(.horizontal, 8).padding(.vertical, 5)
        .background(Theme.accent.opacity(0.1), in: Capsule())
    }
}

struct PermissionBadge: View {
    var risk: RiskLevel
    var color: Color {
        switch risk {
        case .informational: .secondary
        case .scopedRead: Theme.secondary
        case .reversibleChange: Theme.warning
        case .sensitiveChange: Theme.destructive
        }
    }
    var body: some View {
        Text("L\(risk.rawValue) · \(risk.title)").font(.caption2.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule()).foregroundStyle(color)
    }
}

struct ApplicationBadge: View {
    var name: String
    var icon: NSImage?
    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(nsImage: icon).resizable().frame(width: 18, height: 18) } else { Image(systemName: "app") }
            Text(name).font(.callout).lineLimit(1)
        }.accessibilityElement(children: .combine)
    }
}

struct EmptyStateView: View {
    var symbol: String
    var title: String
    var message: String
    var body: some View {
        ContentUnavailableView {
            Label { Text(title) } icon: { Image(systemName: symbol).foregroundStyle(Theme.gradient) }
        } description: { Text(message) }
    }
}

struct ErrorBanner: View {
    var message: String
    var dismiss: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
            Text(message).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("Dismiss")
        }
        .padding(10).background(Theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct LoadingSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var on = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach([0.9, 0.7, 0.8], id: \.self) { w in
                Capsule().fill(Theme.ai.opacity(0.22)).frame(width: 320 * w, height: 9)
            }
        }
        .opacity(on ? 0.45 : 1)
        .animation(still ? nil : .easeInOut(duration: 0.9).repeatForever(), value: on)
        .onAppear { on = true }
        .accessibilityLabel("Working")
    }
}

#Preview {
    VStack(spacing: 20) {
        ContextChip(symbol: "doc", text: "report.pdf", onRemove: {})
        ForEach(RiskLevel.allCases, id: \.self) { PermissionBadge(risk: $0) }
        ErrorBanner(message: "Example error", dismiss: {})
        LoadingSkeleton()
    }.padding()
}
