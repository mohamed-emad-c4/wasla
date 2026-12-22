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
    private func detail(_ call: CallEntry) -> String {
        var parts = [["incoming": "Incoming", "outgoing": "Outgoing", "missed": "Missed", "rejected": "Rejected", "blocked": "Blocked"][call.type] ?? "Call"]
        parts.append(Date(timeIntervalSince1970: Double(call.time) / 1000).formatted(date: .abbreviated, time: .shortened))
        if call.duration > 0 { parts.append(Duration.seconds(call.duration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))) }
        if !call.name.isEmpty { parts.append(call.number) }
        return parts.joined(separator: " · ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(symbol: "phone", title: "Calls", subtitle: "Call history from your phone") {
                if book.loading { ProgressView().controlSize(.small) }
                Toggle("Missed only", isOn: $missedOnly).toggleStyle(.checkbox)
                Button("Refresh", systemImage: "arrow.clockwise") { book.loadCalls() }.buttonStyle(.pill).disabled(!connected)
            }
            if !connected { Note(text: "Phone is not connected.", symbol: "wifi.slash") }
            if !book.note.isEmpty { Note(text: book.note) }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(book.calls.filter { !missedOnly || $0.missed }) { call in
                        HStack(spacing: 12) {
                            IconTile(symbol: call.type == "outgoing" ? "phone.arrow.up.right" : call.missed ? "phone.arrow.down.left.fill" : "phone.arrow.down.left",
                                     fill: AnyShapeStyle(call.missed ? Theme.gradient(0xb3261e, 0xd9534a) : Theme.gradient(0x08704a, 0x178a4c)), size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(call.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(call.missed ? Theme.danger : Theme.ink).lineLimit(1)
                                Text(detail(call)).font(.system(size: 12)).foregroundStyle(Theme.mute).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if Dial.number(call.number) != nil {
                                Button("Call", systemImage: "phone") { book.asking = (call.title, call.number) }.buttonStyle(.pill).disabled(!connected)
                                Button("Message", systemImage: "message") { message(call.number) }.buttonStyle(.pill)
                            }
                        }.card(padding: 10, radius: 14)
                    }
                    if book.moreCalls { Button("Older calls") { book.loadCalls(older: true) }.buttonStyle(.pill).disabled(!connected).padding(6) }
                }.padding(2)
            }
        }
        .onAppear { if connected { book.loadCalls() } }
        .modifier(DialDialog(book: book))
    }
}

struct ContactsView: View {
    @Bindable var book: PhoneBook
    let connected: Bool
    let message: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(symbol: "person.crop.circle", title: "Contacts", subtitle: "Search your phone's contacts") {
                if book.loading { ProgressView().controlSize(.small) }
            }
            SearchField(prompt: "Name or number", text: $book.query)
            if !connected { Note(text: "Phone is not connected.", symbol: "wifi.slash") }
            if !book.note.isEmpty { Note(text: book.note) }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(book.contacts) { contact in
                        HStack(alignment: .top, spacing: 12) {
                            Text(String(contact.name.prefix(1)).uppercased()).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 36, height: 36).background(Theme.tint(contact.name), in: Circle()).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 8) {
                                Text(contact.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                                ForEach(contact.numbers, id: \.number) { number in
                                    HStack(spacing: 8) {
                                        Text(number.number).font(.system(size: 12.5)).textSelection(.enabled)
                                        Text(number.label).font(.system(size: 11.5)).foregroundStyle(Theme.mute)
                                        Spacer(minLength: 0)
                                        Button("Call", systemImage: "phone") { book.asking = (contact.name, number.number) }.buttonStyle(.pill).disabled(!connected)
                                        Button("Message", systemImage: "message") { message(number.number) }.buttonStyle(.pill)
                                    }
                                }
                            }
                        }.card(padding: 12, radius: 14)
                    }
                    if book.moreContacts { Note(text: "More contacts match. Type more of the name.") }
                    if book.contacts.isEmpty && !book.loading && connected && book.note.isEmpty { Note(text: "No contacts found.") }
                }.padding(2)
            }
        }
        // A short pause in typing before asking the phone.
        .task(id: "\(book.query)\(connected)") {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled && connected { book.search() }
        }
        .modifier(DialDialog(book: book))
    }
}
