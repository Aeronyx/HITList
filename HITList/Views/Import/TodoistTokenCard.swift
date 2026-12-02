import SwiftUI
import SwiftData
import HITListCore

/// Brief 187, item 15: the token's card. One line says where the token is, a secure field takes it, one button reads
/// the account. A failed read says why in one plain sentence; the token stays in the field to try again and goes when
/// the card closes. Custom controls only: the field is `HITField`'s box around a `SecureField`.
struct TodoistTokenCard: View {
    @Bindable var model: TodoistImportModel
    @Environment(\.modelContext) private var context
    @FocusState private var focused: Bool

    static let whereItIs = "Your token is in Todoist on the web → Settings → Integrations → Developer → Copy API token."
    /// Brief 188: the token also reads the completed tasks when the preview's switch asks, so it is held in memory until
    /// that read ends or the preview closes.
    static let footer = "HITList reads your Todoist account and writes nothing to it. The token stays in memory only until the preview closes, and is kept nowhere."

    var body: some View {
        HITGroup("Import with your Todoist token", footer: Self.footer) {
            SettingsMessage(text: Self.whereItIs)
            HStack(spacing: HITSpacing.s) {
                Image(systemName: "key")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(focused ? Theme.accent : Theme.secondaryText)
                    .accessibilityHidden(true)
                SecureField(text: $model.token) {
                    Text("API token").foregroundStyle(Theme.secondaryText)
                }
                .textFieldStyle(.plain)
                .foregroundStyle(HITColor.text)
                .focused($focused)
                // Not a password: a secure field's default content type made the Mac offer Passwords… under it, an
                // invitation to fill from or save into the Keychain. A one-time code is filled from nowhere and kept nowhere.
                .textContentType(.oneTimeCode)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(read)
                .disabled(model.phase == .connecting)
                .accessibilityIdentifier("todoist-token-field")
            }
            .modifier(HITFieldChrome(isFocused: focused, isInvalid: model.tokenError != nil))
            .hitRowPadding()
            if let error = model.tokenError {
                Text(error)
                    .font(HITType.caption)
                    .foregroundStyle(HITColor.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .hitRowPadding()
                    .accessibilityIdentifier("todoist-token-error")
            }
            HStack(spacing: HITSpacing.s) {
                if model.phase == .connecting {
                    ProgressView().controlSize(.small)
                    Text("Reading your Todoist account…")
                        .font(HITType.callout)
                        .foregroundStyle(Theme.secondaryText)
                        .accessibilityIdentifier("todoist-token-reading")
                    Spacer(minLength: 0)
                } else {
                    Button("Cancel") { model.closeToken() }
                        .buttonStyle(HITButtonStyle(.secondary))
                        .accessibilityIdentifier("todoist-token-cancel")
                    Spacer(minLength: 0)
                    Button("Read my Todoist", action: read)
                        .buttonStyle(.hitPrimary)
                        .disabled(model.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("todoist-token-read")
                }
            }
            .hitRowPadding()
        }
        .onDisappear {
            // Leaving the page forgets the token.
            if model.phase != .connecting { model.token = "" }
        }
    }

    private func read() {
        guard !model.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        focused = false
        Task { await model.connect(context: context) }
    }
}
