import SwiftUI

struct SkydiveBar: View {
    @Bindable var sky: SkydiveController
    var body: some View {
        VStack {
            Spacer(minLength: 0)
            GlassPanel(radius: 22, padding: 12) {
                VStack(alignment: .leading, spacing: 9) {
                    if case .asking(let question) = sky.phase {
                        Text(question).font(.callout.weight(.medium)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("Don't") { sky.respond(false) }
                            Spacer()
                            Button("Allow") { sky.respond(true) }.buttonStyle(.glassProminent).tint(Theme.accent)
                        }
                    } else {
                        HStack(spacing: 10) {
                            icon
                            TextField(placeholder, text: $sky.draft)
                                .textFieldStyle(.plain).font(.body)
                                .disabled(sky.phase == .working)
                                .onSubmit { sky.submit(sky.draft) }
                            if sky.phase == .working {
                                Button { sky.stopTask() } label: { Image(systemName: "stop.circle.fill").font(.title2).foregroundStyle(Theme.destructive) }
                                    .help("Stop (or press Esc twice)")
                            } else {
                                Button { sky.phase == .listening ? sky.pauseListening() : sky.listen() } label: {
                                    Image(systemName: sky.phase == .listening ? "mic.fill" : "mic.slash").font(.title3)
                                }.help(sky.phase == .listening ? "Mute" : "Listen")
                            }
                            Button { sky.close() } label: { Image(systemName: "xmark").font(.callout) }.help("Close Skydive")
                        }
                        .buttonStyle(.plain)
                        if let line = detail { Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                    }
                }
            }
        }
        .frame(width: 520, height: 150)
    }
    @ViewBuilder private var icon: some View {
        if sky.phase == .working { ProgressView().controlSize(.small) }
        else { Image(systemName: sky.phase == .listening ? "waveform" : "sparkles").foregroundStyle(Theme.gradient).symbolEffect(.variableColor, isActive: sky.phase == .listening) }
    }
    private var placeholder: String {
        switch sky.phase {
        case .listening: "Listening… say what you want done"
        case .working: "Working… press Esc twice to stop"
        default: "Type what you want done"
        }
    }
    private var detail: String? {
        if let e = sky.voice.error { return e }
        return sky.message.isEmpty ? nil : sky.message
    }
}
