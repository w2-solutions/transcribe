import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
#if os(iOS)
import Contacts
import ContactsUI
import UIKit
#else
import AppKit
#endif

// Picking a contact (release 2, tranche 4.1; `contact-sharing.md` "Release 2: Contacts", board SH-iPhone-Contacts). One
// modifier for every place that picks: the Name sheet's "From Contacts…", the person page's "Link a Contact…", and the
// share sheet's "Invite…" and "Add from Contacts…". What opens is decided by `ContactPickStep` (kit):
//
// - never asked: iOS asks for Contacts access first, then the pick goes on;
// - limited access: Transcribe's own list of the contacts already chosen for it that match, with "Choose More
//   Contacts…" (Apple's contact access picker), or Apple's contact access picker straight away when none match;
// - full access: Apple's contact picker (one contact);
// - denied: "Contacts access is off. You can turn it on in Settings." with Open Settings;
// - the fake (`FakeContacts`, UI tests): always Transcribe's own list, its search prefilled;
// - the Mac (V12, `contact-sync.md`): no limited access and no system picker (`SystemContacts.usesSystemPicker` is
//   false there), so never asked → macOS asks; allowed → Transcribe's own list as a sheet; denied → the alert, whose
//   Open Settings goes to Privacy & Security → Contacts.

/// A request to pick one contact, its search prefilled with `query` (a speaker's name from Invite…, else "").
struct ContactPickRequest: Identifiable, Equatable {
    let id = UUID()
    var query: String

    init(query: String = "") { self.query = query }
}

extension View {
    /// Picks a contact when `request` is set (it is set back to nil at once) and hands it to `onPick`, after any sheet
    /// the pick showed has gone. Nothing is called when the user cancels.
    func contactPicker(_ request: Binding<ContactPickRequest?>,
                       onPick: @escaping @MainActor (ContactCard) -> Void) -> some View {
        modifier(ContactPickerModifier(request: request, onPick: onPick))
    }
}

/// What Transcribe's own list shows.
private struct ContactListContent: Identifiable {
    let id = UUID()
    /// The search it starts with.
    var query: String
    /// "Choose More Contacts…" (limited access).
    var offersMore: Bool
    /// Only these (after Apple's access picker added several); nil for every contact Transcribe may read.
    var only: [ContactCard]?
}

private struct ContactPickerModifier: ViewModifier {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.openURL) private var openURL
    @Binding var request: ContactPickRequest?
    let onPick: @MainActor (ContactCard) -> Void

    @State private var list: ContactListContent?
    @State private var deniedShown = false
    @State private var accessPickerShown = false
    @State private var accessQuery = ""
    /// The contacts Transcribe could read before Apple's access picker opened, to tell the ones it added.
    @State private var readableBefore: Set<String> = []

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, new in
                guard let new else { return }
                request = nil
                start(query: new.query)
            }
            .sheet(item: $list) { shown in
                ContactListSheet(content: shown,
                                 onPick: { card in
                                     list = nil
                                     deliverAfterSheet(card)
                                 },
                                 onMore: {
                                     let query = shown.query
                                     list = nil
                                     Task { @MainActor in
                                         try? await Task.sleep(for: .milliseconds(350))
                                         openAccessPicker(query: query)
                                     }
                                 },
                                 onCancel: { list = nil })
            }
            .alert(ContactCopy.deniedTitle, isPresented: $deniedShown) {
                Button(ContactCopy.openSettings) { openURL(Platform.contactsSettingsURL) }
                    .accessibilityIdentifier(AX.Contacts.deniedOpenSettings)
                Button(ContactCopy.notNow, role: .cancel) {}
                    .accessibilityIdentifier(AX.Contacts.deniedNotNow)
            } message: {
                Text(ContactCopy.deniedMessage)
            }
            #if os(iOS)
            .contactAccessPicker(isPresented: $accessPickerShown) { identifiers in
                Task { @MainActor in accessPickerFinished(identifiers) }
            }
            #endif
    }

    private func start(query: String) {
        guard let book = env.contacts else { return }
        let step = book.pickStep(query: query)
        guard step == .askAccess else { return show(step, query: query) }
        Task { @MainActor in
            await book.requestAccess()
            // Still not asked (the question could not show): nothing more.
            let next = book.pickStep(query: query)
            if next != .askAccess { show(next, query: query) }
        }
    }

    private func show(_ step: ContactPickStep, query: String) {
        switch step {
        case .list(let offersMore):
            list = ContactListContent(query: query, offersMore: offersMore, only: nil)
        case .accessPicker:
            openAccessPicker(query: query)
        case .systemPicker:
            #if os(iOS)
            ContactPresenter.pick { identifier in
                guard let card = env.contacts?.card(identifier: identifier) else { return }
                onPick(card)
            }
            #endif
        case .denied:
            deniedShown = true
        case .askAccess:
            break
        }
    }

    private func openAccessPicker(query: String) {
        guard let book = env.contacts else { return }
        readableBefore = Set(book.contacts(matching: "").map(\.identifier))
        accessQuery = query
        accessPickerShown = true
    }

    /// Apple's access picker closed: the contacts it added are readable now (one is picked; several are chosen from).
    private func accessPickerFinished(_ identifiers: [String]) {
        guard let book = env.contacts else { return }
        book.contactsChanged()
        let cards = identifiers.compactMap { book.card(identifier: $0) }
        let added = cards.filter { !readableBefore.contains($0.identifier) }
        switch ContactPickOutcome.afterAccessPicker(added.isEmpty ? cards : added) {
        case .picked(let card): deliverAfterSheet(card)
        case .choose(let several):
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                list = ContactListContent(query: "", offersMore: false, only: several)
            }
        case .nothing: break
        }
    }

    /// Lets the sheet go first, so whatever `onPick` presents (Invite) shows over the screen, not the closing sheet.
    private func deliverAfterSheet(_ card: ContactCard) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            onPick(card)
        }
    }
}

// MARK: Transcribe's own list

private struct ContactListSheet: View {
    @Environment(AppEnvironment.self) private var env
    let content: ContactListContent
    let onPick: (ContactCard) -> Void
    let onMore: () -> Void
    let onCancel: () -> Void
    @State private var search: String

    init(content: ContactListContent, onPick: @escaping (ContactCard) -> Void, onMore: @escaping () -> Void,
         onCancel: @escaping () -> Void) {
        self.content = content
        self.onPick = onPick
        self.onMore = onMore
        self.onCancel = onCancel
        _search = State(initialValue: content.only == nil ? content.query : "")
    }

    private var cards: [ContactCard] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if let only = content.only {
            return q.isEmpty ? only : only.filter { $0.fullName.localizedCaseInsensitiveContains(q) }
        }
        return env.contacts?.contacts(matching: q) ?? []
    }

    var body: some View {
        let shown = cards
        NavigationStack {
            List {
                if shown.isEmpty {
                    Text(ContactCopy.pickerEmpty)
                        .font(DS.Typo.listBody)
                        .foregroundStyle(DS.Colour.secondary)
                        .accessibilityIdentifier(AX.Contacts.pickerEmpty)
                }
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, card in
                    Button { onPick(card) } label: { row(card) }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel([card.fullName, card.detailLine].compactMap { $0 }.joined(separator: ", "))
                        .accessibilityIdentifier(AX.Contacts.pickerRow(i))
                }
                if content.offersMore {
                    Button(ContactCopy.chooseMore, action: onMore)
                        .foregroundStyle(DS.Colour.accentText)
                        .accessibilityIdentifier(AX.Contacts.pickerMore)
                }
            }
            .searchable(text: $search, prompt: ContactCopy.pickerSearch)
            .navigationTitle(ContactCopy.pickerTitle)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(ContactCopy.cancel, action: onCancel)
                        .accessibilityIdentifier(AX.Contacts.pickerCancel)
                }
            }
            .accessibilityIdentifier(AX.Contacts.picker)
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 460, minHeight: 460, idealHeight: 540)
        #endif
        .presentationDetents([.medium, .large])
    }

    private func row(_ card: ContactCard) -> some View {
        HStack(spacing: 12) {
            PersonDisc(initial: card.fullName.first.map(String.init), slot: nil, diameter: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(card.fullName)
                    .font(DS.Typo.listBody)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                if let detail = card.detailLine {
                    Text(detail)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colour.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

// MARK: Apple's pickers and contact view (iPhone)

#if os(iOS)
/// Presents Apple's contact picker and contact view from the topmost view controller (they do not work inside a
/// SwiftUI sheet as representables).
@MainActor enum ContactPresenter {
    /// The picker's delegate, kept while it is on screen (the picker holds it weakly).
    private static var coordinator: ContactPickerCoordinator?

    static func topViewController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }
        var top = window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    /// Apple's contact picker (full access): one contact, handed over by identifier.
    static func pick(_ onPick: @escaping @MainActor (String) -> Void) {
        guard let top = topViewController() else { return }
        let coordinator = ContactPickerCoordinator { identifier in
            ContactPresenter.coordinator = nil
            if let identifier { onPick(identifier) }
        }
        self.coordinator = coordinator
        let picker = CNContactPickerViewController()
        picker.delegate = coordinator
        top.present(picker, animated: true)
    }

    /// "Edit in Contacts…": Apple's contact view of the linked contact, with Done; edits are saved by Contacts, and the
    /// person page reads them again when Contacts says it changed.
    static func show(identifier: String, contacts: SystemContacts) {
        guard let top = topViewController(), let contact = contacts.contactForViewing(identifier: identifier) else {
            return
        }
        let view = CNContactViewController(for: contact)
        view.contactStore = contacts.store
        view.allowsActions = true
        let nav = UINavigationController(rootViewController: view)
        view.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak nav] _ in
            nav?.dismiss(animated: true)
        })
        top.present(nav, animated: true)
    }

    /// Whether "Edit in Contacts…" can open the contact: real Contacts only.
    static func canShow(_ access: (any ContactsAccess)?) -> Bool { access is SystemContacts }
}

/// `CNContactPickerDelegate` for `ContactPresenter.pick`. The picker calls it on the main thread.
final class ContactPickerCoordinator: NSObject, CNContactPickerDelegate {
    private let done: @MainActor (String?) -> Void

    init(done: @escaping @MainActor (String?) -> Void) {
        self.done = done
    }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
        let identifier = contact.identifier
        let done = self.done
        MainActor.assumeIsolated { done(identifier) }
    }

    func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
        let done = self.done
        MainActor.assumeIsolated { done(nil) }
    }
}

extension SystemContacts {
    /// The contact with the keys Apple's contact view needs; nil when it is gone or out of reach.
    func contactForViewing(identifier: String) -> CNContact? {
        try? store.unifiedContact(withIdentifier: identifier,
                                  keysToFetch: [CNContactViewController.descriptorForRequiredKeys()])
    }
}
#else
/// The Mac (V12, `contact-sync.md`): "Edit in Contacts…" opens the Contacts app at the linked person, through its
/// `addressbook://` link (not yet checked by hand on macOS 27). The person page reads the contact again when Contacts
/// says it changed.
@MainActor enum ContactPresenter {
    static func show(identifier: String, contacts: SystemContacts) {
        guard contacts.contact(identifier: identifier) != nil,
              let url = URL(string: "addressbook://\(identifier)") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Whether "Edit in Contacts…" can open the contact: real Contacts only.
    static func canShow(_ access: (any ContactsAccess)?) -> Bool { access is SystemContacts }
}
#endif
