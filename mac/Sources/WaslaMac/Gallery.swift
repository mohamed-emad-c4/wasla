import SwiftUI
import AppKit
import WaslaCore

/// The newest photos on the phone, with thumbnails; downloads go through the file browsing path.
@MainActor @Observable final class Gallery {
    private(set) var items: [PhotoItem] = []
    private(set) var thumbnails: [Int64: NSImage] = [:]
    private(set) var loading = false
    private(set) var message = ""
    var selection = Set<Int64>()
    private let server: Server
    private var request = ""
    init(server: Server) {
        self.server = server
        server.onFeatureMessage { [weak self] type, data in
            if type == "photos", let list = try? JSONDecoder().decode(PhotoListWire.self, from: data) { Task { @MainActor in self?.receive(list) } }
            else if type == "photo_thumbnail", let thumb = try? JSONDecoder().decode(PhotoThumbWire.self, from: data) {
                Task { @MainActor in
                    guard let self, thumb.req == self.request, let bytes = Data(base64Encoded: thumb.data), let image = NSImage(data: bytes) else { return }
                    self.thumbnails[thumb.id] = image
                }
            }
        }
    }
    func refresh() {
        request = UUID().uuidString.lowercased()
        loading = true; message = ""; selection = []
        server.sendFeature(PhotoRequest(type: "photos_list", req: request, limit: 60))
        let sent = request
        Task {
            try? await Task.sleep(for: .seconds(15))
            if request == sent && loading { loading = false; message = "No answer from the phone. Make sure Wasla on the phone is up to date." }
        }
    }
    private func receive(_ list: PhotoListWire) {
        guard list.req == request else { return }
        loading = false
        if let reason = list.reason {
            items = []
            message = reason == "disabled" ? "File browsing is turned off on your phone." : reason == "not_allowed" ? "Allow file access in Wasla on your phone." : "Could not read the photos on your phone."
            return
        }
        items = list.items ?? []
        thumbnails = thumbnails.filter { entry in items.contains { $0.id == entry.key } }
        message = items.isEmpty ? "No photos found." : ""
        for item in items where thumbnails[item.id] == nil { server.sendFeature(PhotoRequest(type: "photo_thumb", req: request, id: item.id)) }
    }
    func download() {
        let paths = items.filter { selection.contains($0.id) }.map(\.path)
        guard !paths.isEmpty else { return }
        message = "Preparing download…"
        server.download(paths: paths) { [weak self] result in Task { @MainActor in
            switch result {
            case .success(let count): self?.message = count == 1 ? "1 photo is downloading to Downloads." : "\(count) photos are downloading to Downloads."
            case .failure: self?.message = "Could not download from the phone."
            }
        } }
    }
}

struct GalleryView: View {
    let gallery: Gallery
    let connected: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Photos").font(.title.bold()); Spacer()
                Button("Refresh") { gallery.refresh() }.disabled(!connected)
                Button("Download") { gallery.download() }.disabled(!connected || gallery.selection.isEmpty)
            }
            if !connected { Text("Phone is not connected.").foregroundStyle(.secondary) }
            else if gallery.loading { ProgressView("Loading photos…") }
            if !gallery.message.isEmpty { Text(gallery.message).foregroundStyle(.secondary) }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                    ForEach(gallery.items) { item in
                        let selected = gallery.selection.contains(item.id)
                        Button { if selected { gallery.selection.remove(item.id) } else { gallery.selection.insert(item.id) } } label: {
                            ZStack {
                                Rectangle().fill(.quaternary)
                                if let image = gallery.thumbnails[item.id] { Image(nsImage: image).resizable().scaledToFill() }
                                else { Image(systemName: "photo").foregroundStyle(.secondary) }
                            }
                            .frame(height: 130).clipped().clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: selected ? 4 : 0))
                        }
                        .buttonStyle(.plain).help(item.path)
                        .accessibilityLabel((item.path as NSString).lastPathComponent)
                    }
                }.padding(4)
            }
        }.onAppear { if connected { gallery.refresh() } }
    }
}
