import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// What a section's divider and the jump menu can do (V13, `tag-sections.md`). nil on a shared transcript (sections
/// are never shared) and while the recording is processed.
struct SectionActions {
    /// Ordinary tags to offer in a section's Tags menu, in display order.
    var tags: [TagOption]
    var rename: (RecordingSection) -> Void
    var toggleTag: (RecordingSection, UUID) -> Void
    var remove: (RecordingSection) -> Void
    var jump: (RecordingSection) -> Void
}

/// A section's divider above its first turn: a hairline, the section's title (or its time), its tags and, for one
/// the AI found, a sparkle; its menu renames it, sets its tags (at most 2) and removes it.
struct SectionDivider: View {
    let section: RecordingSection
    /// The section's place among the recording's sections, for ids.
    let index: Int
    let tags: [TagOption]
    let actions: SectionActions?

    private var chosen: [TagOption] { section.tagIDs.compactMap { id in tags.first { $0.id == id } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(DS.Colour.divider).frame(height: 1).accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(TranscriptSections.title(section))
                    .font(DS.Typo.listTitle)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(2)
                Text(DisplayFormat.duration(section.start))
                    .font(DS.Typo.listMeta.monospacedDigit())
                    .foregroundStyle(DS.Colour.secondary)
                if !section.byHand {
                    Image(systemName: "sparkles")
                        .font(DS.Typo.listMeta)
                        .foregroundStyle(DS.Colour.secondary)
                        .accessibilityLabel(SectionCopy.foundByAI)
                }
                ForEach(chosen) { tag in
                    HStack(spacing: 3) {
                        TagGlyph(tag.displayEmoji)
                        Text(tag.title.isEmpty ? tag.displayEmoji : tag.title)
                    }
                    .font(DS.Typo.listMeta)
                    .foregroundStyle(DS.Colour.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(DS.Colour.neutralFill))
                }
                Spacer(minLength: 0)
                if let actions { menu(actions) }
            }
        }
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Transcript.Section.divider(index))
    }

    private func menu(_ actions: SectionActions) -> some View {
        Menu {
            Button(SectionCopy.rename, systemImage: "pencil") { actions.rename(section) }
                .accessibilityIdentifier(AX.Transcript.Section.rename(index))
            if !actions.tags.isEmpty {
                Menu(SectionCopy.tags) {
                    ForEach(actions.tags) { tag in
                        let on = section.tagIDs.contains(tag.id)
                        Button {
                            actions.toggleTag(section, tag.id)
                        } label: {
                            if on {
                                Label(tag.title.isEmpty ? tag.displayEmoji : tag.title, systemImage: "checkmark")
                            } else {
                                Text(tag.title.isEmpty ? tag.displayEmoji : "\(tag.displayEmoji)  \(tag.title)")
                            }
                        }
                        .disabled(!on && section.tagIDs.count >= RecordingSections.maxTags)
                    }
                }
            }
            Divider()
            Button(SectionCopy.remove, systemImage: "minus.circle", role: .destructive) { actions.remove(section) }
                .accessibilityIdentifier(AX.Transcript.Section.remove(index))
        } label: {
            Image(systemName: "ellipsis")
                .font(DS.Typo.listMeta)
                .foregroundStyle(DS.Colour.secondary)
                .frame(width: 28, height: 20)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Section options")
        .accessibilityIdentifier(AX.Transcript.Section.menu(index))
    }
}

/// With the transcript's tags: "Sections ▾" when it has any (each by title and time, to jump to), and Find Sections.
/// Quiet, as "Add tag" beside it.
struct SectionsJumpMenu: View {
    let sections: RecordingSections
    let jump: (RecordingSection) -> Void
    var findSections: (() -> Void)?
    var finding = false

    var body: some View {
        HStack(spacing: 12) {
            if !sections.sections.isEmpty {
                Menu {
                    ForEach(sections.sections) { s in
                        Button("\(TranscriptSections.title(s))  ·  \(DisplayFormat.duration(s.start))") { jump(s) }
                    }
                } label: {
                    label(SectionCopy.sections, systemImage: "list.bullet.indent")
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Transcript.Section.jump)
            }
            if let findSections {
                Button(action: findSections) {
                    label(finding ? SectionCopy.findingSections : SectionCopy.findSections, systemImage: "sparkles")
                }
                .buttonStyle(.plain)
                .disabled(finding)
                .accessibilityIdentifier(AX.Transcript.Section.find)
            }
        }
        .fixedSize()
        .tint(DS.Colour.ink)
    }

    private func label(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage).font(.caption2.weight(.semibold))
            Text(title)
        }
        .font(DS.Typo.meta)
        .foregroundStyle(DS.Colour.secondary)
        .phoneHitHeight(drawn: 24)
        .contentShape(Rectangle())
    }
}
