import SwiftUI
import AppKit

/// The look of Wasla: design/ui-v2. Glass for the navigation layer, light cards for content.
enum Theme {
    private static func adaptive(_ light: (Int, Double), _ dark: (Int, Double)) -> Color {
        func color(_ value: (Int, Double)) -> NSColor {
            NSColor(srgbRed: CGFloat((value.0 >> 16) & 255) / 255, green: CGFloat((value.0 >> 8) & 255) / 255, blue: CGFloat(value.0 & 255) / 255, alpha: value.1)
        }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? color(dark) : color(light) })
    }
    static let background = adaptive((0xeaf2f7, 1), (0x08161e, 1))
    static let ink = adaptive((0x0d2433, 1), (0xeef6fa, 1))
    static let mute = adaptive((0x4a6272, 1), (0x9fb6c4, 1))
    static let card = adaptive((0xffffff, 0.68), (0x1c3746, 0.66))
    static let chip = adaptive((0xffffff, 0.8), (0xffffff, 0.09))
    static let edge = adaptive((0xffffff, 0.85), (0xffffff, 0.12))
    static let track = adaptive((0x0d3c5a, 0.12), (0xffffff, 0.14))
    static let selected = adaptive((0x006edc, 0.13), (0x40a0ff, 0.22))
    static let accent = adaptive((0x00589f, 1), (0x7cc0ff, 1))
    static let ok = adaptive((0x08704a, 1), (0x5fd9a3, 1))
    static let danger = adaptive((0xb3261e, 1), (0xff9a8f, 1))
    static let shadow = adaptive((0x0c3c5f, 0.10), (0x000000, 0.28))
    static let blobA = adaptive((0x009696, 0.30), (0x007882, 0.45))
    static let blobB = adaptive((0x0082ff, 0.26), (0x006ee6, 0.40))
    static let blobC = adaptive((0x786ee6, 0.16), (0x5a50be, 0.22))
    static let heroStart = adaptive((0xffffff, 0.80), (0x005764, 0.65))
    static let heroEnd = adaptive((0xbee4ff, 0.65), (0x0064c8, 0.40))

    static func hex(_ value: Int) -> Color { Color(.sRGB, red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255) }
    static func gradient(_ from: Int, _ to: Int) -> LinearGradient { LinearGradient(colors: [hex(from), hex(to)], startPoint: .topLeading, endPoint: .bottomTrailing) }
    static let brand = gradient(0x005764, 0x0082ff)
    /// A little darker at the bright end, so white text on it stays readable.
    static let brandFill = gradient(0x005764, 0x006fd9)
    /// The same letter always gets the same colour.
    static func tint(_ name: String) -> Color {
        let colors = [0x178a4c, 0xa2477a, 0x0a6fd0, 0xc2412d, 0x15705f, 0x8c4a3b, 0x4a4fc4, 0x77661d]
        return hex(colors[name.unicodeScalars.reduce(0) { ($0 &+ Int($1.value)) } % colors.count])
    }
}

/// The window and panel background: soft colour under the glass.
struct Backdrop: View {
    var body: some View {
        GeometryReader { proxy in
            let size = max(proxy.size.width, proxy.size.height)
            ZStack {
                Theme.background
                RadialGradient(colors: [Theme.blobA, .clear], center: .init(x: 0.05, y: 0.05), startRadius: 0, endRadius: size * 0.55)
                RadialGradient(colors: [Theme.blobB, .clear], center: .bottomTrailing, startRadius: 0, endRadius: size * 0.65)
                RadialGradient(colors: [Theme.blobC, .clear], center: .init(x: 0.75, y: 0), startRadius: 0, endRadius: size * 0.4)
            }
        }.ignoresSafeArea()
    }
}

extension View {
    func card(padding: CGFloat = 16, radius: CGFloat = 18) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(Theme.card, RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
    /// A filled shape with its edge and shadow behind the view. The shadow is the surface's alone, so text stays crisp.
    func surface<S: ShapeStyle, F: InsettableShape>(_ style: S, _ shape: F, edge: Color = Theme.edge, radius: CGFloat = 10) -> some View {
        background { shape.fill(style).shadow(color: Theme.shadow, radius: radius, y: radius / 2) }
            .overlay(shape.strokeBorder(edge).allowsHitTesting(false))
    }
    /// Liquid Glass where macOS has it, a material elsewhere.
    @ViewBuilder func glassPanel(radius: CGFloat = 18) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Theme.edge))
                .shadow(color: Theme.shadow, radius: 10, y: 5)
        }
    }
}

/// The capsule buttons: brand gradient for the main action, a light chip for the rest.
struct PillButton: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration, prominent: prominent) }
    private struct Pill: View {
        let configuration: Configuration
        let prominent: Bool
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(prominent ? Color.white : configuration.role == .destructive ? Theme.danger : Theme.ink)
                .padding(.horizontal, 14).frame(minHeight: 32)
                .surface(prominent ? AnyShapeStyle(Theme.brandFill) : AnyShapeStyle(Theme.chip), Capsule(), edge: Theme.edge.opacity(prominent ? 0.4 : 1), radius: 4)
                .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
                .contentShape(Capsule())
        }
    }
}
extension ButtonStyle where Self == PillButton {
    static var pill: PillButton { PillButton() }
    static var primaryPill: PillButton { PillButton(prominent: true) }
}

struct IconTile: View {
    let symbol: String
    var fill: AnyShapeStyle = AnyShapeStyle(Theme.brand)
    var size: CGFloat = 36
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.46, weight: .medium)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(fill, in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct PageHeader<Actions: View>: View {
    let symbol, title, subtitle: String
    @ViewBuilder var actions: Actions
    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 22, weight: .bold)).accessibilityAddTraits(.isHeader)
                if !subtitle.isEmpty { Text(subtitle).font(.system(size: 12.5)).foregroundStyle(Theme.mute).lineLimit(2) }
            }
            Spacer(minLength: 8)
            actions
        }
    }
}
extension PageHeader where Actions == EmptyView {
    init(symbol: String, title: String, subtitle: String) { self.init(symbol: symbol, title: title, subtitle: subtitle) { EmptyView() } }
}

/// A small note or error under the header or inside a card.
struct Note: View {
    let text: String
    var symbol = "info.circle"
    var color = Theme.mute
    var body: some View {
        Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: symbol) }
            .font(.system(size: 12)).foregroundStyle(color)
    }
}

struct CardTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .bold)).kerning(0.6).foregroundStyle(Theme.mute)
            .accessibilityAddTraits(.isHeader)
    }
}

struct ProgressBar: View {
    let value: Double
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule().fill(LinearGradient(colors: [Theme.hex(0x005764), Theme.hex(0x0082ff)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: proxy.size.width * max(0, min(1, value)))
            }
        }
        .frame(height: 6)
        .accessibilityElement().accessibilityValue("\(Int(max(0, min(1, value)) * 100)) percent")
    }
}

struct DropZone: View {
    let text: String
    var compact = true
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Group {
            if compact { HStack(spacing: 10) { icon; Text(text) } } else { VStack(spacing: 8) { icon; Text(text) } }
        }
        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.accent)
        .frame(maxWidth: .infinity).padding(.vertical, compact ? 14 : 18)
        .overlay(shape.strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
    }
    private var icon: some View { Image(systemName: "square.and.arrow.up").font(.system(size: 18, weight: .medium)) }
}

/// A Mac and a phone linked together, drawn in the 360×170 space of the mockup.
struct LinkIllustration: View {
    var connected = true
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 360, size.height / 170)
            context.translateBy(x: (size.width - 360 * scale) / 2, y: (size.height - 170 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: Color) {
                context.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r, style: .continuous), with: .color(color))
            }
            func screen(_ rect: CGRect, _ r: CGFloat) {
                context.fill(Path(roundedRect: rect, cornerRadius: r, style: .continuous),
                             with: .linearGradient(Gradient(colors: [Theme.hex(0x005764), Theme.hex(0x0082ff)]), startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
            }
            context.fill(Path(ellipseIn: CGRect(x: 15, y: 143, width: 330, height: 18)), with: .color(Theme.hex(0x0b4a6e).opacity(0.12)))
            box(18, 30, 178, 108, 12, Theme.hex(0x0d2b3a)); screen(CGRect(x: 25, y: 37, width: 164, height: 94), 6)
            var base = Path(); base.move(to: CGPoint(x: 4, y: 138)); base.addLine(to: CGPoint(x: 210, y: 138)); base.addLine(to: CGPoint(x: 200, y: 148)); base.addLine(to: CGPoint(x: 14, y: 148)); base.closeSubpath()
            context.fill(base, with: .color(Theme.hex(0xb9ccd8)))
            box(42, 56, 70, 56, 8, .white.opacity(0.22)); box(120, 56, 52, 24, 8, .white.opacity(0.35)); box(120, 88, 52, 24, 8, .white.opacity(0.18))
            box(272, 18, 70, 132, 16, Theme.hex(0x0d2b3a)); screen(CGRect(x: 277, y: 23, width: 60, height: 122), 11)
            box(285, 42, 44, 30, 7, .white.opacity(0.3)); box(285, 80, 44, 16, 6, .white.opacity(0.2)); box(285, 102, 44, 16, 6, .white.opacity(0.2))
            let dashes = StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 8])
            var top = Path(); top.move(to: CGPoint(x: 200, y: 76)); top.addCurve(to: CGPoint(x: 266, y: 76), control1: CGPoint(x: 222, y: 58), control2: CGPoint(x: 246, y: 58))
            var bottom = Path(); bottom.move(to: CGPoint(x: 266, y: 100)); bottom.addCurve(to: CGPoint(x: 200, y: 100), control1: CGPoint(x: 244, y: 118), control2: CGPoint(x: 220, y: 118))
            context.stroke(top, with: .color(Theme.hex(0x0082ff)), style: dashes)
            context.stroke(bottom, with: .color(Theme.hex(0x0a8f8f)), style: dashes)
            context.fill(Path(ellipseIn: CGRect(x: 218, y: 73, width: 30, height: 30)), with: .color(.white))
            // A tick when the two are linked, a dash while waiting.
            var mark = Path()
            if connected { mark.move(to: CGPoint(x: 226, y: 88)); mark.addLine(to: CGPoint(x: 231, y: 93)); mark.addLine(to: CGPoint(x: 240, y: 83)) }
            else { mark.move(to: CGPoint(x: 226, y: 88)); mark.addLine(to: CGPoint(x: 240, y: 88)) }
            context.stroke(mark, with: .color(Theme.hex(connected ? 0x0a7a52 : 0x77661d)), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
        .accessibilityElement().accessibilityLabel(connected ? "A Mac and a phone linked together" : "A Mac and a phone waiting to link")
    }
}

/// Items side by side, wrapping onto more rows instead of cutting the names in a narrow window.
struct FlowRow: Layout {
    var spacing: CGFloat = 8
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += row + spacing; row = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing; row = max(row, size.height); widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + row), origins)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { arrange(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, origin) in zip(subviews, arrange(bounds.width, subviews).origins) {
            view.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }
}
