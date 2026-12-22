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
        VStack(alignment: .leading, spacing: 12) {
            CardTitle("Playing on phone")
            HStack(spacing: 12) {
                IconTile(symbol: "music.note", fill: AnyShapeStyle(Theme.gradient(0x0b3d5c, 0x1f9d90)), size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    if connected, let state = media.state, state.available {
                        Text(state.title.isEmpty ? state.app : state.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                        Text([state.artist, state.app].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(Theme.mute).lineLimit(1)
                    } else { Text("Nothing is playing.").font(.system(size: 13)).foregroundStyle(Theme.mute) }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                button("backward.fill", "previous", "Previous")
                button(media.state?.playing == true ? "pause.fill" : "play.fill", "play_pause", "Play or pause", prominent: true)
                button("forward.fill", "next", "Next")
                Spacer(minLength: 0)
                button("speaker.minus.fill", "volume_down", "Phone volume down")
                button("speaker.plus.fill", "volume_up", "Phone volume up")
            }.disabled(!connected)
        }.card()
    }
    private func button(_ icon: String, _ action: String, _ label: String, prominent: Bool = false) -> some View {
        Button { media.send(action) } label: { Image(systemName: icon).frame(width: 16) }.buttonStyle(PillButton(prominent: prominent)).help(label).accessibilityLabel(label)
    }
}
