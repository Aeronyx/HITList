import SwiftUI
import HITListCore

/// How a Group, a label or a filter looks where it is listed, for the wheel to show in the color being picked.
struct HITColorPreview: Equatable {
    let symbol: String
    let name: String
    /// What a task's row writes in the color itself: a label's "@errands". A Group's and a filter's name stays as it is.
    var tag: String?

    static func group(_ name: String) -> Self { Self(symbol: "circle.fill", name: name.isEmpty ? "New Group" : name) }
    static func label(_ name: String) -> Self {
        Self(symbol: "tag.fill", name: name.isEmpty ? "New Label" : name, tag: "@" + (name.isEmpty ? "label" : name))
    }
    static func filter(_ name: String) -> Self {
        Self(symbol: "line.3.horizontal.decrease.circle.fill", name: name.isEmpty ? "New Filter" : name)
    }
}

/// The color wheel (brief 245, George: "provide a color wheel for Group colors"), which `HITColorDots` opens under its dots:
/// a disc of every hue (around it) and saturation (from its middle to its edge), a slider for the brightness, the color as a hex
/// value to type or paste, and the Group, label or filter as it will look in a list. Every change is in `selection` at once.
///
/// Drawn by us on both platforms, not the system's panel: on a Mac and an iPad disc and controls stand side by side, on an
/// iPhone the controls lie under a disc large enough for a thumb. With the keyboard the arrows move the disc's hue (← →) and
/// saturation (↑ ↓) and the slider's brightness, five times as far with Shift. For VoiceOver the disc is two adjustable
/// values, Hue and Saturation, and the slider a third.
struct HITColorWheel: View {
    @Binding var selection: String
    let preview: HITColorPreview

    /// Where the wheel stands. Its own, since a hex value can't say which hue a gray came from.
    @State private var color: HueColor
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    #endif

    init(selection: Binding<String>, preview: HITColorPreview) {
        _selection = selection
        self.preview = preview
        _color = State(initialValue: Self.standing(at: selection.wrappedValue))
    }

    static let note = "In lists, a very dark color is drawn lighter so you can read it."

    #if os(macOS)
    static let discSize: CGFloat = 172
    #else
    static let discSize: CGFloat = 232
    #endif

    private var isWide: Bool {
        #if os(macOS)
        true
        #else
        widthClass == .regular
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: HITSpacing.m) {
            if isWide {
                HStack(alignment: .center, spacing: HITSpacing.xl) {
                    HueDisc(color: $color, size: Self.discSize)
                    VStack(alignment: .leading, spacing: HITSpacing.l) {
                        ColorPreviewRow(preview: preview, color: color.color)
                        BrightnessSlider(color: $color)
                        HexField(color: $color)
                    }
                }
            } else {
                HueDisc(color: $color, size: Self.discSize)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, HITSpacing.xs)
                BrightnessSlider(color: $color)
                    .padding(.bottom, HITSpacing.xs)
                HStack(spacing: HITSpacing.m) {
                    ColorPreviewRow(preview: preview, color: color.color)
                    HexField(color: $color)
                }
            }
            Text(Self.note)
                .font(HITType.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: color) { _, now in
            if now.color.hex.caseInsensitiveCompare(selection) != .orderedSame { selection = now.color.hex }
        }
        .onChange(of: selection) { _, now in
            // A dot was tapped, or the editor's own color changed: the wheel goes there.
            guard let picked = HexColor(now), picked.hex != color.color.hex else { return }
            color = HueColor(picked, before: color)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("colorWheel")
    }

    private static func standing(at hex: String) -> HueColor {
        HueColor(HexColor(hex) ?? HexColor(red: 0.5, green: 0.5, blue: 0.5))
    }

    /// Around the middle everything is gray: a finger can't find the very center.
    static let grayWithin = 0.06
    /// A hue picked while the color is this dark or darker would change nothing one can see: it is given light first.
    static let tooDarkToPick = 0.3

    /// The color under a point of a disc `size` across; past its edge, the one at the edge.
    static func picked(at point: CGPoint, on size: CGFloat, from before: HueColor) -> HueColor {
        let x = Double(point.x / size) * 2 - 1, y = Double(point.y / size) * 2 - 1
        let out = min(1, (x * x + y * y).squareRoot())
        let isGray = out < grayWithin
        return HueColor(hue: isGray ? before.hue : atan2(y, x) / (2 * .pi), saturation: isGray ? 0 : out,
                        brightness: before.brightness <= tooDarkToPick ? 0.9 : before.brightness)
    }

    /// Where on it a color lies, from its middle.
    static func place(of color: HueColor, on size: CGFloat) -> CGSize {
        let turn = color.hue * 2 * .pi, out = color.saturation * Double(size) / 2
        return CGSize(width: cos(turn) * out, height: sin(turn) * out)
    }

    /// A press on the disc or the slider ends the typing of a hex value. On a Mac the arrows then move what was pressed; on an
    /// iPhone the keyboard goes, and a ring for keys nobody has would only be in the way.
    static func takeKeyboard(for pressed: FocusState<Bool>.Binding) {
        #if os(macOS)
        pressed.wrappedValue = true
        #else
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }

    /// Whether what is typed so far can still become a hex value: nothing but its digits, and not too many.
    static func mayBecomeAColor(_ text: String) -> Bool {
        let digits = text.hasPrefix("#") ? text.dropFirst() : text[...]
        return digits.count <= 6 && digits.allSatisfy { $0.isASCII && $0.isHexDigit }
    }
}

/// The disc and its knob. Touched or clicked anywhere, the knob goes there and follows.
private struct HueDisc: View {
    @Binding var color: HueColor
    let size: CGFloat

    @State private var isHeld = false
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let hues = (0...6).map { HueColor(hue: Double($0) / 6, saturation: 1, brightness: 1).shown }
    #if os(macOS)
    static let knob: CGFloat = 20
    #else
    static let knob: CGFloat = 30
    #endif
    /// The disc darkens with the brightness, but its hues can always be told apart.
    static let dimmest = 0.4

    private var radius: CGFloat { size / 2 }

    var body: some View {
        ZStack {
            Circle().fill(AngularGradient(colors: Self.hues, center: .center))
            Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: radius))
            Circle().fill(.black.opacity(1 - max(color.brightness, Self.dimmest)))
            Circle().strokeBorder(.white.opacity(0.10), lineWidth: 1)
        }
        .overlay { knob }
        .overlay {
            Circle().inset(by: -5).stroke(Theme.accent, lineWidth: 2)
                .opacity(isFocused ? 1 : 0)
        }
        .frame(width: size, height: size)
        .contentShape(Circle().inset(by: -Self.knob / 2))
        // Before the sheet's own scrolling and closing, which would take the finger away.
        .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { pick(at: $0.location) }.onEnded { _ in isHeld = false })
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], phases: [.down, .repeat], action: move)
        .animation(HITMotion.quick(reduceMotion: reduceMotion), value: isHeld)
        .animation(HITMotion.quick(reduceMotion: reduceMotion), value: isFocused)
        // To VoiceOver the disc is two values to adjust, one in each half of it.
        .accessibilityHidden(true)
        .overlay {
            VStack(spacing: 0) {
                AdjustableValue(title: "Hue", value: "\(Int((color.hue * 360).rounded())) degrees, \(color.name)") { up in
                    color = color.moved(hue: up ? 1.0 / 36 : -1.0 / 36)
                }
                AdjustableValue(title: "Saturation", value: color.saturation.formatted(.percent.precision(.fractionLength(0)))) { up in
                    color = color.moved(saturation: up ? 0.05 : -0.05)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("colorWheelDisc")
    }

    private var knob: some View {
        Circle()
            .fill(color.shown)
            .strokeBorder(.white, lineWidth: isHeld ? 4 : 3)
            .compositingGroup() // one shadow around it, none from its ring into its color
            .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
            .frame(width: Self.knob, height: Self.knob)
            // Under a finger it grows until it can be seen around it.
            .scaleEffect(isHeld ? 1.35 : 1)
            .offset(HITColorWheel.place(of: color, on: size))
    }

    private func pick(at point: CGPoint) {
        if !isHeld {
            isHeld = true
            HITColorWheel.takeKeyboard(for: $isFocused)
        }
        color = HITColorWheel.picked(at: point, on: size, from: color)
    }

    private func move(_ press: KeyPress) -> KeyPress.Result {
        let far = press.modifiers.contains(.shift) ? 5.0 : 1
        switch press.key {
        case .leftArrow: color = color.moved(hue: -far / 180)
        case .rightArrow: color = color.moved(hue: far / 180)
        case .upArrow: color = color.moved(saturation: far * 0.02)
        case .downArrow: color = color.moved(saturation: -far * 0.02)
        default: return .ignored
        }
        return .handled
    }
}

/// Something VoiceOver reads and moves up and down, laid over what one sees and touches. It takes no touch itself.
private struct AdjustableValue: View {
    let title: String
    let value: String
    let move: (Bool) -> Void

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityValue(value)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: move(true)
                case .decrement: move(false)
                @unknown default: break
                }
            }
    }
}

/// From black to the hue at its brightest.
private struct BrightnessSlider: View {
    @Binding var color: HueColor

    @State private var isHeld = false
    @State private var width: CGFloat = 1
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    #if os(macOS)
    static let height: CGFloat = 20
    #else
    static let height: CGFloat = 30
    #endif

    /// The knob stays inside the track: its middle goes from half its size to the other end less that.
    private var way: CGFloat { max(1, width - Self.height) }

    var body: some View {
        let brightest = HueColor(hue: color.hue, saturation: color.saturation, brightness: 1)
        // Ends of a true half circle, as the knob's: the line around a continuous capsule has a stray upright at each end.
        Capsule(style: .circular)
            .fill(LinearGradient(colors: [.black, brightest.shown], startPoint: .leading, endPoint: .trailing))
            .overlay(Capsule(style: .circular).strokeBorder(.white.opacity(0.14), lineWidth: 1))
            .overlay(alignment: .leading) {
                Circle()
                    .fill(color.shown)
                    .strokeBorder(.white, lineWidth: isHeld ? 4 : 3)
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                    .frame(width: Self.height, height: Self.height)
                    .scaleEffect(isHeld ? 1.2 : 1)
                    .offset(x: way * color.brightness)
            }
            .overlay {
                Capsule(style: .circular).inset(by: -4).stroke(Theme.accent, lineWidth: 2)
                    .opacity(isFocused ? 1 : 0)
            }
            .frame(height: Self.height)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            // 44 pt for a thumb, the track where it was.
            .hitOutset(vertical: (44 - Self.height) / 2)
            .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { drag in
                if !isHeld {
                    isHeld = true
                    HITColorWheel.takeKeyboard(for: $isFocused)
                }
                set(Double((drag.location.x - Self.height / 2) / way))
            }.onEnded { _ in isHeld = false })
            .hitOutsetLayout(vertical: (44 - Self.height) / 2)
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow], phases: [.down, .repeat]) { press in
                let far = press.modifiers.contains(.shift) ? 0.1 : 0.02
                set(color.brightness + (press.key == .rightArrow || press.key == .upArrow ? far : -far))
                return .handled
            }
            .animation(HITMotion.quick(reduceMotion: reduceMotion), value: isHeld)
            .animation(HITMotion.quick(reduceMotion: reduceMotion), value: isFocused)
            .accessibilityHidden(true)
            .overlay {
                AdjustableValue(title: "Brightness", value: color.brightness.formatted(.percent.precision(.fractionLength(0)))) { up in
                    set(color.brightness + (up ? 0.05 : -0.05))
                }
            }
    }

    private func set(_ brightness: Double) {
        color = HueColor(hue: color.hue, saturation: color.saturation, brightness: brightness)
    }
}

/// "#5E81F4": typed or pasted, taken over as soon as it is a whole color, and set right when it was not one.
private struct HexField: View {
    @Binding var color: HueColor

    @State private var typed = ""
    @State private var marked: TextSelection?
    @FocusState private var isTyping: Bool
    /// The color as it was when something was typed that no color was made of yet (three digits wait for Return). Another one since then was
    /// picked on the wheel, and counts: the press that picks it is what ends the typing.
    @State private var colorAsTyped: HueColor?
    /// What of `typed` has been looked at: Return may come in the same moment as the last letter.
    @State private var seen = ""
    #if os(iOS)
    /// Seven digits and the field's own padding, wider with the text.
    @ScaledMetric(relativeTo: .callout) private var width: CGFloat = 124
    #endif

    var body: some View {
        TextField(text: $typed, selection: $marked) { Text("#5E81F4").foregroundStyle(Theme.secondaryText) }
            .textFieldStyle(.plain)
            .font(HITType.mono)
            .foregroundStyle(HITColor.text)
            .lineLimit(1)
            .focused($isTyping)
            .autocorrectionDisabled()
            #if os(iOS)
            .keyboardType(.asciiCapable)
            .textInputAutocapitalization(.characters)
            .submitLabel(.done)
            #endif
            .onSubmit(settle)
            .modifier(HITFieldChrome(isFocused: isTyping, isInvalid: isTyping && !HITColorWheel.mayBecomeAColor(typed)))
            #if os(macOS)
            .frame(maxWidth: .infinity)
            #else
            .frame(width: width)
            #endif
            .accessibilityLabel("Hex value")
            .accessibilityIdentifier("colorWheelHex")
            .onAppear(perform: show)
            // Also with the caret in it: left with an old value it would put that back when the caret goes. Only what is being typed
            // stays as it is written.
            .onChange(of: color) { _, now in if HexColor(typed)?.hex != now.color.hex { show() } }
            .onChange(of: typed) { _, now in if isTyping { read(now) } }
            .onChange(of: isTyping) { _, now in
                guard now else { return settle() }
                // All of it marked, so that what is typed or pasted takes its place; once the press that led here has set its caret.
                Task {
                    try? await Task.sleep(for: .milliseconds(80))
                    if isTyping { marked = TextSelection(range: typed.startIndex..<typed.endIndex) }
                }
            }
    }

    private func show() {
        typed = color.color.hex
        seen = typed
    }

    private func read(_ text: String) {
        guard text != seen else { return }
        seen = text
        if let last = text.lastIndex(of: "#"), last != text.startIndex {
            typed = String(text[last...]) // pasted behind what was there
            return read(typed)
        }
        // Three digits are a color as well, but may be the first half of six: those wait for Return.
        guard text.count >= 6, let picked = HexColor(text) else {
            colorAsTyped = color
            return
        }
        colorAsTyped = nil
        color = HueColor(picked, before: color)
    }

    private func settle() {
        read(typed)
        if color == colorAsTyped, let picked = HexColor(typed) { color = HueColor(picked, before: color) }
        colorAsTyped = nil
        show()
    }
}

/// The name as a list writes it, on a list's background, in the color as it is drawn there.
private struct ColorPreviewRow: View {
    let preview: HITColorPreview
    let color: HexColor

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HITRadius.field, style: .continuous)
        let drawn = Color(itemHex: color.hex)
        HStack(spacing: HITSpacing.s) {
            Image(systemName: preview.symbol)
                .imageScale(.small)
                .foregroundStyle(drawn)
            Text(preview.name)
                .foregroundStyle(HITColor.text)
                .lineLimit(1)
            if let tag = preview.tag {
                Spacer(minLength: HITSpacing.xs)
                Text(tag)
                    .font(HITType.taskMeta)
                    .foregroundStyle(drawn)
                    .lineLimit(1)
            }
        }
        .font(HITType.body)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, HITSpacing.m)
        .padding(.vertical, HITSpacing.s + 2)
        .background(shape.fill(Theme.background))
        .overlay(shape.strokeBorder(Theme.separator.opacity(0.6), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview: \(preview.name)")
    }
}

private extension HueColor {
    /// As picked, not lifted: on the wheel itself.
    var shown: Color {
        let color = color
        return Color(red: color.red, green: color.green, blue: color.blue)
    }
}
