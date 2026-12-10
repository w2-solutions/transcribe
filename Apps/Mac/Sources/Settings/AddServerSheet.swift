import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// "Add a Model Server" (`model-providers.md` §8, from Add Model… → "Add a Server Address…"): an address of a model
/// server on this Mac that Transcribe doesn't look at by itself (another port). The source checks it
/// (`LocalServerAddressBook.addAddress`: `http`, this Mac's loopback only) and keeps it in this Mac's settings, never
/// synced; its models are then added to the bottom of the list by themselves. An address that is not on this Mac is
/// refused, with the line under the field.
struct AddServerSheet: View {
    @Environment(AppEnvironment.self) private var env
    let onClose: () -> Void

    @State private var address = ""
    @State private var refused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(SummaryCopy.addServerTitle)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 4) {
                TextField(SummaryCopy.serverAddressField, text: $address,
                          prompt: Text(verbatim: SummaryCopy.serverAddressPrompt))
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .onSubmit(add)
                    .onChange(of: address) { refused = false }
                    .accessibilityLabel(SummaryCopy.serverAddressField)
                    .accessibilityIdentifier(AX.Summaries.serverAddressField)
                if refused {
                    Text(SummaryCopy.serverAddressError)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colour.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(AX.Summaries.serverAddressError)
                }
            }
            HStack {
                Spacer()
                Button(SummaryCopy.cancel, action: onClose)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(AX.Summaries.addServerCancel)
                Button(SummaryCopy.add, action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier(AX.Summaries.addServerConfirm)
            }
        }
        .padding(20)
        .frame(width: 420)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Summaries.addServerSheet)
    }

    private func add() {
        guard let book = env.providers?.local as? any LocalServerAddressBook else {
            refused = true
            return
        }
        do {
            try book.addAddress(address.trimmingCharacters(in: .whitespacesAndNewlines))
            onClose()
        } catch {
            refused = true
        }
    }
}
