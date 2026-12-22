import SwiftUI
import WaslaCore

/// What is playing on the phone, with buttons for it.
@MainActor @Observable final class MediaControl {
    private(set) var state: MediaStateWire?
    private let server: Server
    init(server: Server) {
        self.server = server
        server.onFeatureMessage { [weak self] type, data in
            guard type == "media_state", let state = try? JSONDecoder().decode(MediaStateWire.self, from: data) else { return }
            Task { @MainActor in self?.state = state }
        }
    }
    func send(_ action: String) { server.sendFeature(ActionWire(type: "media_cmd", action: action)) }
}

struct MediaCard: View {
    let media: MediaControl
    let connected: Bool
    var body: some View {
        GroupBox("Playing on phone") {
            VStack(alignment: .leading) {
                if connected, let state = media.state, state.available {
                    Text(state.title.isEmpty ? state.app : state.title).bold().lineLimit(1)
                    Text([state.artist, state.app].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary).lineLimit(1)
                } else { Text("Nothing is playing.").foregroundStyle(.secondary) }
                HStack {
                    button("backward.fill", "previous", "Previous")
                    button(media.state?.playing == true ? "pause.fill" : "play.fill", "play_pause", "Play or pause")
                    button("forward.fill", "next", "Next")
                    Spacer()
                    button("speaker.minus.fill", "volume_down", "Phone volume down")
                    button("speaker.plus.fill", "volume_up", "Phone volume up")
                }
            }.frame(maxWidth: .infinity, alignment: .leading).disabled(!connected)
        }
    }
    private func button(_ icon: String, _ action: String, _ label: String) -> some View {
        Button { media.send(action) } label: { Image(systemName: icon).frame(width: 24) }.help(label).accessibilityLabel(label)
    }
}
