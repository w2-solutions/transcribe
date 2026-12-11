import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The Voices list's chip row (V11, `voice-tags.md`), as the Library's chip bar: the group toggle leads (iPhone; the
/// Mac has it in the list header), then All and one chip per tag a saved voice carries, scrolling to the trailing
/// edge. A tap on the selected chip goes back to All. Shown only while a saved voice carries a tag.
struct VoiceTagChipBar: View {
    let tags: [Tag]
    @Binding var selected: UUID?
    @Binding var groupByTag: Bool
    /// The iPhone leads with the group toggle; the Mac keeps it in the list header, as its Library does.
    let showsGroupToggle: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            if showsGroupToggle {
                IconToggleButton(systemImage: "rectangle.stack", label: "Group by tag", isOn: $groupByTag,
                                 diameter: Self.toggleDiameter)
                    .disabled(selected != nil)
                    .padding(.leading, Self.leading)
                    .padding(.trailing, 4)
                    .accessibilityIdentifier(AX.Voices.groupToggle)
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        FilterChip(title: "All", isSelected: selected == nil, size: .compact) { select(nil) }
                            .id(Self.allID)
                            .accessibilityIdentifier(AX.Voices.filterAll)
                        ForEach(Array(tags.enumerated()), id: \.element.id) { i, tag in
                            FilterChip(title: tag.title.isEmpty ? tag.displayEmoji : "\(tag.displayEmoji) \(tag.title)",
                                       isSelected: selected == tag.id, size: .compact) {
                                select(selected == tag.id ? nil : tag.id)
                            }
                            .id(tag.id.uuidString)
                            .accessibilityLabel(tag.title.isEmpty ? tag.displayEmoji : tag.title)
                            .accessibilityIdentifier(AX.Voices.tagFilter(i))
                        }
                    }
                    .padding(.leading, showsGroupToggle ? 8 : Self.leading)
                    .padding(.trailing, Self.leading)
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.hidden)
                .mask {
                    HStack(spacing: 0) {
                        if showsGroupToggle {
                            LinearGradient(colors: [.black.opacity(0), .black], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 8)
                        }
                        Color.black
                    }
                }
                .onChange(of: selected) { _, id in
                    withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(id?.uuidString ?? Self.allID) }
                }
            }
        }
        .frame(minHeight: 40)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Voices.filterBar)
    }

    private static let allID = "all"

    private func select(_ id: UUID?) { selected = id }

    #if os(macOS)
    private static let leading: CGFloat = 16
    private static let toggleDiameter: CGFloat = 24
    #else
    private static let leading: CGFloat = 16
    private static let toggleDiameter: CGFloat = 32
    #endif
}

/// "💼 Work · 2 ⌄" over a grouped Voices section (V11), as the Library's section header: a tap collapses or expands
/// it, remembered per device (`AppEnvironment.collapsedVoiceTagSections`, apart from the Library's). "No tag" keeps
/// the emoji's slot with a dashed circle.
struct VoiceTagSectionHeader: View {
    let tag: Tag?
    let count: Int
    let isCollapsed: Bool
    let index: Int
    let onToggle: () -> Void

    var body: some View {
        let title = tag.map { $0.title.isEmpty ? $0.displayEmoji : $0.title }
        Button(action: onToggle) {
            HStack(spacing: 6) {
                Group {
                    if let tag {
                        Text(tag.displayEmoji).font(DS.Typo.listMeta)
                    } else {
                        Circle()
                            .strokeBorder(DS.Colour.tertiary, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                            .frame(width: 12, height: 12)
                    }
                }
                .frame(width: 18)
                HStack(spacing: 0) {
                    Text(title ?? TagCopy.noTag)
                        .font(DS.Typo.listMeta.weight(.semibold))
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(1)
                    Text(" · \(count)")
                        .font(DS.Typo.listMeta)
                        .foregroundStyle(DS.Colour.tertiary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(DS.Typo.listMeta.weight(.semibold))
                    .foregroundStyle(DS.Colour.chevron)
                    .rotationEffect(.degrees(isCollapsed ? -90 : 0))
            }
            .padding(.horizontal, Self.inset)
            .frame(minHeight: 36)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(VoiceTagCopy.sectionAccessibilityLabel(title, count: count))
        .accessibilityValue(TagCopy.sectionAccessibilityValue(isCollapsed: isCollapsed))
        .accessibilityHint(VoiceTagCopy.sectionAccessibilityHint(isCollapsed: isCollapsed))
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityIdentifier(AX.Voices.section(index))
    }

    #if os(macOS)
    private static let inset: CGFloat = 12
    #else
    private static let inset: CGFloat = 20
    #endif
}

/// `[💼 Work] [💡 Ideas]  + Add tag` on a voice profile (V11, `voice-tags.md`), as a transcript's tags line. A chip
/// shows the Voices list filtered by its tag; its context menu removes it from this voice. "Add tag" opens the tag
/// picker (a sheet on the iPhone, a popover anchored to it on the Mac).
struct VoiceTagsLine: View {
    let tags: [Tag]
    let profileID: UUID
    let onAddTag: () -> Void
    let onShowTag: (UUID) -> Void
    let onRemoveTag: (UUID) -> Void
    /// Mac: "Add tag" opens the picker as a popover anchored to it.
    @Binding var addTagPopover: Bool

    var body: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(Array(tags.enumerated()), id: \.element.id) { j, tag in
                let title = tag.title.isEmpty ? tag.displayEmoji : tag.title
                Button { onShowTag(tag.id) } label: {
                    TagChip(emoji: tag.displayEmoji, title: tag.title, size: .header)
                        .phoneHitHeight(drawn: chipHeight)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(CopyControl.title("Remove tag", mac: "Remove Tag"), systemImage: "minus.circle") {
                        onRemoveTag(tag.id)
                    }
                    Button(VoiceTagCopy.showVoicesTagged(title, mac: isMac), systemImage: "line.3.horizontal.decrease") {
                        onShowTag(tag.id)
                    }
                }
                .accessibilityLabel(TagCopy.chipLabel(title))
                .accessibilityHint(VoiceTagCopy.chipHint(title))
                .accessibilityAction(named: "Remove tag") { onRemoveTag(tag.id) }
                .accessibilityIdentifier(AX.VoiceDetail.tag(j))
            }
            Button(action: onAddTag) {
                HStack(spacing: 4) {
                    Image(systemName: "plus").font(.caption2.weight(.semibold))
                    Text("Add tag")
                }
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colour.secondary)
                .padding(.horizontal, 4)
                .frame(minHeight: chipHeight)
                .phoneHitHeight(drawn: chipHeight)
            }
            .buttonStyle(.plain)
            #if os(macOS)
            .popover(isPresented: $addTagPopover, arrowEdge: .bottom) {
                TagPicker(mode: .applyVoice(profileID: profileID))
            }
            #endif
            .accessibilityLabel("Add tag")
            .accessibilityIdentifier(AX.VoiceDetail.addTag)
        }
        .tint(DS.Colour.ink)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tags")
        .accessibilityIdentifier(AX.VoiceDetail.tags)
    }

    private var isMac: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    private var chipHeight: CGFloat {
        #if os(macOS)
        20
        #else
        24
        #endif
    }
}
