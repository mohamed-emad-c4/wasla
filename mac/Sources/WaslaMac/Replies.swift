import SwiftUI
import WaslaCore

/// Ready-made answers for messages and notifications.
@MainActor @Observable final class Replies {
    private(set) var list: [String]
    @ObservationIgnored var changed: (([String]) -> Void)?
    init() { list = QuickReplies.clean(UserDefaults.standard.stringArray(forKey: "quickReplies") ?? QuickReplies.defaults) }
    func set(_ next: [String]) {
        list = QuickReplies.clean(next)
        UserDefaults.standard.set(list, forKey: "quickReplies")
        changed?(list)
    }
}

/// Puts a ready answer in the box. Sending is still a separate press.
struct ReplyMenu: View {
    let replies: Replies
    let pick: (String) -> Void
    var body: some View {
        Menu {
            ForEach(replies.list, id: \.self) { reply in Button(reply) { pick(reply) } }
            if replies.list.isEmpty { Text("Add quick replies in Settings.") }
        } label: { Image(systemName: "text.bubble") }
            .menuStyle(.button).buttonStyle(.pill).menuIndicator(.hidden).fixedSize()
            .help("Quick replies").accessibilityLabel("Quick replies")
    }
}

struct RepliesSettings: View {
    let replies: Replies
    @State private var next = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingText(title: "Quick replies", subtitle: "Offered in Messages, on notifications, and in the Mac's notification menu")
            ForEach(replies.list, id: \.self) { reply in
                HStack {
                    Text(reply).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                    Button { replies.set(replies.list.filter { $0 != reply }) } label: { Image(systemName: "trash") }.buttonStyle(.pill).help("Remove").accessibilityLabel("Remove \(reply)")
                }
            }
            HStack {
                TextField("New quick reply", text: $next).textFieldStyle(.roundedBorder).onSubmit(add)
                Button("Add", action: add).buttonStyle(.pill).disabled(next.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }.card(padding: 18)
    }
    private func add() { replies.set(replies.list + [next]); next = "" }
}
