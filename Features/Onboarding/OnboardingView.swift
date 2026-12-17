import SwiftUI

struct OnboardingView: View {
    var done: () -> Void
    var body: some View {
        VStack(spacing: 22) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("AgentMac").font(.system(size: 34, weight: .bold, design: .rounded))
                Text("Your Mac. Your intelligence.").font(.title3).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 16) {
                row("cpu", "Runs on this Mac", "Apple's on-device model out of the box, plus optional MLX models you choose to download.")
                row("hand.raised", "Asks before it changes anything", "Every file change or app interaction is previewed and needs your approval.")
                row("lock.shield", "Sees only what you pick", "Folders, files, windows and apps are off-limits until you select them. macOS permissions are requested when a feature first needs them.")
                row("arrow.uturn.backward", "Undo", "File operations are verified and can be reversed from Activity.")
            }.frame(maxWidth: 440)
            Button("Get Started", action: done).buttonStyle(.glassProminent).tint(Theme.accent).controlSize(.large)
                .keyboardShortcut(.defaultAction).accessibilityIdentifier("onboarding.start")
        }
        .padding(36).frame(width: 540)
    }
    private func row(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title2).foregroundStyle(Theme.gradient).frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
