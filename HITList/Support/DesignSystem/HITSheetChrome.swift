import SwiftUI
import HITListCore

/// The frame every editor sheet uses: a header with Cancel (ghost, left), the title (semibold 17,
/// centered) and the primary action (right), a hairline, then the content scrolling on `Theme.surface`
/// with 16 pt insets. ⎋ cancels, ⌘↩ runs the primary action (when enabled).
///
///     HITSheetChrome("New Project", primaryTitle: "Save", isPrimaryEnabled: !name.isEmpty, onPrimary: save) {
///         HITSection("Name") { HITField("Name", text: $name, autofocus: true) }
///         HITSection("Color") { HITColorDots(selection: $colorHex, preview: .group(name)) }
///     }
///
/// Cancel calls `onCancel`, or dismisses the sheet when that is nil; `cancelTitle: nil` leaves Cancel
/// out (a sheet with only Done). Present it with `.slateSheet()` as usual; it needs no `NavigationStack`.
struct HITSheetChrome<Content: View>: View {
    let title: String
    var primaryTitle = "Save"
    var isPrimaryEnabled = true
    var cancelTitle: String? = "Cancel"
    var onCancel: (() -> Void)?
    var background: Color = Theme.surface
    let onPrimary: () -> Void
    @ViewBuilder var content: Content

    init(_ title: String, primaryTitle: String = "Save", isPrimaryEnabled: Bool = true, cancelTitle: String? = "Cancel",
         onCancel: (() -> Void)? = nil, background: Color = Theme.surface, onPrimary: @escaping () -> Void,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.primaryTitle = primaryTitle
        self.isPrimaryEnabled = isPrimaryEnabled
        self.cancelTitle = cancelTitle
        self.onCancel = onCancel
        self.background = background
        self.onPrimary = onPrimary
        self.content = content()
    }

    @Environment(\.dismiss) private var dismiss
    @HITEffectsSetting private var effects

    var body: some View {
        if #available(iOS 26, macOS 26, *), effects.allowsGlass {
            glassBody
        } else {
            slateBody
        }
    }

    /// Build 5's sheet, unchanged: header, hairline, then the scrolling content. Used before iOS 26 /
    /// macOS 26 and under Reduce Effects or Reduce Transparency.
    private var slateBody: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.separator).frame(height: 1)
            scroll
        }
        .background(background)
        .foregroundStyle(HITColor.text)
    }

    /// iOS 26 / macOS 26 with effects allowed: the content scrolls under a Liquid Glass header bar, with
    /// the soft scroll-edge effect beneath it.
    @available(iOS 26, macOS 26, *)
    private var glassBody: some View {
        scroll
            .scrollEdgeEffectStyle(.soft, for: .top)
            .safeAreaBar(edge: .top, spacing: 0) {
                header.hitGlass(in: Rectangle(), fallback: background)
            }
            .background(background)
            .foregroundStyle(HITColor.text)
    }

    private var scroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HITSpacing.xl) { content }
                .padding(HITSpacing.l)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var header: some View {
        ZStack {
            Text(title)
                .font(HITType.title)
                .lineLimit(1)
                .padding(.horizontal, 96)
                .accessibilityAddTraits(.isHeader)
            HStack {
                if let cancelTitle {
                    Button(cancelTitle) { if let onCancel { onCancel() } else { dismiss() } }
                        .buttonStyle(.hitGhost)
                        .keyboardShortcut(.cancelAction)
                }
                Spacer()
                Button(primaryTitle, action: onPrimary)
                    .buttonStyle(.hitPrimary)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!isPrimaryEnabled)
            }
        }
        // The ghost Cancel carries its own 16 pt padding; this lines its text up with the content.
        .padding(.leading, HITSpacing.xs)
        .padding(.trailing, HITSpacing.l)
        .padding(.vertical, HITSpacing.m)
    }
}

/// One header for a section of rows (brief 99; SUPERVISOR §7, "one section-header style"): Browse's "Groups +" and
/// every `HITGroup`'s ("Appearance", "Library") were two styles (regular 17 pt 16 in from the card; small semibold on
/// its edge). Now both are the task lists' header type (`HITType.listSectionHeader`, Inter 16 semibold on iPhone, 14
/// bold on the Mac) in gray, on the rows' leading edge (`inset`: a row's padding in from the card; 0 where the list
/// puts the header there itself, as Browse's does), with an optional "+" after the title.
struct HITSectionHeader: View {
    let title: String
    var inset: CGFloat = HITSpacing.l
    var add: (() -> Void)?
    /// The "+"'s words: "Add Group".
    var addLabel: String?

    init(_ title: String, inset: CGFloat = HITSpacing.l, addLabel: String? = nil, add: (() -> Void)? = nil) {
        self.title = title
        self.inset = inset
        self.addLabel = addLabel
        self.add = add
    }

    /// The header's line: at least the old header's 20 pt, which a 16 pt Inter line fits (Settings' first screen keeps
    /// its height).
    static let minHeight: CGFloat = 20

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(HITType.listSectionHeader)
                .foregroundStyle(Theme.secondaryText)
                .textCase(nil)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            if let add {
                Button(action: add) { Image(systemName: "plus") }
                    .buttonStyle(HITIconButtonStyle(font: .system(size: 13, weight: .semibold), alignment: .leading))
                    .help(addLabel ?? "Add")
                    .accessibilityLabel(addLabel ?? "Add")
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: Self.minHeight)
        .padding(.leading, inset)
    }
}


/// A titled block inside a sheet or settings page: small gray header (with an optional trailing
/// accessory such as a help button), the content, and an optional footer note.
///
///     HITSection("Query", footer: "Completed tasks are hidden unless the query says so.") {
///         HITField("today | overdue", text: $query)
///     } accessory: {
///         Button("Syntax help") { … }.buttonStyle(HITButtonStyle(.ghost, size: .small))
///     }
struct HITSection<Content: View, Accessory: View>: View {
    let title: String?
    var footer: String?
    @ViewBuilder var content: Content
    @ViewBuilder var accessory: Accessory

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content,
         @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.footer = footer
        self.content = content()
        self.accessory = accessory()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HITSpacing.s) {
            if title != nil || Accessory.self != EmptyView.self {
                HStack(alignment: .center, spacing: HITSpacing.s) {
                    if let title {
                        Text(title)
                            .font(HITType.sectionHeader)
                            .foregroundStyle(Theme.secondaryText)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Spacer(minLength: 0)
                    accessory
                }
                .frame(minHeight: 20)
            }
            content
            if let footer {
                Text(footer)
                    .font(HITType.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension HITSection where Accessory == EmptyView {
    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, footer: footer, content: content, accessory: { EmptyView() })
    }
}

/// A row of color dots for picking a Group's, a label's or a filter's color (`Color.palette`), and after the last one a wheel
/// that opens under them for any other (`HITColorWheel`, brief 245). The selected dot gets a white ring and a check; each has
/// its color's name for VoiceOver. A color that is none of the dots' is the wheel's, and shows in its middle.
///
///     HITColorDots(selection: $colorHex, preview: .group(name))
struct HITColorDots: View {
    @Binding var selection: String
    var palette: [(name: String, hex: String)] = HITColorDots.defaultPalette
    /// What the wheel shows in the color being picked.
    var preview: HITColorPreview = .group("")
    /// Told when the wheel opens and closes: a sheet makes room for it.
    var onWheel: (Bool) -> Void = { _ in }

    @State private var showsWheel = false

    /// Eight of `Color.palette` so a row fits an iPhone: teal (close to green) and brown are left out.
    static let defaultPalette = Color.palette.filter { $0.name != "Teal" && $0.name != "Brown" }

    /// Whether a color is one of the dots; if not, it is the wheel's.
    static func isDot(_ hex: String, palette: [(name: String, hex: String)]) -> Bool {
        palette.contains { $0.hex.caseInsensitiveCompare(hex) == .orderedSame }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let wheelName = "Color wheel"

    var body: some View {
        VStack(alignment: .leading, spacing: HITSpacing.l) {
            HStack(spacing: 0) {
                ForEach(palette, id: \.hex) { entry in
                    dot(entry)
                    // 12 pt apart where there is room; on the narrowest iPhones the nine dots move together.
                    Spacer(minLength: HITSpacing.xs).frame(maxWidth: HITSpacing.m)
                }
                wheelDot
            }
            if showsWheel {
                HITColorWheel(selection: $selection, preview: preview)
                    .transition(.opacity)
            }
        }
        .animation(HITMotion.standard(reduceMotion: reduceMotion), value: Self.isDot(selection, palette: palette) ? selection : nil)
    }

    private func dot(_ entry: (name: String, hex: String)) -> some View {
        let selected = entry.hex.caseInsensitiveCompare(selection) == .orderedSame
        return Button { selection = entry.hex } label: {
            Circle()
                .fill(Color(hex: entry.hex))
                .frame(width: Self.dotSize, height: Self.dotSize)
                .overlay { if selected { check } }
                .modifier(HITColorDotRing(color: selected ? HITColor.text : .clear))
        }
        .buttonStyle(HITChipDotPressStyle())
        .help(entry.name)
        .accessibilityLabel(entry.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var wheelDot: some View {
        let isCustom = !Self.isDot(selection, palette: palette)
        return Button(action: toggleWheel) {
            Circle()
                .fill(AngularGradient(colors: Self.hues, center: .center))
                .frame(width: Self.dotSize, height: Self.dotSize)
                .overlay {
                    Circle()
                        .fill(isCustom ? Color(hex: selection) : Theme.surface)
                        .frame(width: 14, height: 14)
                        .overlay { if isCustom { check.scaleEffect(0.8) } }
                }
                .modifier(HITColorDotRing(color: isCustom ? HITColor.text : showsWheel ? Theme.secondaryText : .clear))
        }
        .buttonStyle(HITChipDotPressStyle())
        .help(Self.wheelName)
        .accessibilityLabel(Self.wheelName)
        .accessibilityValue(isCustom ? selection : "")
        .accessibilityHint(showsWheel ? "Closes the wheel" : "Opens a wheel of every color below")
        .accessibilityAddTraits(isCustom ? .isSelected : [])
        .accessibilityIdentifier("colorWheelDot")
    }

    private var check: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .heavy))
            .foregroundStyle((HexColor(selection)?.luminance ?? 1) < HexColor.leastLuminance ? HITColor.text : HITColor.onAccent)
    }

    private func toggleWheel() {
        withAnimation(HITMotion.standard(reduceMotion: reduceMotion)) { showsWheel.toggle() }
        onWheel(showsWheel)
    }

    private static let dotSize: CGFloat = 24
    private static let hues = (0...6).map { step in
        let color = HueColor(hue: Double(step) / 6, saturation: 0.85, brightness: 0.96).color
        return Color(red: color.red, green: color.green, blue: color.blue)
    }
}

/// The ring around a color's dot, and all of it to press.
private struct HITColorDotRing: ViewModifier {
    let color: Color

    func body(content: Content) -> some View {
        content
            .padding(3)
            .overlay(Circle().strokeBorder(color, lineWidth: 1.5))
            .contentShape(Circle())
    }
}

private struct HITChipDotPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.9 : 1)
    }
}
