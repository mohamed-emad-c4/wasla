import SwiftUI
import WaslaCore

/// The phone's call log and contacts. A call is only started after the user confirms it here.
@MainActor @Observable final class PhoneBook {
    private(set) var calls: [CallEntry] = []
    private(set) var moreCalls = false
    private(set) var contacts: [Contact] = []
    private(set) var moreContacts = false
    private(set) var loading = false
    private(set) var note = ""
    var query = ""
    /// The call waiting for a yes.
    var asking: (name: String, number: String)?
    @ObservationIgnored private var callsRequest = ""
    @ObservationIgnored private var contactsRequest = ""
    @ObservationIgnored private var dialRequest = ""
    @ObservationIgnored private var olderCalls = false
    private let server: Server
    init(server: Server) {
        self.server = server
        server.onFeatureMessage { [weak self] type, data in
            let decoder = JSONDecoder()
            if type == "calls", let wire = try? decoder.decode(CallsWire.self, from: data) { Task { @MainActor in self?.receive(wire) } }
            else if type == "contacts", let wire = try? decoder.decode(ContactsWire.self, from: data) { Task { @MainActor in self?.receive(wire) } }
            else if type == "call_dialed", let wire = try? decoder.decode(DialResultWire.self, from: data) { Task { @MainActor in self?.receive(wire) } }
        }
    }
    func loadCalls(older: Bool = false) {
        olderCalls = older; note = ""
        let request = PhoneRequest("calls_list", before: older ? calls.last?.time : nil)
        callsRequest = request.req; ask(request) { self.callsRequest }
    }
    func search() {
        note = ""
        let request = PhoneRequest("contacts_search", query: String(query.prefix(100)))
        contactsRequest = request.req; ask(request) { self.contactsRequest }
    }
    private func ask(_ request: PhoneRequest, latest: @escaping @MainActor () -> String) {
        loading = true; server.sendFeature(request)
        Task {
            try? await Task.sleep(for: .seconds(15))
            if loading && latest() == request.req { loading = false; note = "No answer from the phone. Make sure Wasla on the phone is up to date." }
        }
    }
    func dial(_ number: String) {
        guard let number = Dial.number(number) else { note = "This number can only be dialled on the phone."; return }
        let request = PhoneRequest("call_dial", number: number)
        dialRequest = request.req; note = "Asking the phone to call…"; server.sendFeature(request)
        Task {
            try? await Task.sleep(for: .seconds(15))
            if dialRequest == request.req { dialRequest = ""; note = "The phone did not confirm. Check the phone before calling again." }
        }
    }
    func disconnected() { loading = false }
    private static func text(_ reason: String) -> String {
        reason == "not_allowed" ? "Open Wasla on your phone and allow “Calls and contacts on your Mac”." : "Could not read this from your phone."
    }
    private func receive(_ wire: CallsWire) {
        guard wire.req == callsRequest else { return }
        loading = false
        if let reason = wire.reason { note = Self.text(reason); return }
        let items = wire.items ?? []
        calls = olderCalls ? calls + items.filter { item in !calls.contains { $0.id == item.id } } : items
        moreCalls = wire.more ?? false
    }
    private func receive(_ wire: ContactsWire) {
        guard wire.req == contactsRequest else { return }
        loading = false
        if let reason = wire.reason { note = Self.text(reason); return }
        contacts = wire.items ?? []; moreContacts = wire.more ?? false
    }
    private func receive(_ wire: DialResultWire) {
        guard wire.req == dialRequest else { return }
        dialRequest = ""
        if wire.ok { note = "Calling. Talk on your phone or its headset." }
        else { note = wire.reason == "not_allowed" ? Self.text("not_allowed") : "The phone could not start the call." }
    }
}

private struct DialDialog: ViewModifier {
    @Bindable var book: PhoneBook
    func body(content: Content) -> some View {
        content.confirmationDialog("Call \(book.asking?.name ?? "") from your phone?", isPresented: Binding(get: { book.asking != nil }, set: { if !$0 { book.asking = nil } })) {
            Button("Call") { if let number = book.asking?.number { book.dial(number) }; book.asking = nil }
        } message: { Text("\(book.asking?.number ?? "")\nYou talk on the phone, not on the Mac.") }
    }
}

struct CallsView: View {
    @Bindable var book: PhoneBook
    let connected: Bool
    let message: (String) -> Void
    @State private var missedOnly = false
    @State private var hovered: Int64?
    private func detail(_ call: CallEntry) -> String {
        var parts = [["incoming": "Incoming", "outgoing": "Outgoing", "missed": "Missed", "rejected": "Rejected", "blocked": "Blocked"][call.type] ?? "Call"]
        if call.duration > 0 { parts.append(Duration.seconds(call.duration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))) }
        if !call.name.isEmpty { parts.append(call.number) }
        return parts.joined(separator: " · ")
    }
    private func when(_ call: CallEntry) -> String {
        let date = Date(timeIntervalSince1970: Double(call.time) / 1000)
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return time }
        return Calendar.current.isDateInYesterday(date) ? "Yesterday" : date.formatted(date: .abbreviated, time: .omitted)
    }
    private var shown: [CallEntry] { book.calls.filter { !missedOnly || $0.missed } }
    var body: some View {
        Group {
            if book.calls.isEmpty {
                if !connected { ContentUnavailableView("Phone Not Connected", systemImage: "wifi.slash", description: Text("Put your phone on the same Wi-Fi. Wasla reconnects on its own.")) }
                else if book.loading { ProgressView("Loading calls…") }
                else { ContentUnavailableView("No Calls", systemImage: "phone", description: Text(book.note.isEmpty ? "The phone’s call history appears here." : book.note)) }
            } else {
                Form {
                    if !book.note.isEmpty { Section { Note(text: book.note) } }
                    Section {
                        ForEach(shown) { row($0) }
                        if book.moreCalls { Button("Older Calls") { book.loadCalls(older: true) }.disabled(!connected) }
                    } footer: { Footnote("Point at a call to see Call and Message. A call starts on the phone after you confirm it.") }
                }.pageForm()
            }
        }
        .toolbar {
            if book.loading && !book.calls.isEmpty { ToolbarItem { ProgressView().controlSize(.small) } }
            ToolbarItem { Picker("Show", selection: $missedOnly) { Text("All").tag(false); Text("Missed").tag(true) }.pickerStyle(.segmented) }
            ToolbarItem(placement: .primaryAction) { Button("Refresh", systemImage: "arrow.clockwise") { book.loadCalls() }.help("Refresh").disabled(!connected) }
        }
        .onAppear { if connected { book.loadCalls() } }
        .modifier(DialDialog(book: book))
    }
    private func row(_ call: CallEntry) -> some View {
        let dialable = Dial.number(call.number) != nil
        return HStack(spacing: 10) {
            Avatar(name: call.title)
            VStack(alignment: .leading, spacing: 2) {
                BidiText(call.title).font(.headline).foregroundStyle(call.missed ? Color.red : Color.primary).lineLimit(1)
                Text(detail(call)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if dialable && hovered == call.id {
                Button("Call", systemImage: "phone") { book.asking = (call.title, call.number) }.disabled(!connected)
                Button("Message", systemImage: "message") { message(call.number) }
            }
            Text(when(call)).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(minHeight: 34).contentShape(Rectangle())
        .onHover { inside in if inside { hovered = call.id } else if hovered == call.id { hovered = nil } }
        .contextMenu {
            if dialable {
                Button("Call") { book.asking = (call.title, call.number) }.disabled(!connected)
                Button("Message") { message(call.number) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            if dialable {
                Button("Call") { book.asking = (call.title, call.number) }
                Button("Message") { message(call.number) }
            }
        }
    }
}

struct ContactsView: View {
    @Bindable var book: PhoneBook
    let connected: Bool
    let message: (String) -> Void
    @State private var chosen: Int64?
    private var contact: Contact? { book.contacts.first { $0.id == chosen } ?? book.contacts.first }
    var body: some View {
        VStack(spacing: 0) {
            if !book.note.isEmpty { Note(text: book.note).padding(.horizontal, 20).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading) }
            if !connected && book.contacts.isEmpty { ContentUnavailableView("Phone Not Connected", systemImage: "wifi.slash", description: Text("Put your phone on the same Wi-Fi. Wasla reconnects on its own.")) }
            else if book.contacts.isEmpty {
                if book.loading { ProgressView("Searching…").frame(maxWidth: .infinity, maxHeight: .infinity) }
                else { ContentUnavailableView("No Contacts Found", systemImage: "person.crop.circle", description: Text("Search by name or number.")) }
            } else {
                HStack(spacing: 0) {
                    List(selection: Binding(get: { contact?.id }, set: { chosen = $0 })) {
                        ForEach(book.contacts) { contact in
                            HStack(spacing: 8) { Avatar(name: contact.name, size: 26); BidiText(contact.name).lineLimit(1) }.tag(contact.id)
                        }
                        if book.moreContacts { Text("More contacts match. Type more of the name.").font(.subheadline).foregroundStyle(.secondary) }
                    }.listStyle(.inset).frame(width: 280)
                    Divider()
                    if let contact { card(contact) }
                }
            }
        }
        .searchable(text: $book.query, prompt: "Name or number")
        .toolbar { if book.loading { ToolbarItem { ProgressView().controlSize(.small) } } }
        // A short pause in typing before asking the phone.
        .task(id: "\(book.query)\(connected)") {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled && connected { book.search() }
        }
        .modifier(DialDialog(book: book))
    }
    private func card(_ contact: Contact) -> some View {
        VStack(spacing: 10) {
            Avatar(name: contact.name, size: 76)
            BidiText(contact.name).font(.title2.bold()).lineLimit(3).textSelection(.enabled).padding(.horizontal, 20)
            Form {
                Section {
                    ForEach(contact.numbers, id: \.number) { number in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(number.number).textSelection(.enabled).monospacedDigit()
                                if !number.label.isEmpty { BidiText(number.label).font(.subheadline).foregroundStyle(.secondary) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Button("Call", systemImage: "phone") { book.asking = (contact.name, number.number) }.disabled(!connected)
                            Button("Message", systemImage: "message") { message(number.number) }
                        }
                    }
                }
            }.formStyle(.grouped).frame(maxWidth: 500)
        }.padding(.top, 28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
