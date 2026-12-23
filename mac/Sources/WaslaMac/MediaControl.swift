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

struct MediaSection: View {
    let media: MediaControl
    let connected: Bool
    var body: some View {
        Section("Now Playing") {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    if connected, let state = media.state, state.available {
                        BidiText(state.title.isEmpty ? state.app : state.title).lineLimit(2)
                        BidiText([state.artist, state.app].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    } else { Text("Nothing is playing on the phone").foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Group {
                    button("backward.fill", "previous", "Previous")
                    button(media.state?.playing == true ? "pause.fill" : "play.fill", "play_pause", "Play or pause")
                    button("forward.fill", "next", "Next")
                    button("speaker.minus.fill", "volume_down", "Phone volume down")
                    button("speaker.plus.fill", "volume_up", "Phone volume up")
                }.disabled(!connected)
            }
        }
    }
    private func button(_ symbol: String, _ action: String, _ label: String) -> some View {
        IconButton(symbol, label) { media.send(action) }
    }
}
