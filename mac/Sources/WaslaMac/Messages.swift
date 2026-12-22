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
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Messages").font(.title.bold()); Spacer()
                if messages.loading { ProgressView().controlSize(.small) }
                Button("Refresh") { messages.refresh() }.disabled(!connected)
                Button("New message") { messages.compose() }
            }
            if !connected { Text("Phone is not connected.").foregroundStyle(.secondary) }
            HStack(alignment: .top, spacing: 12) {
                List {
                    ForEach(messages.threads) { thread in
                        Button { messages.select(thread) } label: {
                            VStack(alignment: .leading) {
                                HStack { Text(thread.title).bold().lineLimit(1); Spacer(); if thread.unread > 0 { Text("\(thread.unread)").font(.caption).foregroundStyle(.tint) } }
                                Text(thread.snippet).lineLimit(1).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).listRowBackground(messages.open == thread.id ? Color.accentColor.opacity(0.15) : nil)
                    }
                    if messages.moreThreads { Button("Older conversations") { messages.loadThreads(older: true) } }
                }.frame(width: 230)
                conversation
            }
            if !messages.note.isEmpty { Text(messages.note).foregroundStyle(.secondary) }
        }.onAppear { if connected { messages.refresh() } }
    }
    @ViewBuilder var conversation: some View {
        if messages.open == nil { Text("Choose a conversation.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
        else {
            VStack(alignment: .leading) {
                if messages.open == 0 { TextField("Phone number", text: $messages.number).textFieldStyle(.roundedBorder) }
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if messages.moreMessages { Button("Older messages") { messages.loadMessages(older: true) } }
                        ForEach(messages.messages.reversed()) { message in
                            VStack(alignment: message.out ? .trailing : .leading, spacing: 2) {
                                Text(message.body).textSelection(.enabled).padding(8)
                                    .background(message.out ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                                Text(date(message.time)).font(.caption2).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: message.out ? .trailing : .leading)
                        }
                    }
                }.defaultScrollAnchor(.bottom)
                HStack {
                    TextField("Message", text: $messages.draft, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...4)
                    Button("Send") { messages.send() }.disabled(!connected || !messages.canSend)
                }
            }.frame(maxWidth: .infinity)
        }
    }
}
