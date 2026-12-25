// V34.3 — De knoppen van de leesweergave: letters, kleur en lettertype, voorlezen en sluiten. Zweeft onder in de pagina,
// op de plek van je duim. Mac, iPhone en iPad.
import SwiftUI

struct ReaderBar: View {
    @ObservedObject var session: WebSession
    @ObservedObject private var voice = ReaderVoice.shared
    @State private var style = ReaderStyle.load()
    @State private var showingLook = false
    @Environment(\.joeToepTheme) private var theme

    private var mine: Bool { voice.reads(session) }

    var body: some View {
        HStack(spacing: 2) {
            Button { showingLook = true } label: { Text("Aa").font(.system(size: 17, weight: .medium, design: .serif)).modifier(ReaderBarButton()) }
                .accessibilityLabel("Text and colours").accessibilityIdentifier("reader.look").help("Text and colours")
                .popover(isPresented: $showingLook, arrowEdge: .bottom) {
                    ReaderLook(style: $style).environment(\.joeToepTheme, theme).tint(theme.accent)
                        .preferredColorScheme(theme.style.colorScheme)
                        #if os(iOS)
                        .presentationCompactAdaptation(.popover)
                        #endif
                }
            if mine {
                symbol("backward.fill", "Previous paragraph", "reader.previous") { voice.skip(-1) }
                symbol(voice.state == .speaking ? "pause.fill" : "play.fill", voice.state == .speaking ? "Pause reading" : "Continue reading", "reader.listen", strong: true) { voice.toggle() }
                symbol("forward.fill", "Next paragraph", "reader.next") { voice.skip(1) }
                Button { voice.setRate(ReadAloud.nextRate(after: voice.rate)) } label: {
                    Text(ReadAloud.label(voice.rate)).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit().modifier(ReaderBarButton())
                }
                .accessibilityLabel("Speed").accessibilityValue(ReadAloud.label(voice.rate)).accessibilityIdentifier("reader.speed").help("Speed")
            } else {
                Button { session.listen() } label: {
                    HStack(spacing: 7) { Image(systemName: "speaker.wave.2.fill").font(.system(size: 14, weight: .medium)); Text("Listen").font(.callout.weight(.medium)) }
                        .padding(.horizontal, 12).frame(height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Listen").accessibilityIdentifier("reader.listen").help("Read this page aloud")
            }
            symbol("xmark", "Close reader", "reader.close") { session.closeReader() }
        }
        .buttonStyle(.plain).foregroundStyle(theme.foreground)
        .padding(.horizontal, 6)
        .joeToepGlass(in: Capsule())
        .shadow(color: .black.opacity(0.18), radius: 14, y: 5)
        .animation(Motion.spring(0.32), value: mine)
        .onChange(of: style) { _, new in new.save(); session.applyReaderStyle(new) }
        .onAppear { style = .load() }   // in een andere tab veranderd
        .accessibilityElement(children: .contain).accessibilityIdentifier("reader.bar")
    }
    private func symbol(_ name: String, _ label: String, _ id: String, strong: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: strong ? 18 : 14, weight: .medium)).contentTransition(.symbolEffect(.replace)).modifier(ReaderBarButton())
        }
        .accessibilityLabel(label).accessibilityIdentifier(id).help(label)
    }
}

private struct ReaderBarButton: ViewModifier {
    func body(content: Content) -> some View { content.frame(width: 44, height: 44).contentShape(Rectangle()) }
}

/// Grootte, kleur en lettertype.
private struct ReaderLook: View {
    @Binding var style: ReaderStyle
    @Environment(\.joeToepTheme) private var theme
    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                size("textformat.size.smaller", "Smaller text", "reader.smaller", enabled: style.canShrink) { style.grow(-1) }
                Text("\(Int(style.size))").font(.callout.weight(.medium)).monospacedDigit().frame(width: 34).contentTransition(.numericText())
                    .accessibilityIdentifier("reader.size").accessibilityLabel("Text size \(Int(style.size))")
                size("textformat.size.larger", "Larger text", "reader.larger", enabled: style.canGrow) { style.grow(1) }
            }
            HStack(spacing: 14) {
                ForEach(ReaderStyle.Theme.allCases) { choice in
                    Button { style.theme = choice } label: { swatch(choice) }
                        .buttonStyle(.plain).accessibilityLabel(choice.title).accessibilityAddTraits(style.theme == choice ? .isSelected : [])
                        .accessibilityIdentifier("reader.theme.\(choice.rawValue)").help(choice.title)
                }
            }
            Picker("Font", selection: $style.font) { ForEach(ReaderStyle.Font.allCases) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("reader.font")
        }
        .padding(18).frame(width: 268)
        .animation(Motion.quick(), value: style)
    }
    private func size(_ name: String, _ label: String, _ id: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 17, weight: .medium)).frame(maxWidth: .infinity).frame(height: 42)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(theme.foreground.opacity(0.08))).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.35).accessibilityLabel(label).accessibilityIdentifier(id).help(label)
    }
    private func swatch(_ choice: ReaderStyle.Theme) -> some View {
        let light = Color(red: 0.984, green: 0.98, blue: 0.969), dark = Color(red: 0.11, green: 0.11, blue: 0.118), sepia = Color(red: 0.965, green: 0.925, blue: 0.851)
        return ZStack {
            switch choice {
            case .auto: LinearGradient(stops: [.init(color: light, location: 0.5), .init(color: dark, location: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)
            case .light: light
            case .sepia: sepia
            case .dark: dark
            }
        }
        .clipShape(Circle()).frame(width: 34, height: 34)
        .overlay(Circle().strokeBorder(theme.foreground.opacity(0.18), lineWidth: 0.5))
        .padding(4).overlay(Circle().strokeBorder(style.theme == choice ? theme.accent : .clear, lineWidth: 2)).contentShape(Circle())
    }
}
