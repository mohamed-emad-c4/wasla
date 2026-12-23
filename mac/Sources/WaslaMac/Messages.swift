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
    @State private var showScheduled = false
    @State private var when = Date()
    @State private var sendingNow: ScheduledSms?
    private func date(_ time: Int64) -> String { Date(timeIntervalSince1970: Double(time) / 1000).formatted(date: .abbreviated, time: .shortened) }
    private func short(_ time: Int64) -> String {
        let date = Date(timeIntervalSince1970: Double(time) / 1000)
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        return Calendar.current.isDateInYesterday(date) ? "Yesterday" : date.formatted(date: .numeric, time: .omitted)
    }
    private var scheduled: [ScheduledSms] { messages.scheduled.items }
    private var scheduledCount: String { scheduled.count == 1 ? "1 message" : "\(scheduled.count) messages" }
    var body: some View {
        Group {
            if messages.threads.isEmpty && messages.open == nil && scheduled.isEmpty {
                if !connected { ContentUnavailableView("Phone Not Connected", systemImage: "wifi.slash", description: Text("Put your phone on the same Wi-Fi. Wasla reconnects on its own.")) }
                else if messages.loading { ProgressView("Loading messages…") }
                else { ContentUnavailableView("No Messages", systemImage: "message", description: Text(messages.note.isEmpty ? "SMS conversations on your phone appear here." : messages.note)) }
            } else {
                HStack(spacing: 0) {
                    list.frame(width: 280)
                    Divider()
                    conversation.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .navigationSubtitle(scheduled.isEmpty ? "" : scheduled.count == 1 ? "1 scheduled message" : "\(scheduled.count) scheduled messages")
        .toolbar {
            if messages.loading && !messages.threads.isEmpty { ToolbarItem { ProgressView().controlSize(.small) } }
            ToolbarItem { Button("Refresh", systemImage: "arrow.clockwise") { messages.refresh() }.help("Refresh").disabled(!connected) }
            ToolbarItem(placement: .primaryAction) { Button("New Message", systemImage: "square.and.pencil") { messages.compose() }.help("New message") }
        }
        .onAppear { if connected { messages.refresh() } }
        .sheet(isPresented: $showScheduled) { scheduledSheet }
        .sheet(isPresented: $later) { laterSheet }
    }
    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                if !scheduled.isEmpty {
                    Button { showScheduled = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "clock").font(.system(size: 17)).frame(width: 32, height: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Scheduled").font(.headline)
                                Text("\(scheduledCount) waiting on the phone").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
                        }.padding(8).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                ForEach(messages.threads) { row($0) }
                if messages.moreThreads { Button("Older Conversations") { messages.loadThreads(older: true) }.padding(8) }
            }.padding(8)
        }
    }
    private func row(_ thread: SmsThread) -> some View {
        let selected = messages.open == thread.id
        return Button { messages.select(thread) } label: {
            HStack(spacing: 8) {
                Circle().fill(thread.unread > 0 && !selected ? Color.accentColor : .clear).frame(width: 8, height: 8)
                    .accessibilityLabel(thread.unread > 0 ? "\(thread.unread) unread" : "").accessibilityHidden(thread.unread == 0)
                Avatar(name: thread.title)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        BidiText(thread.title).font(.headline).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Text(short(thread.time)).font(.subheadline).opacity(0.7)
                    }
                    BidiText(thread.snippet).font(.subheadline).opacity(0.7).lineLimit(1)
                }
            }
            .padding(8).contentShape(Rectangle())
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var scheduledSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Scheduled Messages").font(.headline).padding(.horizontal, 20).padding(.top, 20)
            Form {
                Section {
                    if scheduled.isEmpty { Text("Nothing is scheduled.").foregroundStyle(.secondary) }
                    ForEach(scheduled) { item in
                        Row("\(item.name.isEmpty ? item.to : item.name): \(item.text)", "\(date(item.at)) · \(Self.state(item))", warning: item.state == "missed" || item.state == "failed") {
                            if item.state == "missed" { Button("Send Now…") { sendingNow = item } }
                            if item.state != "sending" { Button(item.state == "pending" || item.state == "missed" ? "Cancel" : "Remove") { messages.cancelScheduled(item.id) } }
                        }.disabled(!connected)
                    }
                } footer: { Footnote("The phone keeps these and sends them, even when the Mac is off.") }
            }.formStyle(.grouped)
            HStack {
                Spacer()
                Button("New Message") { showScheduled = false; messages.compose() }
                Button("Close") { showScheduled = false }.keyboardShortcut(.defaultAction)
            }.padding([.horizontal, .bottom], 20)
        }
        .frame(width: 500, height: 380)
        .confirmationDialog("Send this message now?", isPresented: Binding(get: { sendingNow != nil }, set: { if !$0 { sendingNow = nil } })) {
            Button("Send") { if let item = sendingNow { messages.sendScheduledNow(item.id) }; sendingNow = nil }
        } message: { Text("To \(sendingNow?.to ?? "")\n\(sendingNow?.text ?? "")") }
    }
    private var laterSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Send Later").font(.headline)
            DatePicker("Time", selection: $when, in: Date().addingTimeInterval(60)..., displayedComponents: [.date, .hourAndMinute])
            Text("Your phone sends it, so it must be on and have signal then. Normal message charges apply.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { later = false }.keyboardShortcut(.cancelAction)
                Button("Schedule") { messages.schedule(at: when); later = false }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 360)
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
            ContentUnavailableView("No Conversation Selected", systemImage: "bubble.left.and.bubble.right")
        } else {
            VStack(spacing: 8) {
                if messages.open == 0 {
                    TextField("Phone number", text: $messages.number, prompt: Text("Phone number")).textFieldStyle(.roundedBorder)
                } else {
                    BidiText(messages.threads.first { $0.id == messages.open }?.title ?? messages.number).font(.headline).lineLimit(2)
                    Divider()
                }
                ScrollView {
                    LazyVStack(spacing: 8) {
                        if messages.moreMessages { Button("Older Messages") { messages.loadMessages(older: true) } }
                        ForEach(messages.messages.reversed()) { message in bubble(message) }
                    }.padding(.vertical, 6)
                }.defaultScrollAnchor(.bottom).frame(maxHeight: .infinity)
                if !connected { Note(text: "Phone is not connected.", symbol: "wifi.slash") }
                if !messages.note.isEmpty { Note(text: messages.note) }
                composer
            }.padding(.horizontal, 20).padding(.vertical, 12)
        }
    }
    private func bubble(_ message: SmsMessage) -> some View {
        VStack(alignment: message.out ? .trailing : .leading, spacing: 2) {
            BidiText(message.body).textSelection(.enabled)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .foregroundStyle(message.out ? Color.white : Color.primary)
                .background(message.out ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(date(message.time)).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: message.out ? .trailing : .leading)
        .padding(message.out ? .leading : .trailing, 60)
    }
    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            ReplyMenu(replies: replies) { messages.draft = $0 }
            HStack(alignment: .bottom, spacing: 6) {
                TextField("Text Message", text: $messages.draft, prompt: Text("Text Message"), axis: .vertical).textFieldStyle(.plain).lineLimit(1...4)
                Button { when = Date().addingTimeInterval(3600); later = true } label: { Image(systemName: "clock") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Send later").accessibilityLabel("Send later").disabled(!connected || !messages.canSend)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(.separator))
            IconButton("arrow.up", "Send") { messages.send() }.disabled(!connected || !messages.canSend)
        }
    }
}
