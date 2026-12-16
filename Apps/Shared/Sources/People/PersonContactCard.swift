import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// A person's contact and sharing on their page (release 2, tranche 4.2; board SH-iPhone-Linked; `contact-sharing.md`
// "Release 2: the person page with a contact"). The words and rows come from the kit (`PersonContactSection`,
// `PersonSharingSection`, `ContactCopy`); these views only draw them. Every detail is read live from Contacts by the
// caller (`ContactBook.card(for:)`) each time the page draws, and never stored.

/// "Contact" with "From Contacts · kept up to date": each phone number and email address with its label, then "Edit in
/// Contacts…" (Apple's contact view; not with the fake).
struct PersonContactCard: View {
    let section: PersonContactSection
    let canEditInContacts: Bool
    let onEditInContacts: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeading(ContactCopy.contactHeading, trailing: ContactCopy.keptUpToDate, style: .list,
                           id: AX.Person.contact)
            if !section.rows.isEmpty || canEditInContacts {
                ListCard {
                    ForEach(section.rows) { row in
                        addressRow(row)
                    }
                    if canEditInContacts {
                        Button(action: onEditInContacts) {
                            Text(ContactCopy.editInContacts)
                                .font(DS.Typo.listBody)
                                .foregroundStyle(DS.Colour.accentText)
                                .frame(maxWidth: .infinity, minHeight: PersonContactMetrics.rowHeight,
                                       alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(AX.Person.contactEdit)
                    }
                }
            }
        }
    }

    private func addressRow(_ row: PersonContactSection.Row) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(row.value)
                .font(DS.Typo.listBody)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            if !row.label.isEmpty {
                Text(row.label)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
            }
        }
        .frame(minHeight: PersonContactMetrics.rowHeight)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.spoken)
        .accessibilityValue(row.value)
        .accessibilityIdentifier(row.kind == .phone ? AX.Person.contactPhone(row.index)
                                                    : AX.Person.contactEmail(row.index))
    }
}

/// The person page's Edit adds these: "Link a Contact…" (no contact, or one that no longer reads), or "Use “Karan
/// Mehta” as the name" and "Unlink Contact".
struct PersonContactEditActions: View {
    let isLinked: Bool
    let useAsName: String?
    let onLink: () -> Void
    let onUseName: (String) -> Void
    let onUnlink: () -> Void

    var body: some View {
        ListCard {
            if isLinked {
                if let useAsName {
                    actionButton(ContactCopy.useAsName(useAsName), colour: DS.Colour.accentText,
                                 id: AX.Person.contactUseName) { onUseName(useAsName) }
                }
                actionButton(ContactCopy.unlinkContact, colour: DS.Colour.destructive, id: AX.Person.contactUnlink,
                             action: onUnlink)
            } else {
                actionButton(ContactCopy.linkContact, colour: DS.Colour.accentText, id: AX.Person.contactLink,
                             action: onLink)
            }
        }
    }

    private func actionButton(_ title: String, colour: Color, id: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(DS.Typo.listBody)
                .foregroundStyle(colour)
                .frame(maxWidth: .infinity, minHeight: PersonContactMetrics.rowHeight, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

/// "Sharing" (a person you share with is linked to this voice): each shared item with its level and state, "Send
/// Invite Again…" or "Invite Karan…", and the line under it.
struct PersonSharingCard: View {
    let section: PersonSharingSection
    let onAction: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeading(ContactCopy.sharingHeading, style: .list, id: AX.Person.sharing)
            ListCard {
                ForEach(Array(section.items.enumerated()), id: \.offset) { i, item in
                    itemRow(item, index: i)
                }
                if let title = section.actionTitle {
                    Button(action: onAction) {
                        Text(title)
                            .font(DS.Typo.listBody)
                            .foregroundStyle(DS.Colour.accentText)
                            .frame(maxWidth: .infinity, minHeight: PersonContactMetrics.rowHeight,
                                   alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AX.Person.sharingAction)
                }
            }
            if let line = section.line {
                ListFootnote(line, id: AX.Person.sharingLine)
            }
        }
    }

    private func itemRow(_ item: PersonSharingSection.Item, index i: Int) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(DS.Typo.listBody)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                Text(item.level)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let state = item.state {
                Text(state)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
            }
        }
        .frame(minHeight: PersonContactMetrics.rowHeight)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([item.title, item.level, item.state].compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(item.state ?? "")
        .accessibilityIdentifier(AX.Person.sharingItem(i))
    }
}

enum PersonContactMetrics {
    static var rowHeight: CGFloat {
        #if os(macOS)
        36
        #else
        52
        #endif
    }
}
