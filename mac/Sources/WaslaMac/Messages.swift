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
    private(set) var scheduled = ScheduledList()
    @ObservationIgnored private var scheduleRequest = ""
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
            else if type == "sched_state", let wire = try? decoder.decode(ScheduledWire.self, from: data) { Task { @MainActor in self?.receive(wire) } }
        }
    }
    func refresh() { note = ""; loadThreads(older: false); server.sendFeature(PhoneRequest("sched_list")) }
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
    func compose(to: String = "") { open = 0; number = to; draft = ""; note = ""; messages = []; moreMessages = false; messagesRequest = "" }
    /// The phone keeps the message and sends it at `date`, whether or not the Mac is around.
    func schedule(at date: Date) {
        guard SmsText.canSend(to: number, text: draft) else { return }
        let name = threads.first { $0.thread == open }?.name ?? ""
        let request = PhoneRequest("sched_add", id: UUID().uuidString.lowercased(), to: number, name: name, text: draft, at: Int64(date.timeIntervalSince1970 * 1000))
        scheduleRequest = request.req; note = "Scheduling…"; server.sendFeature(request)
        Task {
            try? await Task.sleep(for: .seconds(15))
            if scheduleRequest == request.req { scheduleRequest = ""; note = "The phone did not confirm. Look at the scheduled list before scheduling it again." }
        }
    }
    func cancelScheduled(_ id: String) { server.sendFeature(PhoneRequest("sched_cancel", id: id)) }
    /// Only for a message that missed its time.
    func sendScheduledNow(_ id: String) { server.sendFeature(PhoneRequest("sched_send_now", id: id)) }
    private func receive(_ wire: ScheduledWire) {
        scheduled.receive(wire)
        guard let req = wire.req, req == scheduleRequest else { return }
        scheduleRequest = ""
        if let error = wire.error {
            note = ["not_allowed": "Open Wasla on your phone and allow Messages.", "bad_time": "Choose a time at least a minute from now.",
                    "too_many": "There are already 50 scheduled messages.", "invalid": "Check the number and the text."][error] ?? "The phone could not schedule the message."
        } else { draft = ""; note = "Scheduled. Your phone will send it." }
    }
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
        sending = false; loading = false; scheduleRequest = ""; scheduled.disconnected()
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
    let replies: Replies
    let connected: Bool
    @State private var later = false
    @State private var when = Date()
    @State private var sendingNow: ScheduledSms?
    private func date(_ time: Int64) -> String { Date(timeIntervalSince1970: Double(time) / 1000).formatted(date: .abbreviated, time: .shortened) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(symbol: "message", title: "Messages", subtitle: "SMS from your phone") {
                if messages.loading { ProgressView().controlSize(.small) }
                Button("Refresh", systemImage: "arrow.clockwise") { messages.refresh() }.buttonStyle(.pill).disabled(!connected)
                Button("New message", systemImage: "square.and.pencil") { messages.compose() }.buttonStyle(.primaryPill)
            }
            if !connected { Note(text: "Phone is not connected.", symbol: "wifi.slash") }
            if !messages.scheduled.items.isEmpty { scheduledCard }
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
    private var scheduledCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle("Scheduled")
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(messages.scheduled.items) { item in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(item.name.isEmpty ? item.to : item.name): \(item.text)").font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                                Text("\(date(item.at)) · \(Self.state(item))").font(.system(size: 11.5))
                                    .foregroundStyle(item.state == "missed" || item.state == "failed" ? Theme.danger : Theme.mute).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            if item.state == "missed" { Button("Send now") { sendingNow = item }.buttonStyle(.pill) }
                            if item.state != "sending" { Button(item.state == "pending" || item.state == "missed" ? "Cancel" : "Remove") { messages.cancelScheduled(item.id) }.buttonStyle(.pill) }
                        }.disabled(!connected)
                    }
                }
            }.frame(height: min(CGFloat(messages.scheduled.items.count) * 40, 140))
        }.card(padding: 12)
        .confirmationDialog("Send this message now?", isPresented: Binding(get: { sendingNow != nil }, set: { if !$0 { sendingNow = nil } })) {
            Button("Send") { if let item = sendingNow { messages.sendScheduledNow(item.id) }; sendingNow = nil }
        } message: { Text("To \(sendingNow?.to ?? "")\n\(sendingNow?.text ?? "")") }
    }
    private static func state(_ item: ScheduledSms) -> String {
        switch item.state {
        case "pending": "Waiting"
        case "sending": "Sending…"
        case "sent": "Sent"
        case "missed": "Missed its time. Not sent"
        default: item.reason == "unconfirmed" ? "No confirmation. Check the phone before sending again" : "Not sent"
        }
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
                    ReplyMenu(replies: replies) { messages.draft = $0 }
                    TextField("Message", text: $messages.draft, axis: .vertical).textFieldStyle(.plain).lineLimit(1...4)
                        .padding(.horizontal, 14).padding(.vertical, 9).background(Theme.chip, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    Button { when = Date().addingTimeInterval(3600); later = true } label: { Image(systemName: "clock") }
                        .buttonStyle(.pill).help("Send later").accessibilityLabel("Send later").disabled(!connected || !messages.canSend)
                        .popover(isPresented: $later, arrowEdge: .top) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Send later").font(.system(size: 13.5, weight: .bold))
                                DatePicker("Time", selection: $when, in: Date().addingTimeInterval(60)..., displayedComponents: [.date, .hourAndMinute])
                                Text("Your phone sends it, so it must be on and have signal then. Normal message charges apply.")
                                    .font(.system(size: 11.5)).foregroundStyle(Theme.mute).fixedSize(horizontal: false, vertical: true)
                                Button("Schedule to \(messages.number)") { messages.schedule(at: when); later = false }.buttonStyle(.primaryPill)
                            }.padding(14).frame(width: 300)
                        }
                    Button("Send", systemImage: "paperplane.fill") { messages.send() }.buttonStyle(.primaryPill).disabled(!connected || !messages.canSend)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
