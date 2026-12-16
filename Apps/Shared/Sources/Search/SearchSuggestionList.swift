import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// `SearchSuggestionList` (the old Library's suggestions while typing) went with the old root at the swap (2026-12-16);
// the Search tab draws its own (`SearchTabChips`).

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
