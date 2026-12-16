import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The suggestions while typing (redesign round 3): at most five rows under the filter row, each an icon (a person's
/// colour dot, a tag's emoji, a calendar or clock), the title and the kind in secondary text. Choosing one turns the
/// words it matched into a chip (`LibraryQuery.accept`). On the Mac the arrow keys move `highlighted` and Return
/// chooses it; Return with nothing highlighted keeps the text as a search word.
struct SearchSuggestionList: View {
    let suggestions: [SearchSuggestion]
    var highlighted: Int? = nil
    let onChoose: (SearchSuggestion) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { i, suggestion in
                if i > 0 {
                    Rectangle().fill(DS.Colour.divider).frame(height: 0.5).padding(.leading, Metrics.textInset)
                }
                row(suggestion, index: i)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Search.suggestions)
    }

    private func row(_ suggestion: SearchSuggestion, index i: Int) -> some View {
        Button { onChoose(suggestion) } label: {
            HStack(spacing: 10) {
                icon(suggestion)
                    .frame(width: Metrics.iconWidth)
                Text(SearchCopy.title(suggestion))
                    .font(Metrics.titleFont)
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(SearchCopy.kindName(suggestion))
                    .font(Metrics.kindFont)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, Metrics.rowInset)
            .frame(minHeight: Metrics.rowHeight)
            .background {
                if highlighted == i {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(DS.Colour.accentFill)
                        .padding(.horizontal, Metrics.rowInset - 6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(suggestion.accessibilityLabel)
        .accessibilityHint("Adds this filter")
        .accessibilityAddTraits(highlighted == i ? .isSelected : [])
        .accessibilityIdentifier(AX.Search.suggestion(i))
    }

    @ViewBuilder private func icon(_ suggestion: SearchSuggestion) -> some View {
        switch suggestion.kind {
        case .person:
            SpeakerDot(slot: suggestion.slot, diameter: 10)
        case .tag:
            TagGlyph(suggestion.emoji ?? "🏷️").font(Metrics.titleFont).foregroundStyle(DS.Colour.ink)
        case .when:
            let timeOnly = suggestion.filters.allSatisfy { if case .timeOfDay = $0 { true } else { false } }
            Image(systemName: timeOnly ? "clock" : "calendar")
                .font(Metrics.kindFont.weight(.semibold))
                .foregroundStyle(DS.Colour.secondary)
        }
    }
}

private enum Metrics {
    #if os(iOS)
    static let rowInset: CGFloat = 20
    static let rowHeight: CGFloat = 44
    static let iconWidth: CGFloat = 22
    static let titleFont = Font.body
    static let kindFont = Font.footnote
    #else
    static let rowInset: CGFloat = 16
    static let rowHeight: CGFloat = 28
    static let iconWidth: CGFloat = 16
    static let titleFont = Font.system(size: 13)
    static let kindFont = Font.system(size: 11)
    #endif
    static var textInset: CGFloat { rowInset + iconWidth + 10 }
}

/// "Custom range…" in the When menu: two dates, From and To (both included, in either order), then Apply. iPhone: a
/// medium sheet; Mac: a small sheet.
struct CustomRangeSheet: View {
    let environment: SearchEnvironment
    let current: DateRangeFilter?
    let onApply: (CalendarDay, CalendarDay) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var from = Date()
    @State private var to = Date()

    var body: some View {
        content
            .environment(\.timeZone, environment.calendar.timeZone)
            .environment(\.calendar, environment.calendar)
            .onAppear(perform: start)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AX.Search.customSheet)
    }

    private var pickers: some View {
        Group {
            DatePicker("From", selection: $from, displayedComponents: .date)
                .accessibilityIdentifier(AX.Search.customFrom)
            DatePicker("To", selection: $to, displayedComponents: .date)
                .accessibilityIdentifier(AX.Search.customTo)
        }
    }

    @ViewBuilder private var content: some View {
        #if os(iOS)
        NavigationStack {
            Form { pickers }
                .navigationTitle("Custom range")
                .inlineNavigationTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .accessibilityIdentifier(AX.Search.customCancel)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Apply") { apply() }
                            .accessibilityIdentifier(AX.Search.customApply)
                    }
                }
        }
        .presentationDetents([.height(300), .medium])
        #else
        VStack(alignment: .leading, spacing: 14) {
            Text("Custom range")
                .font(.headline)
            Form { pickers }
                .formStyle(.columns)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier(AX.Search.customCancel)
                Button("Apply") { apply() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier(AX.Search.customApply)
            }
        }
        .padding(20)
        .frame(width: 320)
        #endif
    }

    /// Starts from the range already chosen, else the last seven days.
    private func start() {
        let interval = current?.interval(in: environment)
        let today = environment.calendar.startOfDay(for: environment.now)
        if let interval, case .custom = current {
            from = interval.start
            to = interval.end.addingTimeInterval(-1)
        } else if let interval, case .day = current {
            from = interval.start
            to = interval.start
        } else {
            from = environment.calendar.date(byAdding: .day, value: -6, to: today) ?? today
            to = today
        }
    }

    private func apply() {
        onApply(CalendarDay(from, in: environment), CalendarDay(to, in: environment))
        dismiss()
    }
}

/// The empty result while searching: one plain line naming what was searched, and Clear filters.
struct SearchEmptyState: View {
    let text: String
    let onClear: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text(text)
                .font(DS.Typo.listBody)
                .foregroundStyle(DS.Colour.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 320)
                .accessibilityIdentifier(AX.Library.noResults)
            Button(SearchCopy.clearFilters, action: onClear)
                .buttonStyle(.plain)
                .font(DS.Typo.listBody.weight(.medium))
                .foregroundStyle(DS.Colour.accentText)
                .accessibilityIdentifier(AX.Search.clearFilters)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .accessibilityElement(children: .contain)
    }
}
