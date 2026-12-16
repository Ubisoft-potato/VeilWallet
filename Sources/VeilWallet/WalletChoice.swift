import SwiftUI
import WalletCore

/// Decoration leaves the native editor, selection and IME composition intact.
struct InputSurface: ViewModifier {
    let focused: Bool
    var invalid = false
    var search = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering = false

    func body(content: Content) -> some View {
        let border: Color = invalid ? .orange : enabled && focused ? .veilFocus : enabled && hovering ? .veilHoverBorder : .veilControlBorder
        content.background {
            Group {
                if search { Capsule().fill(border).overlay(Capsule().fill(Color.veilControl).padding(1)) }
                else { RoundedRectangle(cornerRadius: 13).fill(Color.veilControl) }
            }.allowsHitTesting(false)
        }
            .overlay {
                Group {
                    if !search { RoundedRectangle(cornerRadius: 13).strokeBorder(border) }
                }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: border)
                    .allowsHitTesting(false)
            }
            .opacity(enabled ? 1 : 0.58)
            .onHover { hovering = $0 }
    }
}

private struct SingleLineSurface: ViewModifier {
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).focused($focused)
            .padding(.horizontal, 12).frame(minHeight: 40)
            .contentShape(Rectangle())
            .onTapGesture { if enabled { focused = true } }
            .modifier(InputSurface(focused: focused))
    }
}

struct WalletInput: View {
    let prompt: String
    @Binding var text: String
    init(_ prompt: String, text: Binding<String>) {
        self.prompt = prompt
        _text = text
    }
    var body: some View {
        TextField(prompt, text: $text, prompt: Text(prompt).foregroundColor(.veilPlaceholder))
            .modifier(SingleLineSurface())
    }
}

struct WalletSecureInput: View {
    let prompt: String
    @Binding var text: String

    init(_ prompt: String, text: Binding<String>) {
        self.prompt = prompt
        _text = text
    }
    var body: some View {
        SecureField(prompt, text: $text, prompt: Text(prompt).foregroundColor(.veilPlaceholder))
            .modifier(SingleLineSurface()).privacySensitive()
    }
}

struct WalletEditor: View {
    @Binding var text: String
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        TextEditor(text: $text).scrollContentBackground(.hidden).focused($focused)
            .padding(.vertical, 9).padding(.horizontal, 7)
            .contentShape(Rectangle()).onTapGesture { if enabled { focused = true } }
            .modifier(InputSurface(focused: focused))
    }
}

/// Only expensive list filters wait for typing to settle. Transaction fields
/// always update their real binding immediately, including during rapid edits.
struct ListSearch: View {
    let prompt: String
    @Binding var text: String
    @ViewState private var draft: String

    init(prompt: String, text: Binding<String>) {
        self.prompt = prompt
        _text = text
        _draft = ViewState(initialValue: text.wrappedValue)
    }
    var body: some View {
        WalletSearch(prompt: prompt, text: $draft)
            .task(id: draft) {
                guard draft != text else { return }
                let requested = draft
                if !requested.isEmpty {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                }
                if !Task.isCancelled, requested == draft { text = requested }
            }
            .onSubmit { text = draft }
            .onChange(of: text) { _, updated in if updated != draft { draft = updated } }
    }
}

struct SearchCommands {
    let move: (Int) -> Void
    let submit: () -> Void
    let cancel: () -> Void
}

/// In a focused macOS text editor arrows are editing commands, so an outer
/// SwiftUI key handler does not see them. Keep routing local to this field.
private struct MenuSearchEditor: NSViewRepresentable {
    let prompt: String
    @Binding var text: String
    @Binding var focused: Bool
    let commands: SearchCommands

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.font = .systemFont(ofSize: 13)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        field.isEnabled = context.environment.isEnabled
        if field.placeholderAttributedString?.string != prompt {
            field.placeholderAttributedString = NSAttributedString(string: prompt, attributes: [
                .foregroundColor: NSColor(Color.veilPlaceholder)
            ])
            field.setAccessibilityLabel(prompt)
        }
        let editor = field.currentEditor() as? NSTextView
        if editor?.hasMarkedText() != true, field.stringValue != text { field.stringValue = text }
        if focused && field.isEnabled && editor == nil {
            DispatchQueue.main.async { [weak field, weak coordinator = context.coordinator] in
                guard let field, field.isEnabled, coordinator?.parent.focused == true, field.currentEditor() == nil else { return }
                field.window?.makeFirstResponder(field)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: MenuSearchEditor
        init(_ parent: MenuSearchEditor) { self.parent = parent }
        func controlTextDidBeginEditing(_ notification: Notification) { parent.focused = true }
        func controlTextDidEndEditing(_ notification: Notification) { parent.focused = false }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch NSStringFromSelector(command) {
            case "moveUp:": parent.commands.move(-1)
            case "moveDown:": parent.commands.move(1)
            case "insertNewline:": parent.commands.submit()
            case "cancelOperation:": parent.commands.cancel()
            default: return false
            }
            return true
        }
    }
}

struct WalletSearch: View {
    let prompt: String
    @Binding var text: String
    var commands: SearchCommands?
    @Environment(\.isEnabled) private var enabled
    @FocusState private var fieldFocused: Bool
    @ViewState private var menuFocused = false
    private var focused: Bool { commands == nil ? fieldFocused : menuFocused }

    private func focus() {
        guard enabled else { return }
        if commands == nil { fieldFocused = true } else { menuFocused = true }
    }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(focused ? Color.veilAccent : .secondary)
            if let commands {
                MenuSearchEditor(prompt: prompt, text: $text, focused: $menuFocused, commands: commands)
                    .onAppear { focus() }
            } else {
                TextField(prompt, text: $text, prompt: Text(prompt).foregroundColor(.veilPlaceholder))
                    .textFieldStyle(.plain).focused($fieldFocused)
            }
            if !text.isEmpty {
                Button { text = ""; focus() } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 24, height: 24).contentShape(Rectangle())
                }.buttonStyle(RowButtonStyle(cornerRadius: 6)).foregroundStyle(.secondary).accessibilityLabel(L("input.clear"))
            }
        }.font(.system(size: 13)).padding(.horizontal, 12).frame(height: 40)
            .contentShape(Rectangle()).onTapGesture { focus() }
            .modifier(InputSurface(focused: focused, search: true))
    }
}

/// Keep the selected value on its original binding, including when a form
/// is locked or switching languages. Arrow keys move within this group only.
struct WalletSegments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var probe: ((Value) -> String)?
    @FocusState private var focus: Value?
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button {
                    if !selected { selection = option.value }
                } label: {
                    Text(option.title).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selected ? Color.veilAccent : Color.primary.opacity(0.78))
                        .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.9)
                        .padding(.horizontal, 4).frame(maxWidth: .infinity, minHeight: 32)
                }.buttonStyle(RowButtonStyle(selected: selected, cornerRadius: 7))
                    .focused($focus, equals: option.value)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help(option.title)
                    .optionalInteractionFrame(probe?(option.value))
            }
        }.padding(4)
            .background(Color.veilControl, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.veilControlBorder).allowsHitTesting(false))
            .accessibilityElement(children: .contain).accessibilityLabel(title)
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
                guard enabled, let focus, let index = options.firstIndex(where: { $0.value == focus }) else { return .ignored }
                let target = index + (key.key == .leftArrow ? -1 : 1)
                guard options.indices.contains(target) else { return .handled }
                self.focus = options[target].value
                selection = options[target].value
                return .handled
            }
    }
}

struct WalletChoice: Identifiable {
    let id: String
    let title: String
    var detail = ""
    var keywords = ""
    var asset: Token?

    static func assets(_ chain: Chain, tokens: [Token]) -> [Self] {
        [.init(id: "native", title: chain.symbol, detail: chain.name, keywords: L("message.native_asset"))] +
        tokens.map { token in
            Self(id: token.id, title: token.symbol, detail: token.contract,
                 keywords: TokenCatalog.preset(for: token)?.name ?? "", asset: token)
        }
    }
    func matches(_ term: String) -> Bool {
        term.isEmpty || title.localizedCaseInsensitiveContains(term)
            || detail.localizedCaseInsensitiveContains(term) || keywords.localizedCaseInsensitiveContains(term)
    }
}

struct WalletChoiceField: View {
    let title: String
    @Binding var selection: String
    let options: [WalletChoice]
    var assetChain: Chain?
    var showTitle = true
    var toolbar = false
    @Environment(\.isEnabled) private var enabled
    @ViewState private var showing = false
    private var chosen: WalletChoice? { options.first { $0.id == selection } }
    var body: some View {
        HStack(spacing: 10) {
            if showTitle { Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary) }
            Button { showing.toggle() } label: {
                HStack(spacing: 9) {
                    if let chain = assetChain, let chosen {
                        AssetLogo(chain: chain, token: chosen.asset, size: 27, nativeAsset: true, showNetworkBadge: false)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chosen?.title ?? title).font(.system(size: toolbar ? 17 : 13, weight: toolbar ? .semibold : .medium)).lineLimit(1).truncationMode(.middle)
                        if let chosen, !chosen.detail.isEmpty {
                            Text(chosen.detail).font(.system(size: 10, design: .monospaced))
                                .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        }
                    }
                    if !toolbar { Spacer(minLength: 0) }
                    Image(systemName: showing ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(showing ? Color.veilAccent : .secondary)
                }.padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: assetChain == nil ? 40 : 48)
                    .contentShape(Rectangle())
            }.buttonStyle(ChoiceFieldStyle(expanded: showing, toolbar: toolbar))
                .accessibilityLabel(title).accessibilityValue(chosen?.title ?? "")
                .help(chosen.map { $0.detail.isEmpty ? $0.title : $0.detail } ?? title)
                .disabled(options.isEmpty)
                .popover(isPresented: $showing, arrowEdge: .bottom) {
                    WalletChoiceList(title: title, selection: selection, options: options, assetChain: assetChain) { id in
                        showing = false
                        guard enabled, let id, options.contains(where: { $0.id == id }), id != selection else { return }
                        selection = id
                    }.preferredColorScheme(.dark)
                }
                .onChange(of: enabled) { _, value in if !value { showing = false } }
                .onChange(of: options.map(\.id)) { _, _ in showing = false }
        }
    }
}

// Map each option by stable identity, including explicit nil choices. A
// disappearing option must never select a different value by position.
extension WalletChoiceField {
    init<Value: Equatable>(title: String, value: Binding<Value>,
                           choices: [(value: Value, id: String, title: String)], showTitle: Bool = true) {
        self.init(title: title, selection: Binding(
            get: { choices.first { $0.value == value.wrappedValue }?.id ?? "" },
            set: { id in
                if let choice = choices.first(where: { $0.id == id }) { value.wrappedValue = choice.value }
            }
        ), options: choices.map { WalletChoice(id: $0.id, title: $0.title) }, showTitle: showTitle)
    }
}

struct WalletChoiceList: View {
    let title: String
    let selection: String
    let options: [WalletChoice]
    let assetChain: Chain?
    let finish: (String?) -> Void
    @ViewState private var search = ""
    @ViewState private var cursor: String?
    @FocusState private var listFocused: Bool
    @FocusState private var focusedOption: String?
    private var searchable: Bool { assetChain != nil || options.count > 5 || options.contains { !$0.keywords.isEmpty } }

    var body: some View {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = options.filter { $0.matches(term) }
        let current = rows.first { $0.id == cursor }?.id
        let active = focusedOption ?? current ?? (term.isEmpty && rows.contains { $0.id == selection } ? selection : rows.first?.id)
        let outlined = focusedOption ?? current ?? (term.isEmpty ? nil : rows.first?.id)
        let move: (Int) -> Void = { step in
            guard !rows.isEmpty else { return }
            let index = rows.firstIndex { $0.id == active } ?? 0
            let next = rows[min(rows.count - 1, max(0, index + step))].id
            if focusedOption != nil { focusedOption = next }
            cursor = next
        }
        VStack(alignment: .leading, spacing: 10) {
            if searchable {
                WalletSearch(prompt: assetChain == nil ? L("input.filter", title) : L("message.search_tokens_or_contracts"),
                             text: $search, commands: SearchCommands(move: move, submit: {
                                if let active, rows.contains(where: { $0.id == active }) { finish(active) }
                             }, cancel: { finish(nil) }))
                    .interactionFrame("choice.search")
            } else { Text(title).font(.caption).foregroundStyle(.secondary) }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        if rows.isEmpty { Text(L("input.no_results")).foregroundStyle(.secondary).padding(16) }
                        ForEach(rows) { option in
                            Button { finish(option.id) } label: {
                                HStack(spacing: 10) {
                                    if let chain = assetChain {
                                        AssetLogo(chain: chain, token: option.asset, size: 28, nativeAsset: true, showNetworkBadge: false)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(option.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                            .foregroundStyle(selection == option.id ? Color.veilAccent : .primary)
                                        if !option.detail.isEmpty {
                                            Text(option.detail).lineLimit(1).truncationMode(.middle)
                                                .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer(minLength: 2)
                                    if selection == option.id { Image(systemName: "checkmark").foregroundStyle(Color.veilAccent) }
                                }.padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: assetChain == nil ? 38 : 50)
                                    .contentShape(Rectangle())
                            }.buttonStyle(ChoiceOptionStyle(selected: selection == option.id, cursor: outlined == option.id))
                                .focused($focusedOption, equals: option.id)
                                .help(option.detail.isEmpty ? option.title : option.detail)
                                .accessibilityAddTraits(selection == option.id ? .isSelected : [])
                                .optionalInteractionFrame(assetChain == nil ? nil : "choice." + option.id)
                                .id(option.id)
                        }
                    }
                }.frame(height: min(300, CGFloat(options.count) * (assetChain == nil ? 42 : 54)))
                    .interactionFrame("choice.rows")
                    .onAppear { if !selection.isEmpty { proxy.scrollTo(selection, anchor: .center) } }
                    // Move the row and its highlight together when filtering changes its position.
                    .onChange(of: term) { _, _ in
                        cursor = nil
                        if term.isEmpty { proxy.scrollTo(selection, anchor: .center) }
                        else if let id = rows.first?.id { proxy.scrollTo(id, anchor: .top) }
                    }
                    .onChange(of: cursor) { _, id in if let id { proxy.scrollTo(id) } }
            }
        }.padding(12).frame(width: 356).background(Color.veilPanel)
            .focusable(!searchable).focused($listFocused)
            .focusEffectDisabled()
            .onAppear { if !searchable { listFocused = true } }
            .onKeyPress(.return) {
                guard listFocused, let active, rows.contains(where: { $0.id == active }) else { return .ignored }
                finish(active)
                return .handled
            }
            .onExitCommand { finish(nil) }
            .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                guard !rows.isEmpty else { return .ignored }
                move(key.key == .upArrow ? -1 : 1)
                return .handled
            }
    }
}
