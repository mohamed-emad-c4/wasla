import SwiftUI
import AppKit
import WaslaCore

/// The newest photos on the phone, with thumbnails; downloads go through the file browsing path.
@MainActor @Observable final class Gallery {
    private var pages = PhotoPages()
    var items: [PhotoItem] { pages.items }
    var more: Bool { pages.more }
    var loading: Bool { pages.loading }
    private(set) var thumbnails: [Int64: NSImage] = [:]
    private(set) var message = ""
    var selection = Set<Int64>()
    var downloadSize = PhotoSize.original
    @ObservationIgnored private var queue = ThumbQueue()
    private let server: Server
    init(server: Server) {
        self.server = server
        server.onFeatureMessage { [weak self] type, data in
            if type == "photos", let list = try? JSONDecoder().decode(PhotoListWire.self, from: data) { Task { @MainActor in self?.receive(list) } }
            else if type == "photo_thumbnail", let thumb = try? JSONDecoder().decode(PhotoThumbWire.self, from: data) { Task { @MainActor in self?.receive(thumb) } }
        }
    }
    func refresh() {
        message = ""; selection = []; queue = ThumbQueue()
        let request = pages.restart(UUID().uuidString.lowercased())
        thumbnails = [:]
        send(request)
    }
    func loadMore() {
        guard let request = pages.next() else { return }
        message = ""; send(request)
    }
    /// Called as a cell scrolls into view.
    func appeared(_ id: Int64) {
        if thumbnails[id] == nil { request(queue.want(id)) }
    }
    private func request(_ ids: [Int64]) {
        for id in ids { server.sendFeature(PhotoRequest(type: "photo_thumb", req: pages.request, id: id)) }
    }
    private func send(_ request: PhotoRequest) {
        server.sendFeature(request)
        let count = items.count
        Task {
            try? await Task.sleep(for: .seconds(15))
            if pages.request == request.req && pages.loading && items.count == count {
                pages.giveUp(); message = "No answer from the phone. Make sure Wasla on the phone is up to date."
            }
        }
    }
    private func receive(_ list: PhotoListWire) {
        guard pages.receive(list) else { return }
        if let reason = list.reason {
            message = reason == "disabled" ? "File browsing is turned off on your phone." : reason == "not_allowed" ? "Allow file access in Wasla on your phone." : "Could not read the photos on your phone."
        } else if items.isEmpty { message = "No photos found." }
    }
    private func receive(_ thumb: PhotoThumbWire) {
        guard thumb.req == pages.request else { return }
        if let bytes = Data(base64Encoded: thumb.data), let image = NSImage(data: bytes) { thumbnails[thumb.id] = image }
        request(queue.received(thumb.id))
    }
    func download() {
        let paths = items.filter { selection.contains($0.id) }.map(\.path)
        guard !paths.isEmpty else { return }
        message = "Preparing download…"
        server.download(paths: paths, photo: downloadSize) { [weak self] result in Task { @MainActor in
            switch result {
            case .success(let count): self?.message = count == 1 ? "1 photo is downloading to Downloads." : "\(count) photos are downloading to Downloads."
            case .failure: self?.message = "Could not download from the phone."
            }
        } }
    }
}

struct GalleryView: View {
    @Bindable var gallery: Gallery
    let connected: Bool
    /// The photos come newest first, so a day is one run of them.
    private var days: [(title: String, items: [PhotoItem])] {
        var result: [(title: String, items: [PhotoItem])] = []
        for item in gallery.items {
            let title = Self.day(Date(timeIntervalSince1970: Double(item.time) / 1000))
            if result.last?.title == title { result[result.count - 1].items.append(item) } else { result.append((title, [item])) }
        }
        return result
    }
    private static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return calendar.isDate(date, equalTo: Date(), toGranularity: .year) ? date.formatted(.dateTime.month(.wide).day()) : date.formatted(.dateTime.month(.wide).day().year())
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(symbol: "photo", title: "Photos", subtitle: gallery.selection.isEmpty ? "The newest photos on your phone" : "\(gallery.selection.count) selected") {
                Button("Refresh", systemImage: "arrow.clockwise") { gallery.refresh() }.buttonStyle(.pill).disabled(!connected)
                Picker("Download as", selection: $gallery.downloadSize) { ForEach(PhotoSize.allCases, id: \.rawValue) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
                Button("Download", systemImage: "square.and.arrow.down") { gallery.download() }.buttonStyle(.primaryPill).disabled(!connected || gallery.selection.isEmpty)
            }
            if !connected { Note(text: "Phone is not connected.", symbol: "wifi.slash") }
            else if gallery.loading && gallery.items.isEmpty { ProgressView("Loading photos…") }
            if !gallery.message.isEmpty { Note(text: gallery.message) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(days, id: \.items.first?.id) { day in
                        Text(day.title).font(.system(size: 13, weight: .bold)).accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                            ForEach(day.items) { cell($0) }
                        }
                    }
                }.padding(4)
                // Lazy, so it appears only once the end is scrolled to.
                LazyVStack {
                    if gallery.more {
                        if gallery.loading { ProgressView().controlSize(.small) }
                        else { Button("Load more") { gallery.loadMore() }.buttonStyle(.pill) }
                        Color.clear.frame(height: 1).id(gallery.items.count).onAppear { gallery.loadMore() }
                    }
                }
            }
        }.onAppear { if connected { gallery.refresh() } }
    }
    private func cell(_ item: PhotoItem) -> some View {
        let selected = gallery.selection.contains(item.id)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button { if selected { gallery.selection.remove(item.id) } else { gallery.selection.insert(item.id) } } label: {
            Color.clear.frame(height: 130)
                .overlay {
                    ZStack {
                        Rectangle().fill(Theme.track)
                        if let image = gallery.thumbnails[item.id] { Image(nsImage: image).resizable().scaledToFill() }
                        else { Image(systemName: "photo").foregroundStyle(Theme.mute) }
                    }
                }
                .clipShape(shape).contentShape(shape)
                .overlay(shape.strokeBorder(Color.accentColor, lineWidth: selected ? 3 : 0))
                .overlay(alignment: .topTrailing) { if selected { Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(.white, Color.accentColor).padding(6) } }
        }
        .buttonStyle(.plain).help(item.path)
        .onAppear { gallery.appeared(item.id) }
        .accessibilityLabel((item.path as NSString).lastPathComponent)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
