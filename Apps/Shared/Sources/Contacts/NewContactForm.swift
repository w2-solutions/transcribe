import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// New Contact… (2026-12-19, Liam: share via a contact, "create someone and add their number, name, company easily";
/// `contact-sharing-new.md`): first and last name, company, mobile and email in one short form. Save writes the contact
/// to Apple Contacts (asking for access first when it was never asked) and hands it back, so the caller opens Invite
/// for it like a picked contact. Return saves when the form is ready; Esc and Cancel close it. The rules are
/// `NewContactDraft`'s.
struct NewContactForm: View {
    /// The contact as Contacts now holds it, after Save.
    let onCreated: (ContactCard) -> Void
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var draft = NewContactDraft()
    @State private var errorText: String?
    @State private var isSaving = false
    @State private var deniedShown = false
    /// Problems show only after a Save was tried, so the form doesn't scold while it is being filled in.
    @State private var triedSave = false
    @FocusState private var focused: Field?

    private enum Field: Hashable { case given, family, company, phone, email }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(NewContactCopy.givenName, text: $draft.givenName)
                        .focused($focused, equals: .given)
                        .inputCapitalization(.words)
                        .autocorrectionDisabled()
                        .textContentTypeCompat(.givenName)
                        .onSubmit { focused = .family }
                        .accessibilityIdentifier(AX.Contacts.NewContact.givenName)
                    TextField(NewContactCopy.familyName, text: $draft.familyName)
                        .focused($focused, equals: .family)
                        .inputCapitalization(.words)
                        .autocorrectionDisabled()
                        .textContentTypeCompat(.familyName)
                        .onSubmit { focused = .company }
                        .accessibilityIdentifier(AX.Contacts.NewContact.familyName)
                    TextField(NewContactCopy.organisation, text: $draft.organisation)
                        .focused($focused, equals: .company)
                        .inputCapitalization(.words)
                        .autocorrectionDisabled()
                        .textContentTypeCompat(.organizationName)
                        .onSubmit { focused = .phone }
                        .accessibilityIdentifier(AX.Contacts.NewContact.organisation)
                } header: {
                    Text(NewContactCopy.nameHeading)
                }
                Section {
                    TextField(NewContactCopy.phone, text: $draft.phone)
                        .focused($focused, equals: .phone)
                        .autocorrectionDisabled()
                        .textContentTypeCompat(.telephoneNumber)
                        #if os(iOS)
                        .keyboardType(.phonePad)
                        #endif
                        .onSubmit { focused = .email }
                        .accessibilityIdentifier(AX.Contacts.NewContact.phone)
                    TextField(NewContactCopy.email, text: $draft.email)
                        .focused($focused, equals: .email)
                        .autocorrectionDisabled()
                        .textContentTypeCompat(.emailAddress)
                        #if os(iOS)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        #endif
                        .onSubmit(save)
                        .accessibilityIdentifier(AX.Contacts.NewContact.email)
                } header: {
                    Text(NewContactCopy.reachHeading)
                } footer: {
                    Text(NewContactCopy.footer)
                }
                if let message = shownMessage {
                    Text(message)
                        .foregroundStyle(DS.Colour.destructive)
                        .accessibilityIdentifier(AX.Contacts.NewContact.error)
                        .staticTextOnMac()
                }
            }
            .formStyle(.grouped)
            .navigationTitle(NewContactCopy.title)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(NewContactCopy.cancel) { dismiss() }
                        .accessibilityIdentifier(AX.Contacts.NewContact.cancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(NewContactCopy.save, action: save)
                        .disabled(isSaving || (triedSave && !draft.canSave))
                        .accessibilityIdentifier(AX.Contacts.NewContact.save)
                }
            }
            .macSheetIdentifier(AX.Contacts.NewContact.sheet)
            .alert(ContactCopy.deniedTitle, isPresented: $deniedShown) {
                Button(ContactCopy.openSettings) { openURL(Platform.contactsSettingsURL) }
                Button(ContactCopy.notNow, role: .cancel) {}
            } message: {
                Text(ContactCopy.deniedMessage)
            }
        }
        .accessibilityIdentifier(AX.Contacts.NewContact.sheet)
        .sheetSizing(minWidth: 420, minHeight: 440)
        .interactiveDismissDisabled(isSaving)
        .onAppear { focused = .given }
    }

    private var shownMessage: String? {
        if let errorText { return errorText }
        guard triedSave, let problem = draft.problem else { return nil }
        return NewContactCopy.message(problem)
    }

    private func save() {
        triedSave = true
        errorText = nil
        guard draft.canSave, !isSaving, let book = env.contacts else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                let card = try await book.createContact(draft)
                dismiss()
                onCreated(card)
            } catch NewContactError.accessDenied {
                deniedShown = true
            } catch {
                errorText = NewContactCopy.savedFailed
            }
        }
    }
}

extension View {
    /// `textContentType` where the platform has it (iOS); nothing on the Mac.
    @ViewBuilder func textContentTypeCompat(_ type: NewContactFieldType) -> some View {
        #if os(iOS)
        switch type {
        case .givenName: textContentType(.givenName)
        case .familyName: textContentType(.familyName)
        case .organizationName: textContentType(.organizationName)
        case .telephoneNumber: textContentType(.telephoneNumber)
        case .emailAddress: textContentType(.emailAddress)
        }
        #else
        self
        #endif
    }
}

enum NewContactFieldType { case givenName, familyName, organizationName, telephoneNumber, emailAddress }
