import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Small pieces shared by the pages (design/ui-v3). Colours, fonts and materials are the system's.
enum Look {
    private static func hex(_ value: Int) -> Color { Color(.sRGB, red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255) }
    /// The same name always gets the same colour.
    static func tint(_ name: String) -> Color {
        let colors = [0x34a853, 0xe8710a, 0x1a73e8, 0xd93025, 0x0f9d8a, 0x8e5bd9, 0x5f6368, 0xb06000]
        return hex(colors[name.unicodeScalars.reduce(0) { ($0 &+ Int($1.value)) } % colors.count])
    }
    /// A text reads in the direction of its first letter, whatever the interface around it.
    static func isRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x1E800...0x1EFFF: return true
            default: return false
            }
        }
        return false
    }
    /// A file name reads left to right even in Arabic, so its extension stays at the end.
    static func fileName(_ name: String) -> String { "\u{200E}" + name }
    static func bytes(_ count: Int64) -> String { ByteCountFormatter.string(fromByteCount: count, countStyle: .file) }
    static func capped(_ count: Int) -> String { count > 99 ? "99+" : "\(count)" }
    static func fileIcon(_ name: String, folder: Bool = false) -> NSImage {
        NSWorkspace.shared.icon(for: folder ? .folder : UTType(filenameExtension: (name as NSString).pathExtension) ?? .data)
    }
}

/// Text from the phone: a name, a message, a notification.
struct BidiText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        let right = Look.isRightToLeft(text)
        // The lines still start at the left edge; only the order inside them follows the language.
        Text(verbatim: text).multilineTextAlignment(right ? .trailing : .leading)
            .environment(\.layoutDirection, right ? .rightToLeft : .leftToRight)
    }
}

/// A person: the first letter, or a silhouette for a number or nothing.
struct Avatar: View {
    let name: String
    var size: CGFloat = 32
    var body: some View {
        let first = name.trimmingCharacters(in: .whitespaces).first
        ZStack {
            Circle().fill(Color(nsColor: .systemGray).gradient)
            if let first, first.isLetter { Text(String(first).uppercased()).font(.system(size: size * 0.42, weight: .semibold)) }
            else { Image(systemName: "person.fill").font(.system(size: size * 0.46)) }
        }
        .foregroundStyle(.white).frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// An app's own icon, or its first letter on a colour when the phone has not sent one.
struct AppTile: View {
    var image: NSImage?
    var data: Data?
    let name: String
    var size: CGFloat = 28
    var body: some View {
        Group {
            if let image = image ?? data.flatMap(NSImage.init(data:)) { Image(nsImage: image).resizable().interpolation(.high).scaledToFit() }
            else {
                RoundedRectangle(cornerRadius: size * 0.25, style: .continuous).fill(Look.tint(name))
                    .overlay(Text(String(name.prefix(1)).uppercased()).font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.white))
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// A round button with a symbol, named for VoiceOver and on hover.
struct IconButton: View {
    let symbol, label: String
    let action: () -> Void
    init(_ symbol: String, _ label: String, action: @escaping () -> Void) { self.symbol = symbol; self.label = label; self.action = action }
    var body: some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 12, height: 12) }
            .buttonBorderShape(.circle).help(label).accessibilityLabel(label)
    }
}

/// A line of a grouped form: something on the left, a title over a subtitle, controls on the right.
struct Row<Lead: View, Trail: View>: View {
    let title: String
    var subtitle = ""
    var warning = false
    @ViewBuilder var lead: Lead
    @ViewBuilder var trail: Trail
    var body: some View {
        HStack(spacing: 10) {
            lead
            VStack(alignment: .leading, spacing: 2) {
                BidiText(title).lineLimit(2)
                if !subtitle.isEmpty { BidiText(subtitle).font(.subheadline).foregroundStyle(warning ? Color.red : Color.secondary).lineLimit(3) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trail
        }
    }
}
extension Row where Lead == EmptyView {
    init(_ title: String, _ subtitle: String = "", warning: Bool = false, @ViewBuilder trail: () -> Trail) {
        self.init(title: title, subtitle: subtitle, warning: warning, lead: { EmptyView() }, trail: trail)
    }
}

/// A line of news or an error at the top of a page.
struct Note: View {
    let text: String
    var symbol = "info.circle"
    var error = false
    var body: some View {
        Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: symbol) }
            .font(.callout).foregroundStyle(error ? Color.red : Color.secondary)
    }
}

/// The small print under a group.
struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
}

extension View {
    /// The grouped form of System Settings, kept to a readable width in a wide window.
    func pageForm() -> some View {
        formStyle(.grouped).frame(maxWidth: 700).frame(maxWidth: .infinity)
    }
}
