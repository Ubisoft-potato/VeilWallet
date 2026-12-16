import WalletCore
import SwiftUI

extension Color {
    static let veilBackground = Color(white: 0.128)
    static let veilSidebar = Color(white: 0.09)
    static let veilPanel = Color(white: 0.16)
    static let veilBorder = Color(white: 0.226)
    static let veilAccent = Color(white: 0.96)
    static let veilGreen = Color(red: 0.38, green: 0.84, blue: 0.65)
    static let veilControl = Color(white: 0.184)
    static let veilPlaceholder = Color.white.opacity(0.55)
    static let veilControlBorder = Color(white: 0.28)
    static let veilHover = Color(white: 0.215)
    static let veilPressed = Color(white: 0.276)
    static let veilSelection = Color(white: 0.235)
    static let veilSelectionHover = Color(white: 0.26)
    static let veilSelectionBorder = Color(white: 0.32)
    static let veilHoverBorder = Color(white: 0.385)
    static let veilFocus = Color(white: 0.76)
}

struct Panel<Content: View>: View {
    var padding: CGFloat = 24
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.veilPanel, in: RoundedRectangle(cornerRadius: 18))
    }
}
struct Pill: View {
    let text: String
    var color: Color = .veilAccent
    var body: some View {
        Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(color)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(color.opacity(0.09), in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.17)))
    }
}
extension View {
    func walletControls() -> some View {
        buttonStyle(SecondaryButton())
            .toggleStyle(WalletToggleStyle())
            .disclosureGroupStyle(WalletDisclosureStyle())
            .controlSize(.large)
            .tint(.veilAccent)
    }
}

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var bodyColor: Color = .veilAccent
    func makeBody(configuration: Configuration) -> some View {
        ButtonSurface(kind: .primary, pressed: configuration.isPressed, cornerRadius: 22, primaryColor: bodyColor) {
            configuration.label.font(.system(size: 13, weight: .semibold))
                .foregroundStyle(enabled ? Color.veilBackground : Color.white.opacity(0.62)).padding(.horizontal, 20).padding(.vertical, 12).frame(minHeight: 44)
        }
    }
}

/// Apply the hit shape after the label's padding and frame, so the full visible
/// row (including whitespace) participates in pointer and keyboard activation.
struct RowButtonStyle: ButtonStyle {
    var selected = false
    var filled = false
    var cornerRadius: CGFloat = 12
    func makeBody(configuration: Configuration) -> some View {
        ButtonSurface(kind: .row, pressed: configuration.isPressed, selected: selected, filled: filled, cornerRadius: cornerRadius) { configuration.label }
    }
}

/// Opening a menu accents its outline without tinting the whole field.
struct ChoiceFieldStyle: ButtonStyle {
    let expanded: Bool
    var toolbar = false

    func makeBody(configuration: Configuration) -> some View {
        ButtonSurface(kind: toolbar ? .row : .field, pressed: configuration.isPressed, selected: expanded, filled: !toolbar, cornerRadius: 13) {
            configuration.label
        }
    }
}

/// The list can own keyboard focus. Only the cursor or an explicitly focused
/// option should draw a ring, independently of the checked value.
struct ChoiceOptionStyle: ButtonStyle {
    let selected: Bool
    let cursor: Bool

    func makeBody(configuration: Configuration) -> some View {
        ButtonSurface(kind: .option, pressed: configuration.isPressed, selected: selected,
                      cornerRadius: 8) {
            configuration.label
        }
        .overlay {
            if cursor {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.veilAccent.opacity(0.75), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct WalletToggleStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(configuration.isOn ? Color.veilAccent : .veilControl)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(configuration.isOn ? Color.veilAccent : .secondary))
                    .overlay {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.veilBackground).opacity(configuration.isOn ? 1 : 0)
                    }
                    .frame(width: 18, height: 18)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isOn)
                configuration.label.font(.system(size: 13)).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 6).padding(.vertical, 6).frame(minHeight: 36)
        }.buttonStyle(RowButtonStyle(cornerRadius: 8))
            .accessibilityRepresentation { Toggle(configuration).toggleStyle(.checkbox) }
    }
}

struct SecondaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ButtonSurface(kind: .secondary, pressed: configuration.isPressed, cornerRadius: 20) {
            configuration.label.font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 40)
        }
    }
}

private enum ButtonSurfaceKind { case row, field, option, secondary, primary }

/// Hover state belongs to this persistent View, rather than the ButtonStyle
/// value that SwiftUI recreates when its configuration or parent changes.
private struct ButtonSurface<Content: View>: View {
    let kind: ButtonSurfaceKind
    let pressed: Bool
    var selected = false
    var filled = false
    var cornerRadius: CGFloat = 12
    var primaryColor: Color = .veilAccent
    @ViewBuilder var content: Content
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovered = false
    private var highlighted: Bool { hovered && isEnabled }
    private var showsFocus: Bool { isFocused && kind != .option && kind != .field }
    private var hoverAnimation: Animation? { reduceMotion ? nil : .easeInOut(duration: hovered ? 0.12 : 0.16) }
    var body: some View {
        content
            .background {
                Group {
                    if kind == .primary || kind == .secondary {
                        Capsule().fill(borderColor)
                            .overlay(Capsule().fill(fillColor).padding(showsFocus ? 2 : (kind == .primary ? 0 : 1)))
                            .overlay(Capsule().fill(Color.black.opacity(kind == .primary && isEnabled ? (pressed ? 0.18 : (highlighted ? 0.06 : 0)) : 0)))
                    } else {
                        RoundedRectangle(cornerRadius: cornerRadius).fill(fillColor)
                    }
                }
                    .animation(hoverAnimation, value: hovered)
                    .animation(reduceMotion || kind == .option ? nil : .easeInOut(duration: 0.18), value: selected)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: pressed)
                    .allowsHitTesting(false)
            }
            .overlay {
                Group {
                    if kind != .primary && kind != .secondary {
                        RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(borderColor, lineWidth: showsFocus ? 2 : 1)
                    }
                }
                    .animation(hoverAnimation, value: hovered)
                    .animation(reduceMotion || kind == .option ? nil : .easeInOut(duration: 0.18), value: selected)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .opacity(isEnabled || kind == .primary ? 1 : 0.58)
            .onContinuousHover { phase in
                switch phase {
                case .active: setHovered(true)
                case .ended: setHovered(false)
                }
            }
            .observeHoverProbe(setHovered)
    }
    private func setHovered(_ inside: Bool) { if inside != hovered { hovered = inside } }
    private var fillColor: Color {
        if kind == .primary { return isEnabled ? primaryColor : .veilSelection }
        if pressed && isEnabled { return .veilPressed }
        if kind == .field && selected { return .veilControl }
        if selected { return highlighted ? .veilSelectionHover : .veilSelection }
        if highlighted { return .veilHover }
        return kind == .secondary || filled ? .veilControl : .clear
    }
    private var borderColor: Color {
        if kind == .option { return .clear }
        if kind == .field && (selected || isFocused) { return .veilAccent.opacity(0.72) }
        if showsFocus { return .veilFocus }
        if kind == .primary || kind == .row { return .clear }
        if highlighted { return .veilHoverBorder }
        if selected { return .veilSelectionBorder }
        return kind == .secondary || filled ? .veilControlBorder : .clear
    }
}

/// Action groups wrap at the actual available width instead of compressing
/// their labels or pushing controls beyond the window's trailing edge.
struct ActionFlow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width + spacing }
        return arrangement(width: width, subviews: subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, rect) in zip(subviews, arrangement(width: bounds.width, subviews: subviews).frames) {
            subview.place(at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY), anchor: .topLeading, proposal: ProposedViewSize(rect.size))
        }
    }
    private func arrangement(width: CGFloat, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let width = max(0, width)
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, usedWidth: CGFloat = 0
        var frames: [CGRect] = []
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            usedWidth = max(usedWidth, x + size.width); x += size.width + spacing; rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: usedWidth, height: y + rowHeight), frames)
    }
}

struct IconButton: View {
    let symbol: String
    let title: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary).frame(width: 40, height: 40).contentShape(Rectangle())
        }.buttonStyle(RowButtonStyle(cornerRadius: 20))
            .accessibilityLabel(title).help(title)
    }
}

struct SidebarRow: View {
    let title: String
    let symbol: String
    let selected: Bool
    var collapsed = false
    var hint: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 16)).frame(width: 22)
                if !collapsed {
                    Text(title).font(.system(size: 14, weight: selected ? .medium : .regular)).lineLimit(1)
                    Spacer(minLength: 0)
                    if let hint { Text(hint).font(.system(size: 12)).foregroundStyle(.secondary) }
                }
            }.foregroundStyle(Color.primary.opacity(selected ? 1 : 0.89))
                .padding(.horizontal, collapsed ? 0 : 12)
                .frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(RowButtonStyle(selected: selected, cornerRadius: 12))
            .i18nLabel("sidebar." + symbol, title)
            .accessibilityLabel(title)
            .accessibilityValue(selected ? L("message.current_page") : "")
            .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// Keep DisclosureGroup's binding and semantic expansion state, while replacing
/// the platform's small triangle with one full-width native Button.
struct WalletDisclosureStyle: DisclosureGroupStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { configuration.isExpanded.toggle() }
            } label: {
                HStack(spacing: 12) {
                    configuration.label.font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                    Spacer(minLength: 12)
                    Text(configuration.isExpanded ? L("disclosure.collapse") : L("disclosure.expand")).font(.system(size: 11)).foregroundStyle(.secondary)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.veilAccent)
                        .rotationEffect(.degrees(configuration.isExpanded ? 180 : 0))
                }.padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(RowButtonStyle(selected: configuration.isExpanded, filled: true))
                .accessibilityValue(configuration.isExpanded ? L("message.expanded") : L("message.collapsed"))
                .accessibilityHint(L("message.click_the_whole_row_or_press_space_to_toggle_details"))
                .interactionFrame("disclosure.header")
            if configuration.isExpanded {
                configuration.content.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.veilBackground.opacity(0.38), in: RoundedRectangle(cornerRadius: 12))
    }
}
struct SectionTitle: View {
    let eyebrow: String
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 26, weight: .semibold)).tracking(-0.4)
                .accessibilityHint(eyebrow)
            Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary).lineSpacing(4)
        }
    }
}
struct FieldLabel<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            content
        }
    }
}
struct ErrorText: View {
    let text: String?
    var body: some View {
        if let text { Label(LS(text), systemImage: "exclamationmark.circle").font(.system(size: 12)).foregroundStyle(.orange).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
    }
}

// Disambiguate the property wrapper from the macOS 27 SDK State macro.
typealias ViewState<Value> = SwiftUI.State<Value>

func walletDate(_ value: Date, date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
    value.formatted(Date.FormatStyle(date: date, time: time).locale(WalletLanguage.current.locale))
}
