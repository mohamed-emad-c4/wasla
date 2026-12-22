import SwiftUI
import WaslaCore

/// The phone's SMS conversations. Nothing is sent without pressing Send here.
@MainActor @Observable final class TextMessages {
    private(set) var threads: [SmsThread] = []
    private(set) var messages: [SmsMessage] = []
    private(set) var moreThreads = false
    private(set) var moreMessages = false
    private(set) var loading = false
    private(set) var sending = false
    private(set) var note = ""
    /// nil while nothing is open; 0 is a new message to a typed number.
    private(set) var open: Int64?
    var number = ""
    var draft = ""
    @ObservationIgnored private var threadsRequest = ""
    @ObservationIgnored private var messagesRequest = ""
    @ObservationIgnored private var sendRequest = ""
    @ObservationIgnored private var olderThreads = false
    @ObservationIgnored private var olderMessages = false
    private let server: Server
    init(server: Server) {
        self.server = server
        server.onFeatureMessage { [weak self] type, data in
            let decoder = JSONDecoder()
            if type == "sms_thread_list", let wire = try? decoder.decode(SmsThreadsWire.self, from: data) { Task { @MainActor in self?.receive(wire) } }
            else if type == "sms_messages", let wire = try? decoder.decode(SmsMessagesWire.self, from: data) { Task { @MainActor in self?.receive(wire) } }
            else if type == "sms_result", let wire = try? decoder.decode(SmsResultWire.self, from: data) { Task { @MainActor in self?.receive(wire) } }
            else if type == "sms_changed" { Task { @MainActor in self?.changed() } }
        }
    }
    func refresh() { note = ""; loadThreads(older: false) }
    func loadThreads(older: Bool) {
        olderThreads = older; loading = true
        let request = SmsRequest(type: "sms_threads", before: older ? threads.last?.time : nil)
        threadsRequest = request.req; server.sendFeature(request)
        Task {
            try? await Task.sleep(for: .seconds(15))
            if loading && threadsRequest == request.req { loading = false; note = "No answer from the phone. Make sure Wasla on the phone is up to date." }
        }
    }
    func select(_ thread: SmsThread) {
        open = thread.thread; number = thread.address; draft = ""; note = ""; messages = []; moreMessages = false
        loadMessages(older: false)
    }
    func compose() { open = 0; number = ""; draft = ""; note = ""; messages = []; moreMessages = false; messagesRequest = "" }
    func loadMessages(older: Bool) {
        guard let open, open != 0 else { return }
        olderMessages = older
        let request = SmsRequest(type: "sms_list", thread: open, before: older ? messages.last?.time : nil)
        messagesRequest = request.req; server.sendFeature(request)
    }
    var canSend: Bool { !sending && SmsText.canSend(to: number, text: draft) }
    func send() {
        guard canSend else { return }
        let request = SmsRequest(type: "sms_send", to: number, text: draft)
        sending = true; sendRequest = request.req; note = "Sending…"; server.sendFeature(request)
        Task {
            try? await Task.sleep(for: .seconds(45))
            // Unknown is not failed: the message may still go out, so sending it again is the user's call.
            if sending && sendRequest == request.req { sending = false; note = "The phone did not confirm. Check on the phone before sending again." }
        }
    }
    func disconnected() {
        if sending { note = "Connection lost. Check on the phone before sending again." }
        sending = false; loading = false
    }
    private func changed() {
        guard !threads.isEmpty else { return }
        loadThreads(older: false); loadMessages(older: false)
    }
    private static func text(_ reason: String) -> String {
        reason == "not_allowed" ? "Open Wasla on your phone and allow Messages." : "Could not read the messages on your phone."
    }
    private func receive(_ wire: SmsThreadsWire) {
        guard wire.req == threadsRequest else { return }
        loading = false
        if let reason = wire.reason { note = Self.text(reason); return }
        let items = wire.items ?? []
        threads = olderThreads ? threads + items.filter { item in !threads.contains { $0.id == item.id } } : items
        moreThreads = wire.more ?? false
    }
    private func receive(_ wire: SmsMessagesWire) {
        guard wire.req == messagesRequest else { return }
        if let reason = wire.reason { note = Self.text(reason); return }
        let items = wire.items ?? []
        messages = olderMessages ? messages + items.filter { item in !messages.contains { $0.id == item.id } } : items
        moreMessages = wire.more ?? false
    }
    private func receive(_ wire: SmsResultWire) {
        guard wire.req == sendRequest else { return }
        sending = false
        if wire.ok { draft = ""; note = "Sent."; loadThreads(older: false); loadMessages(older: false) }
        else {
            note = ["not_allowed": "Open Wasla on your phone and allow Messages.", "no_service": "Not sent: the phone has no signal.",
                    "invalid": "Not sent: check the number and the text."][wire.reason ?? ""] ?? "The phone could not send the message."
        }
    }
}

struct MessagesView: View {
    @Bindable var messages: TextMessages
    let connected: Bool
    private func date(_ time: Int64) -> String { Date(timeIntervalSince1970: Double(time) / 1000).formatted(date: .abbreviated, time: .shortened) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(symbol: "message", title: "Messages", subtitle: "SMS from your phone") {
                if messages.loading { ProgressView().controlSize(.small) }
                Button("Refresh", systemImage: "arrow.clockwise") { messages.refresh() }.buttonStyle(.pill).disabled(!connected)
                Button("New message", systemImage: "square.and.pencil") { messages.compose() }.buttonStyle(.primaryPill)
            }
            if !connected { Note(text: "Phone is not connected.", symbol: "wifi.slash") }
            HStack(spacing: 14) {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(messages.threads) { thread in row(thread) }
                        if messages.moreThreads { Button("Older conversations") { messages.loadThreads(older: true) }.buttonStyle(.pill).padding(8) }
                    }
                }.card(padding: 8).frame(width: 250).frame(maxHeight: .infinity, alignment: .top)
                conversation.card(padding: 14)
            }
            if !messages.note.isEmpty { Note(text: messages.note) }
        }.onAppear { if connected { messages.refresh() } }
    }
    private func row(_ thread: SmsThread) -> some View {
        Button { messages.select(thread) } label: {
            HStack(spacing: 10) {
                Text(String(thread.title.prefix(1)).uppercased()).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 36, height: 36).background(Theme.tint(thread.title), in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(thread.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                    Text(thread.snippet).font(.system(size: 12)).foregroundStyle(Theme.mute).lineLimit(1)
                }
                Spacer(minLength: 0)
                if thread.unread > 0 {
                    Text("\(thread.unread)").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18).background(Theme.hex(0x0a6fd0), in: Capsule())
                        .accessibilityLabel("\(thread.unread) unread")
                }
            }
            .padding(9).contentShape(Rectangle())
            .background(messages.open == thread.id ? Theme.selected : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }.buttonStyle(.plain)
    }
    @ViewBuilder var conversation: some View {
        if messages.open == nil {
            VStack(spacing: 10) {
                Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 40, weight: .light)).accessibilityHidden(true)
                Text("Choose a conversation.")
            }.foregroundStyle(Theme.mute).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if messages.open == 0 { TextField("Phone number", text: $messages.number).textFieldStyle(.roundedBorder) }
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if messages.moreMessages { Button("Older messages") { messages.loadMessages(older: true) }.buttonStyle(.pill) }
                        ForEach(messages.messages.reversed()) { message in
                            VStack(alignment: message.out ? .trailing : .leading, spacing: 3) {
                                Text(message.body).font(.system(size: 13)).textSelection(.enabled)
                                    .padding(.horizontal, 13).padding(.vertical, 9)
                                    .foregroundStyle(message.out ? Color.white : Theme.ink)
                                    .background(message.out ? AnyShapeStyle(Theme.brandFill) : AnyShapeStyle(Theme.chip), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                Text(date(message.time)).font(.system(size: 10.5)).foregroundStyle(Theme.mute)
                            }
                            .frame(maxWidth: .infinity, alignment: message.out ? .trailing : .leading)
                            .padding(message.out ? .leading : .trailing, 60)
                        }
                    }
                }.defaultScrollAnchor(.bottom).frame(maxHeight: .infinity)
                HStack(spacing: 10) {
                    TextField("Message", text: $messages.draft, axis: .vertical).textFieldStyle(.plain).lineLimit(1...4)
                        .padding(.horizontal, 14).padding(.vertical, 9).background(Theme.chip, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    Button("Send", systemImage: "paperplane.fill") { messages.send() }.buttonStyle(.primaryPill).disabled(!connected || !messages.canSend)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
