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
    private var subtitle: String {
        if !gallery.selection.isEmpty { return "\(gallery.selection.count.formatted()) selected" }
        return gallery.items.isEmpty ? "" : gallery.items.count == 1 ? "1 photo" : "\(gallery.items.count.formatted()) photos"
    }
    var body: some View {
        VStack(spacing: 0) {
            if !gallery.message.isEmpty && !gallery.items.isEmpty { Note(text: gallery.message).padding(.horizontal, 20).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading) }
            if !connected && gallery.items.isEmpty { ContentUnavailableView("Phone Not Connected", systemImage: "wifi.slash", description: Text("Put your phone on the same Wi-Fi. Wasla reconnects on its own.")) }
            else if gallery.items.isEmpty {
                if gallery.loading { ProgressView("Loading photos…").frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { ContentUnavailableView("No Photos", systemImage: "photo", description: Text(gallery.message.isEmpty ? "Photos you take on the phone appear here." : gallery.message)) }
            } else { grid }
        }
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem { Button("Refresh", systemImage: "arrow.clockwise") { gallery.refresh() }.help("Refresh").disabled(!connected) }
            ToolbarItem { Picker("Download as", selection: $gallery.downloadSize) { ForEach(PhotoSize.allCases, id: \.rawValue) { Text($0.title).tag($0) } }.help("Size of downloaded photos") }
            ToolbarItem(placement: .primaryAction) { Button("Download", systemImage: "square.and.arrow.down") { gallery.download() }.help("Download the selected photos").disabled(!connected || gallery.selection.isEmpty) }
        }
        .onAppear { if connected { gallery.refresh() } }
    }
    private var grid: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(days, id: \.items.first?.id) { day in
                    Text(day.title).font(.title3.bold()).accessibilityAddTraits(.isHeader).padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 2)], spacing: 2) {
                        ForEach(day.items) { cell($0) }
                    }.padding(.horizontal, 2)
                }
            }
            // Lazy, so it appears only once the end is scrolled to.
            LazyVStack {
                if gallery.more {
                    if gallery.loading { ProgressView().controlSize(.small) }
                    else { Button("Load More") { gallery.loadMore() } }
                    Color.clear.frame(height: 1).id(gallery.items.count).onAppear { gallery.loadMore() }
                }
            }.padding(8)
        }
    }
    private func cell(_ item: PhotoItem) -> some View {
        let selected = gallery.selection.contains(item.id)
        return Button { if selected { gallery.selection.remove(item.id) } else { gallery.selection.insert(item.id) } } label: {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    ZStack {
                        Rectangle().fill(.quaternary)
                        if let image = gallery.thumbnails[item.id] { Image(nsImage: image).resizable().scaledToFill() }
                        else { Image(systemName: "photo").foregroundStyle(.secondary) }
                    }
                }
                .clipped().contentShape(Rectangle())
                .overlay(Rectangle().strokeBorder(Color.accentColor, lineWidth: selected ? 3 : 0))
                .overlay(alignment: .bottomTrailing) { if selected { Image(systemName: "checkmark.circle.fill").font(.system(size: 19)).foregroundStyle(.white, Color.accentColor).padding(6) } }
        }
        .buttonStyle(.plain).help(item.path)
        .onAppear { gallery.appeared(item.id) }
        .accessibilityLabel((item.path as NSString).lastPathComponent)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
